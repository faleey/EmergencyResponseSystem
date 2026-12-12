defmodule EmergencyResponseWeb.Plugs.RequirePin do
  @moduledoc "Redirects to the PIN page when ACCESS_PIN is set and this browser has not entered it yet."
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    if authorized?(get_session(conn)) do
      conn
    else
      conn
      |> Phoenix.Controller.redirect(to: "/login")
      |> halt()
    end
  end

  @doc "True when no PIN is configured or the session has passed the check of the current PIN."
  def authorized?(session) do
    not pin_configured?() or
      (is_binary(session["pin"]) and Plug.Crypto.secure_compare(session["pin"], fingerprint()))
  end

  @doc "Remembers that the PIN was entered. Changing the PIN logs all devices out."
  def authorize(conn), do: put_session(conn, "pin", fingerprint())

  def pin_configured?, do: pin() not in [nil, ""]

  def valid_pin?(given) when is_binary(given), do: Plug.Crypto.secure_compare(given, pin())
  def valid_pin?(_), do: false

  defp pin, do: Application.get_env(:emergency_response, :access_pin, "")

  # Keyed, as the content of the session cookie is readable in the browser.
  defp fingerprint do
    key = EmergencyResponseWeb.Endpoint.config(:secret_key_base)
    :hmac |> :crypto.mac(:sha256, key, "access-pin:" <> pin()) |> Base.url_encode64()
  end
end
