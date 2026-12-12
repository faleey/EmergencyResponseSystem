defmodule EmergencyResponseWeb.PinController do
  @moduledoc "Login with the PIN of the only board, or with code and password of one of several."
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.Boards
  alias EmergencyResponseWeb.LoginLimiter
  alias EmergencyResponseWeb.Plugs.RequirePin

  # A link with a board's code is also meant for devices that are on another board.
  def new(conn, %{"board" => code}) when is_binary(code), do: form(conn, nil, code)

  def new(conn, _params) do
    if RequirePin.enter(get_session(conn)),
      do: redirect(conn, to: ~p"/"),
      else: form(conn, nil, "")
  end

  def create(conn, params) do
    case LoginLimiter.attempt(conn.remote_ip) do
      :ok ->
        if Boards.enabled?(), do: join(conn, params), else: check_pin(conn, params)

      {:wait, seconds} ->
        conn
        |> put_status(:too_many_requests)
        |> put_resp_header("retry-after", to_string(seconds))
        |> form(LoginLimiter.message(seconds), params["board"])
    end
  end

  def delete(conn, _params) do
    conn
    |> configure_session(drop: true)
    |> redirect(to: ~p"/login")
  end

  defp join(conn, params) do
    case Boards.authenticate(params["board"], params["password"]) do
      {:ok, board} -> logged_in(conn, &RequirePin.log_in(&1, board))
      :error -> form(conn, gettext("Code or password is wrong."), params["board"])
    end
  end

  defp check_pin(conn, params) do
    if RequirePin.valid_pin?(params["pin"]),
      do: logged_in(conn, &RequirePin.log_in/1),
      else: form(conn, gettext("Wrong PIN"), nil)
  end

  defp logged_in(conn, log_in) do
    LoginLimiter.reset(conn.remote_ip)

    conn
    |> configure_session(renew: true)
    |> log_in.()
    |> redirect(to: ~p"/")
  end

  defp form(conn, error, code) do
    template = if Boards.enabled?(), do: :join, else: :new
    render(conn, template, error: error, code: if(is_binary(code), do: code, else: ""))
  end
end
