defmodule EmergencyResponseWeb.Plugs.RequirePin do
  @moduledoc """
  Redirects to the login page unless this browser has logged in.

  With several boards (see `EmergencyResponse.Boards`) that takes a board's code and
  password; the request then works on this board. With a single board it takes the
  ACCESS_PIN, if one is set.
  """
  import Plug.Conn

  alias EmergencyResponse.Boards
  alias EmergencyResponse.Boards.Board

  def init(opts), do: opts

  def call(conn, _opts) do
    if enter(get_session(conn)) do
      conn
    else
      conn
      |> Phoenix.Controller.redirect(to: "/login")
      |> halt()
    end
  end

  @doc """
  Lets the current process in, if the session has passed the check of the current PIN
  or password. With several boards it then works on the session's board.
  """
  def enter(session) do
    if Boards.enabled?() do
      case Boards.get(session["board"]) do
        %Board{} = board -> valid_key?(session, secret(board)) and Boards.enter(board.code) == :ok
        nil -> false
      end
    else
      not login_required?() or valid_key?(session, pin())
    end
  end

  defp valid_key?(session, secret),
    do: is_binary(session["key"]) and Plug.Crypto.secure_compare(session["key"], key(secret))

  @doc "Remembers the login. A new PIN or password logs all devices out."
  def log_in(conn), do: put_session(conn, "key", key(pin()))

  def log_in(conn, %Board{} = board) do
    conn
    |> put_session("board", board.code)
    |> put_session("key", key(secret(board)))
    |> put_session("live_socket_id", live_socket_id(board.code))
  end

  @doc "Closes the open pages of a board's devices. Those still logged in reconnect."
  def disconnect_all(code),
    do: EmergencyResponseWeb.Endpoint.broadcast(live_socket_id(code), "disconnect", %{})

  defp live_socket_id(code), do: "board:#{code}"

  def login_required?, do: Boards.enabled?() or pin() not in [nil, ""]

  def valid_pin?(given) when is_binary(given), do: Plug.Crypto.secure_compare(given, pin())
  def valid_pin?(_), do: false

  defp pin, do: Application.get_env(:emergency_response, :access_pin, "")

  defp secret(%Board{} = board), do: board.code <> ":" <> board.password

  # Keyed, as the content of the session cookie is readable in the browser.
  defp key(secret) do
    key = EmergencyResponseWeb.Endpoint.config(:secret_key_base)
    :hmac |> :crypto.mac(:sha256, key, "access:" <> secret) |> Base.url_encode64()
  end
end
