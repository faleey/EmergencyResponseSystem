defmodule EmergencyResponseWeb.HealthController do
  @moduledoc """
  `/health` for Docker's health check: 200 while the board can work with its data,
  503 otherwise. Without PIN or session, and not logged, as it is asked every 30 seconds.
  """
  use EmergencyResponseWeb, :controller

  def show(conn, _params) do
    if healthy?(),
      do: send_resp(conn, 200, "ok"),
      else: send_resp(conn, 503, "unavailable")
  end

  # On the internet every board opens its own database when it is used, so only the
  # supervisor of the boards is checked. In the command post's network the one database
  # has to answer.
  defp healthy? do
    if EmergencyResponse.internet?() do
      Process.whereis(EmergencyResponse.Boards) != nil
    else
      match?({:ok, _}, Ecto.Adapters.SQL.query(EmergencyResponse.Repo, "SELECT 1", []))
    end
  rescue
    _ -> false
  end
end
