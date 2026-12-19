defmodule EmergencyResponseWeb.HealthController do
  @moduledoc """
  `/health` for Docker's health check and the operator's monitoring: 200 "ok" while the
  data answers and the disk has room (`EmergencyResponse.Health`), 503 with the problems
  otherwise. Without PIN or session, and not logged, as it is asked every 30 seconds.
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.Health

  def show(conn, _params) do
    case Health.problems() do
      [] -> send_resp(conn, 200, "ok")
      problems -> send_resp(conn, 503, Enum.map_join(problems, "\n", &elem(&1, 1)))
    end
  end
end
