defmodule EmergencyResponseWeb.PinController do
  @moduledoc """
  Login with the PIN of the laptop's board, or on the internet with the board's code and
  one's own username and password (`EmergencyResponse.Accounts`).
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.{Accounts, Boards}
  alias EmergencyResponse.Boards.Board
  alias EmergencyResponseWeb.LoginLimiter
  alias EmergencyResponseWeb.Plugs.RequirePin

  # A link with a board's code is also meant for devices that are on another board.
  def new(conn, %{"board" => code} = params) when is_binary(code), do: form(conn, nil, params)

  def new(conn, _params) do
    if RequirePin.enter(get_session(conn)),
      do: redirect(conn, to: ~p"/"),
      else: form(conn, nil, %{})
  end

  def create(conn, params) do
    case LoginLimiter.attempt(conn.remote_ip) do
      :ok ->
        if Boards.enabled?(), do: join(conn, params), else: check_pin(conn, params)

      {:wait, seconds} ->
        conn
        |> put_status(:too_many_requests)
        |> put_resp_header("retry-after", to_string(seconds))
        |> form(LoginLimiter.message(seconds), params)
    end
  end

  def delete(conn, _params) do
    conn
    |> configure_session(drop: true)
    |> redirect(to: ~p"/login")
  end

  # With several boards: the board's code and the person's username and password. A
  # board from before personal logins is entered once with its board password, to
  # create its first admin.
  defp join(conn, params) do
    code = params["board"] |> text() |> String.replace(~r/\D/, "")
    username = params["username"] |> text() |> String.trim()
    password = text(params["password"])

    with %Board{} = board <- Boards.get(code),
         :ok <- Boards.enter(board.code) do
      cond do
        username != "" ->
          case Accounts.authenticate(username, password) do
            {:ok, account} ->
              account = Accounts.touch_login(account)
              logged_in(conn, &RequirePin.log_in(&1, board, account), ~p"/")

            :error ->
              wrong(conn, params)
          end

        Accounts.any?() ->
          form(conn, gettext("Please enter your username."), params)

        Boards.authenticate(code, password) != :error ->
          logged_in(conn, &RequirePin.log_in(&1, board), ~p"/setup")

        true ->
          wrong(conn, params)
      end
    else
      {:error, :deactivated} ->
        form(
          conn,
          gettext("This board is deactivated. Please contact the operator of the server."),
          params
        )

      _ ->
        EmergencyResponse.Accounts.Password.no_user_verify()
        wrong(conn, params)
    end
  end

  defp wrong(conn, params),
    do: form(conn, gettext("Board code, username or password is wrong."), params)

  defp check_pin(conn, params) do
    if RequirePin.valid_pin?(params["pin"]),
      do: logged_in(conn, &RequirePin.log_in/1, ~p"/"),
      else: form(conn, gettext("Wrong PIN"), %{})
  end

  defp logged_in(conn, log_in, to) do
    LoginLimiter.reset(conn.remote_ip)

    conn
    |> configure_session(renew: true)
    |> log_in.()
    |> redirect(to: to)
  end

  defp form(conn, error, params) do
    template = if Boards.enabled?(), do: :join, else: :new

    render(conn, template,
      error: error,
      code: text(params["board"]),
      username: text(params["username"])
    )
  end

  defp text(value) when is_binary(value), do: value
  defp text(_), do: ""
end
