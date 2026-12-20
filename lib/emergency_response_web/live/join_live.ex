defmodule EmergencyResponseWeb.JoinLive do
  @moduledoc """
  Self check-in on a personal phone, opened by scanning a firehouse's QR code.

  It works without the board PIN, so it shows as little as possible: names only
  appear once somebody types at least two letters, and the board is not linked.
  The phone remembers who it belongs to and afterwards shows that person's crew
  and incident live. It can only look until somebody at the firehouse has approved
  it, as anybody with the QR code can choose any name. On the internet, where a photo
  of the code is enough, it does not even show the job and the messages until then.
  """
  use EmergencyResponseWeb, :live_view

  alias EmergencyResponse.{Boards, Messaging, Operations, Personnel, Push}
  alias EmergencyResponse.Operations.{Member, Message, Phone}
  alias EmergencyResponseWeb.{Endpoint, JoinLink, Labels, LiveHooks, MapConfig}
  alias EmergencyResponseWeb.Plugs.Locale

  # The token names the phone, not the person, so access can be withdrawn.
  @token_salt "phone"
  @min_search 2
  @max_results 8

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    connect_params = LiveHooks.connect_params(socket)
    if connected?(socket), do: Operations.subscribe()

    {:ok,
     socket
     |> assign(
       token: token,
       page_title: gettext("Check-in"),
       station: station(token),
       ready: connected?(socket),
       web_app: true,
       # nil in the command post's own network: browsers want HTTPS for notifications.
       push_key: if(Push.enabled?(), do: Push.public_key())
     )
     |> assign(feedback_form_no: 0)
     |> assign_phone(remembered_phone(connect_params["member_token"]))
     |> load_settings()
     |> load_feedback()
     |> reset_search()}
  end

  @impl true
  # Changes that are already waiting are loaded together with this one: in a storm a
  # phone would otherwise load its person once for every change of the whole board.
  def handle_info({Operations, {:changed, meta}}, socket) do
    socket =
      [meta | waiting_changes()]
      |> Enum.reduce(socket, &signal_message(&2, &1))

    {:noreply,
     socket
     |> assign(station: station(socket.assigns.token))
     |> reload_phone()
     |> load_settings()
     |> load_feedback()}
  end

  defp waiting_changes do
    receive do
      {Operations, {:changed, meta}} -> [meta | waiting_changes()]
    after
      0 -> []
    end
  end

  defp station(token),
    do: token |> JoinLink.station_token() |> Operations.get_station_by_join_token()

  defp assign_phone(socket, nil),
    do: assign(socket, phone: nil, phone_state: nil, details?: false, member: nil)

  defp assign_phone(socket, %Phone{} = phone) do
    state = Personnel.phone_state(phone)

    assign(socket,
      phone: phone,
      phone_state: state,
      details?: state == :approved or (state == :pending and not EmergencyResponse.internet?()),
      member: Personnel.get_member(phone.member_id)
    )
  end

  defp reload_phone(%{assigns: %{phone: nil}} = socket), do: socket

  defp reload_phone(%{assigns: %{phone: phone}} = socket) do
    case Personnel.get_phone(phone.id) do
      nil ->
        socket
        |> forget_phone()
        |> put_flash(
          :error,
          gettext(
            "This phone was not approved or was disconnected. Please choose your name again."
          )
        )

      phone ->
        assign_phone(socket, phone)
    end
  end

  defp forget_phone(socket) do
    socket
    |> assign_phone(nil)
    |> load_feedback()
    |> reset_search()
    |> push_event("store-member", %{token: ""})
  end

  # Vibrates/beeps for a new message to this person, as far as the phone allows.
  defp signal_message(
         %{assigns: %{member: %Member{} = member, details?: true}} = socket,
         %{message: %{team_id: team_id, member_id: member_id}}
       ) do
    for_me? = team_id in [nil, member.team_id] and member_id in [nil, member.id]

    if for_me? and member.present_station_id != nil,
      do: push_event(socket, "alert", %{priority: 1}),
      else: socket
  end

  defp signal_message(socket, _meta), do: socket

  # The QR code was replaced or the firehouse removed while the page was open.
  @impl true
  def handle_event(_event, _params, %{assigns: %{station: nil}} = socket), do: {:noreply, socket}

  # Read fresh, as the phone may just have been disconnected.
  def handle_event(event, params, %{assigns: %{phone: %Phone{}}} = socket)
      when event in ~w(check_in check_out feedback confirm push_subscribe push_unsubscribe) do
    socket = reload_phone(socket)

    case {event, socket.assigns.phone_state} do
      {_, :approved} -> phone_event(event, params, socket)
      {"check_in", :pending} -> phone_event(event, params, socket)
      {_, nil} -> {:noreply, socket}
      _ -> {:noreply, put_flash(socket, :error, gettext("This phone is not approved yet."))}
    end
  end

  def handle_event("search", %{"q" => q}, socket) do
    q = String.trim(q)
    {:noreply, assign(socket, search: q, results: search(q), register_form: nil)}
  end

  def handle_event("choose", %{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(id),
         %Member{active: true} = member <- Personnel.get_member(id) do
      case Personnel.register_phone(member, socket.assigns.station) do
        {:ok, phone} -> {:noreply, remember(socket, phone)}
        {:error, :too_many_phones} -> {:noreply, too_many_phones(socket)}
        {:error, _} -> {:noreply, failed(socket)}
      end
    else
      _ -> {:noreply, failed(socket)}
    end
  end

  def handle_event("new_person", _params, socket) do
    changeset = Personnel.change_member(%Member{}, %{"name" => socket.assigns.search})
    {:noreply, assign(socket, register_form: to_form(changeset))}
  end

  def handle_event("back", _params, socket), do: {:noreply, assign(socket, register_form: nil)}

  def handle_event("register", %{"member" => params}, socket) do
    case Personnel.self_register(socket.assigns.station, params) do
      {:ok, phone} ->
        {:noreply, remember(socket, phone)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, register_form: to_form(changeset))}

      {:error, :too_many_phones} ->
        {:noreply, too_many_phones(socket)}

      {:error, _} ->
        {:noreply, failed(socket)}
    end
  end

  def handle_event("forget", _params, %{assigns: %{phone: %Phone{} = phone}} = socket) do
    # Forgotten first, so the broadcast is not taken for a removal by somebody else.
    actor = Personnel.self_actor(socket.assigns.member)
    socket = forget_phone(socket)
    _ = Personnel.remove_phone(phone.id, actor)
    {:noreply, socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## Events of a phone that belongs to somebody

  defp phone_event("check_in", _params, socket), do: check_in(socket, socket.assigns.member)

  defp phone_event("check_out", _params, %{assigns: %{member: %Member{} = member}} = socket) do
    case Personnel.check_out(member, Personnel.self_actor(member)) do
      {:ok, _} -> {:noreply, assign(socket, member: Personnel.get_member(member.id))}
      {:error, _} -> {:noreply, failed(socket)}
    end
  end

  defp phone_event(
         "feedback",
         %{"kind" => kind} = params,
         %{assigns: %{member: %Member{} = member}} = socket
       )
       when kind in ~w(en_route on_site message finished support) do
    # The incident the phone showed, not the one the team has by now.
    seen = parse_id(params["incident"])

    case Messaging.crew_feedback(member, kind, params["note"] || "", seen) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(member: Personnel.get_member(member.id))
         # A new form id empties the text field, even while it has the focus.
         |> update(:feedback_form_no, &(&1 + 1))
         |> load_feedback()
         |> clear_flash()
         |> put_flash(:info, gettext("Sent to the command post."))}

      {:error, %Ecto.Changeset{}} ->
        {:noreply,
         put_flash(socket, :error, gettext("Please enter a text (1000 characters at most)."))}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, gettext("Your assignment has changed. Nothing was sent."))}
    end
  end

  defp phone_event("confirm", %{"id" => id}, %{assigns: %{member: %Member{} = member}} = socket) do
    case Integer.parse(id) do
      {id, ""} -> Messaging.confirm_message(member, id)
      _ -> :ignore
    end

    {:noreply, load_feedback(socket)}
  end

  # From the hook "Push": the browser's subscription, after the person allowed
  # notifications, and each time the page opens, as browsers renew it now and then.
  defp phone_event("push_subscribe", %{"subscription" => subscription}, socket)
       when is_map(subscription) and socket.assigns.push_key != nil do
    opts = [locale: socket.assigns.locale, path: ~p"/join/#{socket.assigns.token}"]

    case Push.subscribe(socket.assigns.phone, subscription, opts) do
      {:ok, _} -> {:reply, %{ok: true}, socket}
      {:error, _} -> {:reply, %{ok: false}, socket}
    end
  end

  defp phone_event("push_unsubscribe", _params, socket) do
    Push.unsubscribe(socket.assigns.phone)
    {:reply, %{ok: true}, socket}
  end

  defp phone_event(_event, _params, socket), do: {:noreply, socket}

  defp parse_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {id, ""} -> id
      _ -> nil
    end
  end

  defp parse_id(_), do: nil

  defp check_in(socket, member) do
    station = socket.assigns.station

    case Personnel.check_in(member, station.id, Personnel.self_actor(member)) do
      {:ok, _} -> {:noreply, socket |> reload_phone() |> load_feedback()}
      {:error, _} -> {:noreply, failed(socket)}
    end
  end

  defp remember(socket, phone) do
    socket
    |> clear_flash()
    |> assign_phone(phone)
    |> load_feedback()
    |> reset_search()
    |> push_event("store-member", %{token: sign(phone)})
  end

  @doc "Token with which a phone identifies itself. It is withdrawn by removing the phone."
  def sign(%Phone{id: id}) do
    # The numbers of the phones repeat on every board.
    data = if board = Boards.current(), do: {board, id}, else: id
    Phoenix.Token.sign(Endpoint, @token_salt, data)
  end

  defp remembered_phone(token) when is_binary(token) and token != "" do
    case Phoenix.Token.verify(Endpoint, @token_salt, token, max_age: :infinity) do
      {:ok, data} -> data |> phone_id(Boards.current()) |> Personnel.get_phone()
      {:error, _} -> nil
    end
  end

  defp remembered_phone(_), do: nil

  defp phone_id({board, id}, board), do: id
  defp phone_id(id, nil) when is_integer(id), do: id
  defp phone_id(_of_another_board, _board), do: nil

  # The exchange with the command post, and what this person has to confirm.
  defp load_feedback(%{assigns: %{member: %Member{} = member, details?: true}} = socket) do
    thread = if member.team_id, do: Messaging.team_thread(member.team_id, 8), else: []
    unread = for %Message{receipts: []} = m <- thread, do: m

    {personal_new, personal_seen} =
      member.id |> Messaging.member_messages(10) |> Enum.split_with(&(&1.receipts == []))

    {confirmed, new} =
      Enum.split_with(Messaging.active_announcements(), fn a ->
        Enum.any?(a.receipts, &(&1.member_id == member.id))
      end)

    assign(socket,
      thread: thread,
      unread: personal_new ++ new ++ unread,
      confirmed: confirmed ++ Enum.take(personal_seen, 3)
    )
  end

  defp load_feedback(socket), do: assign(socket, thread: [], unread: [], confirmed: [])

  defp message_title(%Message{member_id: id}) when id != nil, do: gettext("Message for you")
  defp message_title(%Message{team_id: id}) when id != nil, do: gettext("Command post")
  defp message_title(_announcement), do: gettext("Announcement")

  defp load_settings(socket) do
    settings = Operations.get_settings()

    assign(socket,
      crew_closes_incidents: settings.crew_closes_incidents,
      map_config: MapConfig.build(settings)
    )
  end

  # Opens the phone's own navigation; without coordinates it searches the address.
  defp navigation_link(%{lat: lat, lon: lon}) when lat != nil and lon != nil,
    do: "https://www.google.com/maps/dir/?api=1&destination=#{lat},#{lon}"

  defp navigation_link(%{address: ""}), do: nil

  defp navigation_link(%{address: address}) do
    "https://www.google.com/maps/dir/?" <>
      URI.encode_query(%{"api" => "1", "destination" => address})
  end

  defp reset_search(socket), do: assign(socket, search: "", results: [], register_form: nil)

  defp failed(socket), do: put_flash(socket, :error, gettext("Could not save."))

  defp too_many_phones(socket) do
    put_flash(
      socket,
      :error,
      gettext(
        "Too many phones are waiting for approval. Please check in with the person in charge."
      )
    )
  end

  defp search(q) do
    if searchable?(q) do
      words = q |> String.downcase() |> String.split()

      Personnel.list_members()
      |> Enum.filter(fn m ->
        name = String.downcase(m.name)
        m.active and Enum.all?(words, &String.contains?(name, &1))
      end)
      |> Enum.take(@max_results)
    else
      []
    end
  end

  defp searchable?(q), do: String.length(q) >= @min_search

  defp present_here?(member, station), do: member.present_station_id == station.id
end
