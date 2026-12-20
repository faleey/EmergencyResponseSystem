defmodule EmergencyResponse.Push.Subscription do
  @moduledoc """
  Where the browser of an approved phone receives notifications: the address at its
  push service (Apple, Google, Mozilla, Microsoft) and the keys to encrypt for it, as the
  browser hands them out. One per phone; it goes with the phone.

  `locale` is the language the phone showed, `path` its check-in page, which a tap on a
  notification opens.
  """
  use Ecto.Schema
  import Ecto.Changeset

  # Notifications are sent to the address the phone gives, so only to the push services
  # of the browsers, never to any address somebody types in.
  @hosts ~w(fcm.googleapis.com updates.push.services.mozilla.com)
  @host_suffixes ~w(.push.apple.com .notify.windows.com)

  schema "push_subscriptions" do
    field :endpoint, :string
    field :p256dh, :string
    field :auth, :string
    field :locale, :string
    field :path, :string

    belongs_to :phone, EmergencyResponse.Operations.Phone

    timestamps(type: :utc_datetime)
  end

  @doc "From what `PushSubscription.toJSON()` gives in the browser."
  def changeset(subscription, params, locale, path) do
    keys = if is_map(params["keys"]), do: params["keys"], else: %{}

    subscription
    |> cast(
      %{"endpoint" => params["endpoint"], "p256dh" => keys["p256dh"], "auth" => keys["auth"]},
      [:endpoint, :p256dh, :auth]
    )
    |> change(locale: locale, path: path)
    |> validate_required([:endpoint, :p256dh, :auth, :locale, :path])
    |> validate_length(:endpoint, max: 2000)
    |> validate_change(:endpoint, fn :endpoint, endpoint ->
      if push_service?(endpoint), do: [], else: [endpoint: "is not a known push service"]
    end)
    |> validate_key(:p256dh, 65)
    |> validate_key(:auth, 16)
    |> unique_constraint(:phone_id)
  end

  @doc "Whether the address is one of a browser's push service, over HTTPS."
  def push_service?(endpoint) when is_binary(endpoint) do
    case URI.new(endpoint) do
      {:ok, %URI{scheme: "https", host: host, port: 443, userinfo: nil}} when is_binary(host) ->
        host in @hosts or Enum.any?(@host_suffixes, &String.ends_with?(host, &1))

      _ ->
        false
    end
  end

  def push_service?(_), do: false

  @doc "The keys as bytes: the phone's public key (65) and its secret (16)."
  def keys(%__MODULE__{p256dh: p256dh, auth: auth}) do
    {Base.url_decode64!(p256dh, padding: false), Base.url_decode64!(auth, padding: false)}
  end

  defp validate_key(changeset, field, size) do
    validate_change(changeset, field, fn ^field, value ->
      case Base.url_decode64(value, padding: false) do
        {:ok, key} when byte_size(key) == size -> []
        _ -> [{field, "is not a key"}]
      end
    end)
  end
end
