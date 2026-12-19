defmodule EmergencyResponseWeb.Operator do
  @moduledoc """
  The login of the server's operator, for the overview of all boards at `/operator`
  (`EmergencyResponseWeb.OperatorLive`). Only with several boards and an
  OPERATOR_PASSWORD; a new password logs the operator out everywhere.

  The operator's login is separate from a board's: the same browser can be logged in to
  a board and as operator at once.
  """
  import Plug.Conn

  alias EmergencyResponse.Boards

  @min_password 12

  def min_password, do: @min_password

  @doc "Whether the operator's pages are there."
  def enabled?, do: Boards.enabled?() and password() != ""

  def valid_password?(given) when is_binary(given),
    do: enabled?() and Plug.Crypto.secure_compare(given, password())

  def valid_password?(_), do: false

  def log_in(conn), do: put_session(conn, "operator", key())
  def log_out(conn), do: delete_session(conn, "operator")

  @doc "Whether the session is the operator's."
  def logged_in?(session) do
    enabled?() and is_binary(session["operator"]) and
      Plug.Crypto.secure_compare(session["operator"], key())
  end

  defp password, do: Application.get_env(:emergency_response, :operator_password) || ""

  # The session cookie is readable in the browser, so it holds a key, not the password.
  defp key do
    secret = EmergencyResponseWeb.Endpoint.config(:secret_key_base)
    :hmac |> :crypto.mac(:sha256, secret, "operator:" <> password()) |> Base.url_encode64()
  end
end
