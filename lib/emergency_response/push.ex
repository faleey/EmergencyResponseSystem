defmodule EmergencyResponse.Push do
  @moduledoc """
  Notifications for the crews' phones while their page is closed or the phone is
  locked (Web Push): a new job for the unit, a message from the command post, an
  announcement.

  A phone that is approved can turn them on (`subscribe/3`). Its browser then has an
  address at the push service of its maker, to which the server sends the notification,
  encrypted for that phone (`EmergencyResponse.Push.WebPush`). Browsers only allow this
  over HTTPS, so there are none in the command post's own network.

  A write announces what there is to tell with `queue/1`, inside its transaction.
  `EmergencyResponse.Operations.Changes.broadcast/3` sends it once the write is committed
  (`flush/0`), in a process of its own, so that nobody at the command post waits for a
  push service. What was queued is looked up again before it is sent: a write that was
  rolled back, or changed again in the meantime, tells nobody.

  Only people who are checked in are told, as on the page itself.
  """
  import Ecto.Query, warn: false
  require Logger

  alias EmergencyResponse.{Boards, Geocoder, Repo}
  alias EmergencyResponse.Operations.{Incident, Member, Message, Phone, Team}
  alias EmergencyResponse.Push.{Subscription, WebPush}
  alias EmergencyResponseWeb.PushText

  @queue {__MODULE__, :queue}

  @doc "Whether phones can turn notifications on: on the internet, i.e. with HTTPS."
  def enabled? do
    case config()[:enabled] do
      nil -> EmergencyResponse.internet?()
      enabled -> enabled
    end
  end

  @doc "The server's key as the browser wants it to subscribe."
  def public_key, do: Base.url_encode64(WebPush.public_key(), padding: false)

  ## Phones

  @doc """
  Remembers where an approved phone receives its notifications, instead of where it did
  before. `params` is the browser's subscription.
  """
  def subscribe(%Phone{approved_at: %DateTime{}} = phone, params, opts) when is_map(params) do
    subscription = Repo.get_by(Subscription, phone_id: phone.id) || %Subscription{}

    %{subscription | phone_id: phone.id}
    |> Subscription.changeset(params, opts[:locale], opts[:path])
    |> Repo.insert_or_update()
  end

  def subscribe(_phone, _params, _opts), do: {:error, :not_approved}

  @doc "The phone no longer wants notifications."
  def unsubscribe(%Phone{id: id}) do
    Repo.delete_all(from s in Subscription, where: s.phone_id == ^id)
    :ok
  end

  ## Telling the phones

  @doc """
  Announces something to tell the phones about, once the current write is committed:
  `{:message, message_id}` or `{:job, team_id, incident_id}`.
  """
  def queue(entry) do
    if enabled?(), do: Process.put(@queue, [entry | Process.get(@queue, [])])
    :ok
  end

  @doc "The write was committed: sends what was queued."
  def flush do
    case Process.delete(@queue) do
      nil ->
        :ok

      entries ->
        entries = Enum.reverse(entries)

        if config()[:inline],
          do: safely_deliver(entries),
          else: Boards.start_task(fn -> safely_deliver(entries) end)

        :ok
    end
  end

  @doc "The write failed: forgets what was queued."
  def discard do
    Process.delete(@queue)
    :ok
  end

  defp safely_deliver(entries) do
    deliver(entries)
  rescue
    error -> Logger.error("Notifications could not be sent: #{Exception.message(error)}")
  end

  @doc """
  Sends the notifications for the queued entries to the phones they concern, and
  returns how many were accepted by the push services.
  """
  def deliver(entries) do
    case entries |> Enum.uniq() |> Enum.flat_map(&notifications/1) do
      [] -> 0
      notifications -> send_all(notifications)
    end
  end

  defp send_all(notifications) do
    # Once for all of them: a single certificate of the computer that Erlang cannot read
    # would otherwise make every request crash, see Geocoder.readable_certificates/1.
    certificates = Geocoder.readable_certificates(:public_key.cacerts_get())

    notifications
    |> Task.async_stream(Boards.bind(&send_notification(&1, certificates)),
      max_concurrency: 8,
      timeout: :infinity
    )
    |> Enum.count(&(&1 == {:ok, :ok}))
  end

  # Read again: the message may have been rolled back with its transaction ...
  defp notifications({:message, id}) do
    case Repo.get(Message, id) do
      %Message{ended_at: nil} = message ->
        for subscription <- subscriptions(recipients(message)) do
          {subscription, &PushText.message(message, &1), []}
        end

      _ ->
        []
    end
  end

  # ... and the unit sent elsewhere, or released, since.
  defp notifications({:job, team_id, incident_id}) do
    with %Team{incident_id: ^incident_id} <- Repo.get(Team, team_id),
         %Incident{} = incident <- Repo.get(Incident, incident_id) do
      for subscription <- subscriptions(dynamic([member: m], m.team_id == ^team_id)) do
        # An older job the phone has not received yet is replaced by this one.
        {subscription, &PushText.job(incident, &1), [topic: "job"]}
      end
    else
      _ -> []
    end
  end

  defp recipients(%Message{member_id: id}) when id != nil, do: dynamic([member: m], m.id == ^id)

  defp recipients(%Message{team_id: id}) when id != nil,
    do: dynamic([member: m], m.team_id == ^id)

  defp recipients(%Message{}), do: true

  # Of the approved phones of people who are checked in.
  defp subscriptions(members) do
    Repo.all(
      from s in Subscription,
        join: p in Phone,
        on: p.id == s.phone_id,
        join: m in Member,
        as: :member,
        on: m.id == p.member_id,
        where: not is_nil(p.approved_at) and not is_nil(m.present_station_id),
        where: ^members
    )
  end

  defp send_notification({%Subscription{} = subscription, text, opts}, certificates) do
    payload = text.(subscription.locale) |> Map.put(:url, subscription.path) |> Jason.encode!()
    {p256dh, auth} = Subscription.keys(subscription)
    {headers, body} = WebPush.request(subscription.endpoint, p256dh, auth, payload, opts)

    # Checked when it was saved; once more, as this is where the server calls it.
    true = Subscription.push_service?(subscription.endpoint)

    [
      url: subscription.endpoint,
      headers: headers,
      body: body,
      retry: false,
      receive_timeout: 10_000,
      connect_options: [transport_opts: [cacerts: certificates]]
    ]
    |> Keyword.merge(config()[:req_options] || [])
    |> Req.post()
    |> case do
      {:ok, %{status: status}} when status in 200..299 ->
        :ok

      # The browser has ended the subscription, e.g. the page's data was deleted.
      {:ok, %{status: status}} when status in [404, 410] ->
        Repo.delete_all(from s in Subscription, where: s.id == ^subscription.id)
        :gone

      {:ok, %{status: status}} ->
        Logger.warning("Notification refused by #{host(subscription)}: HTTP #{status}")
        :error

      {:error, reason} ->
        Logger.warning("Notification not sent to #{host(subscription)}: #{inspect(reason)}")
        :error
    end
  end

  defp host(%Subscription{endpoint: endpoint}), do: URI.parse(endpoint).host

  defp config, do: Application.get_env(:emergency_response, __MODULE__, [])
end
