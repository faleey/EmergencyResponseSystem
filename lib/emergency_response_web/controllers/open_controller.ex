defmodule EmergencyResponseWeb.OpenController do
  @moduledoc """
  Opens a new board with its first admin, and shows the board's code and address to its
  people. Only with several boards.

  Opening needs the OPENING_CODE, which the operator of the server gives to the fire
  brigades. Otherwise anybody on the internet could create boards here. Without an
  OPENING_CODE only the operator opens boards (`EmergencyResponseWeb.OperatorLive`).
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.{Accounts, Boards}
  alias EmergencyResponse.Accounts.Account
  alias EmergencyResponseWeb.LoginLimiter
  alias EmergencyResponseWeb.Plugs.RequirePin

  plug :only_with_boards
  plug :only_self_service when action in [:new, :create]

  def new(conn, _params), do: form(conn, nil, %{})

  def create(conn, params) do
    name = text(params["name"])
    admin = %{"name" => text(params["admin_name"]), "username" => text(params["username"])}
    password = text(params["password"])

    with :ok <- LoginLimiter.attempt(conn.remote_ip),
         true <- valid_opening_code?(params["opening_code"]),
         :ok <- Accounts.check_first_admin(admin, password),
         {:ok, board} <- Boards.open(name),
         :ok <- Boards.enter(board.code),
         {:ok, account} <- Accounts.create_first_admin(admin, password) do
      LoginLimiter.reset(conn.remote_ip)

      conn
      |> configure_session(renew: true)
      |> RequirePin.log_in(board, account)
      |> redirect(to: ~p"/access")
    else
      {:wait, seconds} ->
        conn
        |> put_status(:too_many_requests)
        |> form(LoginLimiter.message(seconds), params)

      false ->
        form(conn, gettext("The opening code is wrong."), params)

      {:error, :invalid_name} ->
        form(conn, gettext("Please enter a name (80 characters at most)."), params)

      {:error, :invalid_admin} ->
        form(conn, admin_error(), params)

      {:error, :weak_password} ->
        form(conn, password_error(), params)

      {:error, _} ->
        form(
          conn,
          gettext("The board could not be created. Please contact the operator."),
          params
        )
    end
  end

  @doc false
  def admin_error,
    do:
      gettext(
        "Please enter your name and a username of 2 to 40 letters a–z, digits, dot, dash or underscore."
      )

  @doc false
  def password_error,
    do:
      gettext("The password needs at least %{count} characters.", count: Accounts.min_password())

  def show(conn, _params) do
    board = Boards.get(Boards.current())

    render(conn, :show,
      board: board,
      link: url(~p"/login?#{[board: board.code]}"),
      admin?: match?({:account, %Account{role: "admin"}}, conn.assigns.access)
    )
  end

  defp form(conn, error, params) do
    render(conn, :new,
      error: error,
      name: text(params["name"]),
      admin_name: text(params["admin_name"]),
      username: text(params["username"])
    )
  end

  defp text(value) when is_binary(value), do: value
  defp text(_), do: ""

  defp valid_opening_code?(given) when is_binary(given) do
    code = Application.get_env(:emergency_response, :opening_code, "")
    code != "" and Plug.Crypto.secure_compare(String.trim(given), code)
  end

  defp valid_opening_code?(_), do: false

  @doc "Whether fire brigades open their boards themselves, with the OPENING_CODE."
  def self_service?,
    do: Boards.enabled?() and Application.get_env(:emergency_response, :opening_code, "") != ""

  defp only_self_service(conn, _opts) do
    if self_service?() do
      conn
    else
      conn
      |> put_flash(:info, gettext("New boards are opened by the operator of this server."))
      |> redirect(to: ~p"/login")
      |> halt()
    end
  end

  defp only_with_boards(conn, _opts),
    do: if(Boards.enabled?(), do: conn, else: conn |> redirect(to: ~p"/") |> halt())
end
