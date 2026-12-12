defmodule EmergencyResponseWeb.OpenController do
  @moduledoc """
  Opens a new board and shows the access data of the own one. Only with several boards.

  Opening needs the OPENING_CODE, which the operator of the server gives to the fire
  brigades. Otherwise anybody on the internet could create boards here.
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.Boards
  alias EmergencyResponseWeb.LoginLimiter
  alias EmergencyResponseWeb.Plugs.RequirePin

  plug :only_with_boards

  def new(conn, _params), do: form(conn, nil, "")

  def create(conn, params) do
    name = if is_binary(params["name"]), do: params["name"], else: ""

    with :ok <- LoginLimiter.attempt(conn.remote_ip),
         true <- valid_opening_code?(params["opening_code"]),
         {:ok, board} <- Boards.open(name) do
      LoginLimiter.reset(conn.remote_ip)

      conn
      |> configure_session(renew: true)
      |> RequirePin.log_in(board)
      |> redirect(to: ~p"/access")
    else
      {:wait, seconds} ->
        conn
        |> put_status(:too_many_requests)
        |> form(LoginLimiter.message(seconds), name)

      false ->
        form(conn, gettext("The opening code is wrong."), name)

      {:error, :invalid_name} ->
        form(conn, gettext("Please enter a name (80 characters at most)."), name)

      {:error, :not_available} ->
        form(conn, gettext("The board could not be created. Please contact the operator."), name)
    end
  end

  def show(conn, _params) do
    board = Boards.get(Boards.current())
    render(conn, :show, board: board, link: url(~p"/login?#{[board: board.code]}"))
  end

  def renew(conn, _params) do
    {:ok, board} = Boards.renew_password(Boards.current())
    RequirePin.disconnect_all(board.code)

    conn
    |> RequirePin.log_in(board)
    |> put_flash(:info, gettext("New password created. All other devices have been logged out."))
    |> redirect(to: ~p"/access")
  end

  defp form(conn, error, name), do: render(conn, :new, error: error, name: name)

  defp valid_opening_code?(given) when is_binary(given) do
    code = Application.get_env(:emergency_response, :opening_code, "")
    code != "" and Plug.Crypto.secure_compare(String.trim(given), code)
  end

  defp valid_opening_code?(_), do: false

  defp only_with_boards(conn, _opts),
    do: if(Boards.enabled?(), do: conn, else: conn |> redirect(to: ~p"/") |> halt())
end
