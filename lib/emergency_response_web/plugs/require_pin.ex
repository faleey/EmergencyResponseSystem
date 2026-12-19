defmodule EmergencyResponseWeb.Plugs.RequirePin do
  @moduledoc """
  Lets a browser in that has logged in, and says as what (`access/1`):

  - `{:account, account}`: a person with their own login, on a board on the internet
    (`EmergencyResponse.Accounts`). The request then works on that board.
  - `{:device, link}`: a big screen or printout opened with its device link; only the
    big screen and the printout.
  - `:setup`: the board password of a board without accounts (a board from before
    personal logins); only to create its first admin.
  - `:pin`: the one board on a laptop, with its ACCESS_PIN or without one.

  The plug takes the kinds a route allows (`allow:`, default `[:account, :pin]`) and sends
  any other to its own start page. The login in the session is keyed with something
  that changes when it is withdrawn (new password, deactivation, deleted link), so it
  stops working at once.
  """
  import Plug.Conn

  alias EmergencyResponse.{Accounts, Boards}
  alias EmergencyResponse.Accounts.{Account, DeviceLink}
  alias EmergencyResponse.Boards.Board

  def init(opts), do: Keyword.get(opts, :allow, [:account, :pin])

  def call(conn, allowed) do
    access = access(get_session(conn))

    cond do
      access == :none ->
        conn |> Phoenix.Controller.redirect(to: "/login") |> halt()

      kind(access) in allowed ->
        assign(conn, :access, access)

      true ->
        conn |> Phoenix.Controller.redirect(to: home(access)) |> halt()
    end
  end

  def kind({kind, _}), do: kind
  def kind(kind) when is_atom(kind), do: kind

  @doc "Where a login of this kind starts."
  def home({:device, _}), do: "/screen"
  def home(:setup), do: "/setup"
  def home(_), do: "/"

  @doc """
  What the session may do, see the module doc, or `:none`. With several boards the
  current process works on the session's board afterwards.
  """
  def access(session) do
    if Boards.enabled?() do
      with %Board{} = board <- Boards.get(session["board"]),
           :ok <- Boards.enter(board.code),
           access when access != :none <- board_access(board, session) do
        access
      else
        _ ->
          Boards.leave()
          :none
      end
    else
      if not login_required?() or valid_key?(session, pin()), do: :pin, else: :none
    end
  end

  defp board_access(board, %{"account" => id} = session) do
    case Accounts.get_account(id) do
      %Account{active: true} = account ->
        if valid_key?(session, account_secret(board, account)),
          do: {:account, account},
          else: :none

      _ ->
        :none
    end
  end

  defp board_access(board, %{"device" => id} = session) do
    case Accounts.get_device_link(id) do
      %DeviceLink{kind: "display"} = link ->
        if valid_key?(session, device_secret(board, link)), do: {:device, link}, else: :none

      _ ->
        :none
    end
  end

  # The shared password of a board from before personal logins: only until its first
  # admin exists.
  defp board_access(board, session) do
    if valid_key?(session, secret(board)) and not Accounts.any?(), do: :setup, else: :none
  end

  @doc "Lets the current process in if the session may use the board's pages."
  def enter(session), do: kind(access(session)) in [:account, :pin]

  defp valid_key?(session, secret),
    do: is_binary(session["key"]) and Plug.Crypto.secure_compare(session["key"], key(secret))

  ## Logging in

  @doc "Remembers the login with the PIN of the laptop's board. A new PIN logs all out."
  def log_in(conn), do: put_session(conn, "key", key(pin()))

  @doc "With the board password, to create the board's first admin."
  def log_in(conn, %Board{} = board) do
    conn
    |> put_session("board", board.code)
    |> put_session("key", key(secret(board)))
    |> put_session("live_socket_id", "board:#{board.code}")
  end

  def log_in(conn, %Board{} = board, %Account{} = account) do
    conn
    |> put_session("board", board.code)
    |> put_session("account", account.id)
    |> put_session("key", key(account_secret(board, account)))
    |> put_session("live_socket_id", account_socket(board.code, account.id))
  end

  def log_in(conn, %Board{} = board, %DeviceLink{} = link) do
    conn
    |> put_session("board", board.code)
    |> put_session("device", link.id)
    |> put_session("key", key(device_secret(board, link)))
    |> put_session("live_socket_id", device_socket(board.code, link.id))
  end

  @doc "Closes the open pages of an account or a device link; they cannot come back."
  def disconnect(code, %Account{id: id}), do: broadcast_disconnect(account_socket(code, id))
  def disconnect(code, %DeviceLink{id: id}), do: broadcast_disconnect(device_socket(code, id))

  @doc "Closes the pages opened with the board password of a board without logins."
  def disconnect_board(code), do: broadcast_disconnect("board:#{code}")

  defp broadcast_disconnect(topic),
    do: EmergencyResponseWeb.Endpoint.broadcast(topic, "disconnect", %{})

  defp account_socket(code, id), do: "account:#{code}:#{id}"
  defp device_socket(code, id), do: "device:#{code}:#{id}"

  def login_required?, do: Boards.enabled?() or pin() not in [nil, ""]

  def valid_pin?(given) when is_binary(given), do: Plug.Crypto.secure_compare(given, pin())
  def valid_pin?(_), do: false

  defp pin, do: Application.get_env(:emergency_response, :access_pin, "")

  defp secret(%Board{} = board), do: board.code <> ":" <> board.password

  defp account_secret(%Board{code: code}, %Account{id: id, session_token: token}),
    do: "account:#{code}:#{id}:#{token}"

  defp device_secret(%Board{code: code}, %DeviceLink{id: id, token_hash: hash}),
    do: "device:#{code}:#{id}:#{hash}"

  # Keyed, as the content of the session cookie is readable in the browser.
  defp key(secret) do
    key = EmergencyResponseWeb.Endpoint.config(:secret_key_base)
    :hmac |> :crypto.mac(:sha256, key, "access:" <> secret) |> Base.url_encode64()
  end
end
