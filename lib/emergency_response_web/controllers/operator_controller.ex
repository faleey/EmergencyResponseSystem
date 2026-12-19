defmodule EmergencyResponseWeb.OperatorController do
  @moduledoc "Login and logout of the server's operator (`EmergencyResponseWeb.Operator`)."
  use EmergencyResponseWeb, :controller

  alias EmergencyResponseWeb.{LoginLimiter, Operator}

  plug :only_when_enabled

  def new(conn, _params), do: render(conn, :new, error: nil)

  def create(conn, params) do
    with :ok <- LoginLimiter.attempt(conn.remote_ip),
         true <- Operator.valid_password?(params["password"]) do
      LoginLimiter.reset(conn.remote_ip)

      conn
      |> configure_session(renew: true)
      |> Operator.log_in()
      |> redirect(to: ~p"/operator")
    else
      {:wait, seconds} ->
        conn
        |> put_status(:too_many_requests)
        |> render(:new, error: LoginLimiter.message(seconds))

      false ->
        render(conn, :new, error: gettext("The operator password is wrong."))
    end
  end

  def delete(conn, _params) do
    conn
    |> Operator.log_out()
    |> redirect(to: ~p"/operator/login")
  end

  defp only_when_enabled(conn, _opts) do
    if Operator.enabled?(),
      do: conn,
      else: conn |> send_resp(:not_found, "Not found") |> halt()
  end
end
