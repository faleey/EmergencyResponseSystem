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

  @doc "True when no PIN is configured or the session has passed the PIN check."
  def authorized?(session) do
    pin_configured?() == false or session["pin_ok"] == true
  end

  def pin_configured?,
    do: Application.get_env(:emergency_response, :access_pin, "") not in [nil, ""]

  def valid_pin?(given) when is_binary(given) do
    Plug.Crypto.secure_compare(given, Application.get_env(:emergency_response, :access_pin, ""))
  end

  def valid_pin?(_), do: false
end
