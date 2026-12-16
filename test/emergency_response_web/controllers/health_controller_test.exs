defmodule EmergencyResponseWeb.HealthControllerTest do
  use EmergencyResponseWeb.ConnCase, async: false

  test "answers without PIN or session", %{conn: conn} do
    Application.put_env(:emergency_response, :access_pin, "4711")
    on_exit(fn -> Application.put_env(:emergency_response, :access_pin, "") end)

    conn = get(conn, ~p"/health")

    assert response(conn, 200) == "ok"
    assert get_resp_header(conn, "set-cookie") == []
  end
end
