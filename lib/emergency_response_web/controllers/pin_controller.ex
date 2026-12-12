defmodule EmergencyResponseWeb.PinController do
  use EmergencyResponseWeb, :controller

  alias EmergencyResponseWeb.LoginLimiter
  alias EmergencyResponseWeb.Plugs.RequirePin

  def new(conn, _params) do
    if RequirePin.authorized?(get_session(conn)) do
      redirect(conn, to: ~p"/")
    else
      render(conn, :new, error: nil)
    end
  end

  def create(conn, params) do
    case LoginLimiter.attempt(conn.remote_ip) do
      :ok ->
        if RequirePin.valid_pin?(params["pin"]), do: log_in(conn), else: wrong_pin(conn)

      {:wait, seconds} ->
        minutes = ceil(seconds / 60)

        conn
        |> put_status(:too_many_requests)
        |> put_resp_header("retry-after", to_string(seconds))
        |> render(:new,
          error:
            ngettext(
              "Too many wrong attempts. Try again in one minute.",
              "Too many wrong attempts. Try again in %{count} minutes.",
              minutes
            )
        )
    end
  end

  def delete(conn, _params) do
    conn
    |> configure_session(drop: true)
    |> redirect(to: ~p"/login")
  end

  defp log_in(conn) do
    LoginLimiter.reset(conn.remote_ip)
    locale = get_session(conn, "locale")

    conn
    |> configure_session(renew: true)
    |> RequirePin.authorize()
    |> put_session("locale", locale)
    |> redirect(to: ~p"/")
  end

  defp wrong_pin(conn), do: render(conn, :new, error: gettext("Wrong PIN"))
end
