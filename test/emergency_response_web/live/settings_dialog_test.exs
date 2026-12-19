defmodule EmergencyResponseWeb.SettingsDialogTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Backup, FakeS3, Offsite, Operations, Personnel}

  setup %{conn: conn} do
    {:ok, station} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, team} = Operations.create_team(%{"name" => "5 MZF", "station_id" => station.id}, "t")
    {:ok, incident} = Operations.create_incident(%{"title" => "Keller"}, [team.id], "t")
    conn = init_test_session(conn, %{"locale" => "de"})
    %{conn: conn, station: station, team: team, incident: incident}
  end

  defp configure_backup(dir) do
    Application.put_env(:emergency_response, Backup, dir: dir)
    on_exit(fn -> Application.delete_env(:emergency_response, Backup) end)
  end

  test "settings show the running version", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    assert view |> element("#app-version") |> render() =~
             EmergencyResponse.version()
  end

  test "every dialog opens and survives a change by somebody else", ctx do
    {:ok, 1} = Personnel.import_members("Kpl Muster Hans", ctx.station.id, "t")
    [member] = Personnel.list_members()
    [type | _] = Operations.list_incident_types()

    for {path, dialog} <- [
          {~p"/incidents/new", "#incident-modal"},
          {~p"/incidents/#{ctx.incident.id}", "#incident-modal"},
          {~p"/teams/new", "#team-modal"},
          {~p"/teams/#{ctx.team.id}", "#team-modal"},
          {~p"/teams/#{ctx.team.id}/crew", "#crew-modal"},
          {~p"/teams/#{ctx.team.id}/messages", "#messages-modal"},
          {~p"/members/#{member.id}/messages", "#member-messages-modal"},
          {~p"/announcements", "#announcements-modal"},
          {~p"/stations/new", "#station-modal"},
          {~p"/stations/#{ctx.station.id}", "#station-modal"},
          {~p"/types/new", "#type-modal"},
          {~p"/types/#{type.id}", "#type-modal"},
          {~p"/settings", "#settings-modal"}
        ] do
      {:ok, view, _} = live(ctx.conn, path)
      assert has_element?(view, dialog), path
      {:ok, _} = Operations.add_note(%{"note" => "x"}, "Andere")
      assert has_element?(view, dialog), path
    end
  end

  test "the board is reset from the settings", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/settings")
    view |> element("#reset-event") |> render_click()
    assert_patch(view, ~p"/")
    assert Operations.list_incidents(:all) == []
  end

  @tag :tmp_dir
  test "settings show whether the copy away from the server went out", ctx do
    configure_backup(ctx.tmp_dir)
    {:ok, view, _} = live(ctx.conn, ~p"/settings")
    refute has_element?(view, "#offsite-status")

    before = Application.get_env(:emergency_response, Offsite)
    on_exit(fn -> Application.put_env(:emergency_response, Offsite, before) end)

    Application.put_env(
      :emergency_response,
      Offsite,
      Keyword.merge(before,
        endpoint: "https://storage.example.ch",
        bucket: "bucket",
        access_key_id: "id",
        secret_access_key: "secret",
        passphrase: "a long passphrase for the test"
      )
    )

    store = start_supervised!(FakeS3)
    Req.Test.stub(Offsite, &FakeS3.call(&1, store))

    {:ok, view, _} = live(ctx.conn, ~p"/settings")
    view |> element("#reset-event") |> render_click()
    {:ok, view, _} = live(ctx.conn, ~p"/settings")

    assert view |> element("#offsite-status") |> render() =~ "Letzte verschlüsselte Kopie"
    assert [_archive] = Map.keys(FakeS3.objects(store))
  end

  test "nothing is deleted if the archive cannot be written", ctx do
    configure_backup("/does/not/exist")
    {:ok, view, _} = live(ctx.conn, ~p"/settings")
    view |> element("#reset-event") |> render_click()

    assert has_element?(view, "#flash-error")
    assert [_] = Operations.list_incidents(:all)
    assert Operations.all_journal() != []
  end

  @tag :tmp_dir
  test "a reset leaves an archive behind", %{tmp_dir: dir} do
    configure_backup(dir)
    assert {:ok, :reset} = Operations.reset_event("t")
    assert [archive] = File.ls!(dir)
    assert archive =~ ~r/^archive-.*\.db$/
  end

  test "a failed backup is shown on the board", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/")
    refute has_element?(view, "#backup-warning")

    EmergencyResponse.Cache.put({Backup, nil}, %{
      Backup.status()
      | at: nil,
        error: "no such file or directory"
    })

    on_exit(fn -> EmergencyResponse.Cache.delete({Backup, nil}) end)
    send(view.pid, :tick)
    assert has_element?(view, "#backup-warning")
  end

  test "a firehouse somebody else has deleted can neither be saved nor deleted", ctx do
    for submit <- [
          &(&1 |> form("#station-form", station: %{name: "Anders"}) |> render_submit()),
          &(&1 |> element("#delete-station") |> render_click())
        ] do
      {:ok, station} = Operations.create_station(%{"name" => "Beispielwil"}, "t")
      {:ok, view, _} = live(ctx.conn, ~p"/stations/#{station.id}")
      {:ok, _} = Operations.delete_station(station, "Andere")
      submit.(view)

      assert_patch(view, ~p"/")
      assert has_element?(view, "#flash-error")
    end
  end

  @tag :tmp_dir
  test "a standby laptop fetches the server's copy and takes it over", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/settings")
    refute has_element?(view, "#standby-status")

    before = Application.get_env(:emergency_response, EmergencyResponse.Standby)
    on_exit(fn -> Application.put_env(:emergency_response, EmergencyResponse.Standby, before) end)

    Application.put_env(:emergency_response, EmergencyResponse.Standby,
      url: "https://board.example.com",
      key: "123456-key",
      req_options: [plug: {Req.Test, EmergencyResponse.Standby}]
    )

    # The server's copy: the same version, without the laptop's incidents.
    {:ok, copy} =
      Backup.write(EmergencyResponse.Repo.config()[:database], ctx.tmp_dir, "server")

    Req.Test.stub(EmergencyResponse.Standby, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("x-board-name", "Feuerwehr%20Nord")
      |> Plug.Conn.send_resp(200, File.read!(copy))
    end)

    pid = start_supervised!(EmergencyResponse.Standby)
    Req.Test.allow(EmergencyResponse.Standby, self(), pid)
    on_exit(fn -> File.rm_rf(Path.dirname(EmergencyResponse.Standby.copy_path())) end)
    EmergencyResponse.Cache.delete({EmergencyResponse.Standby, :status})

    {:ok, view, _} = live(ctx.conn, ~p"/settings")
    assert has_element?(view, "#standby-status")
    refute has_element?(view, "#take-over")

    view |> element("#fetch-standby") |> render_click()
    assert view |> element("#standby-status") |> render() =~ "Feuerwehr Nord"

    # The server is updated, the laptop is not: the board and the settings say so.
    newer = Path.join(ctx.tmp_dir, "newer.db")
    File.cp!(copy, newer)
    {:ok, db} = Exqlite.Sqlite3.open(newer)
    :ok = Exqlite.Sqlite3.execute(db, "DELETE FROM schema_migrations")
    :ok = Exqlite.Sqlite3.close(db)
    Req.Test.stub(EmergencyResponse.Standby, &Plug.Conn.send_resp(&1, 200, File.read!(newer)))

    refute has_element?(view, "#standby-warning")
    view |> element("#fetch-standby") |> render_click()
    assert has_element?(view, "#standby-error", "andere Version")
    send(view.pid, :tick)
    assert has_element?(view, "#standby-warning")

    view |> element("#take-over") |> render_click()
    assert_redirect(view, ~p"/")
    assert Operations.list_incidents(:all) == []
  end
end
