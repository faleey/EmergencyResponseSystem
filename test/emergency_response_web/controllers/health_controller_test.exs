defmodule EmergencyResponseWeb.HealthControllerTest do
  use EmergencyResponseWeb.ConnCase, async: false

  test "answers without PIN or session", %{conn: conn} do
    Application.put_env(:emergency_response, :access_pin, "4711")
    on_exit(fn -> Application.put_env(:emergency_response, :access_pin, "") end)

    conn = get(conn, ~p"/health")

    assert response(conn, 200) == "ok"
    assert get_resp_header(conn, "set-cookie") == []
  end

  test "reports a disk without room for the next backups", %{conn: conn} do
    Application.put_env(:emergency_response, :min_free_disk_mb, 1_000_000_000_000)
    on_exit(fn -> Application.delete_env(:emergency_response, :min_free_disk_mb) end)

    assert response(get(conn, ~p"/health"), 503) =~ "MB free on the disk"
  end

  @tag :tmp_dir
  test "with several boards, the database of a running board has to answer", ctx do
    Application.put_env(:emergency_response, :boards_dir, ctx.tmp_dir)
    on_exit(fn -> Application.put_env(:emergency_response, :boards_dir, nil) end)

    start_supervised!(EmergencyResponse.Boards)
    assert EmergencyResponse.Health.problems() == []

    {:ok, _board} = EmergencyResponse.Boards.open("Feuerwehr Nord")
    assert EmergencyResponse.Boards.responsive?()
    assert response(get(ctx.conn, ~p"/health"), 200) == "ok"

    stop_supervised!(EmergencyResponse.Boards)
    assert [{:database, _}] = EmergencyResponse.Health.problems()
  end
end
