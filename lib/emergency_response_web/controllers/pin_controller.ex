defmodule EmergencyResponseWeb.PinController do
  use EmergencyResponseWeb, :controller

  alias EmergencyResponseWeb.Plugs.RequirePin

  def new(conn, _params) do
    if RequirePin.authorized?(get_session(conn)) do
      redirect(conn, to: ~p"/")
    else
      render(conn, :new, error: nil)
    end
  end

  def create(conn, %{"pin" => pin}) do
    if RequirePin.valid_pin?(pin) do
      locale = get_session(conn, "locale")

      conn
      |> configure_session(renew: true)
      |> put_session("pin_ok", true)
      |> put_session("locale", locale)
      |> redirect(to: ~p"/")
    else
      # Slow down guessing a little.
      Process.sleep(800)
      render(conn, :new, error: gettext("Wrong PIN"))
    end
  end

  def delete(conn, _params) do
    conn
    |> configure_session(drop: true)
    |> redirect(to: ~p"/login")
  end
end
