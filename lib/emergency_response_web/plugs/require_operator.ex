defmodule EmergencyResponseWeb.Plugs.RequireOperator do
  @moduledoc "Lets only the server's operator in (`EmergencyResponseWeb.Operator`)."
  import Plug.Conn

  alias EmergencyResponseWeb.Operator

  def init(opts), do: opts

  def call(conn, _opts) do
    cond do
      not Operator.enabled?() ->
        conn |> send_resp(:not_found, "Not found") |> halt()

      Operator.logged_in?(get_session(conn)) ->
        conn

      true ->
        conn |> Phoenix.Controller.redirect(to: "/operator/login") |> halt()
    end
  end
end
