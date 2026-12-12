defmodule EmergencyResponseWeb.ReportLiveTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations

  setup %{conn: conn} do
    {:ok, north} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, south} = Operations.create_station(%{"name" => "Beispielwil"}, "t")

    {:ok, ptf} =
      Operations.create_team(%{"name" => "4 PTF", "station_id" => south.id}, "t")

    home(north)
    %{conn: init_test_session(conn, %{"locale" => "de"}), north: north, south: south, ptf: ptf}
  end

  defp home(station) do
    {:ok, _} =
      Operations.update_settings(
        Operations.get_settings(),
        %{"home_station_id" => station && station.id},
        "t"
      )
  end

  @mail """
  > LAGEMELDUNG Beispielwil
  > Stand: 12.12.2026 20:15
  > Gemeldet von: Muster
  >
  > AdF anwesend: 14
  > AdF frei: 6
  >
  > EINHEITEN
  > - 4 PTF: Verfügbar, 4 AdF
  > - Gruppe Sand: Vor Ort, 4 AdF
  """

  defp paste(view, text), do: view |> form("#mail-form", %{"text" => text}) |> render_submit()

  test "asks for the own firehouse first", ctx do
    home(nil)
    {:ok, view, _} = live(ctx.conn, ~p"/report")
    assert has_element?(view, "#report-no-home")
  end

  test "the secondary command post gets its report as text and mail", ctx do
    home(ctx.south)
    {:ok, 2} = Operations.import_members("Muster Hans\nBeispiel Anna", ctx.south.id, "t")
    [anna, hans] = Operations.list_members()
    {:ok, _} = Operations.place_member(hans, ctx.ptf.id, "t")
    {:ok, _} = Operations.check_in(anna, ctx.south.id, "t")

    {:ok, view, _} = live(ctx.conn, ~p"/report")
    assert has_element?(view, "#report-text", "LAGEMELDUNG Beispielwil")
    assert has_element?(view, "#report-text", "AdF anwesend: 2")
    assert has_element?(view, "#report-text", "AdF frei: 1")
    assert has_element?(view, "#report-text", "- 4 PTF: Verfügbar, 1 AdF")
    assert has_element?(view, ~s(#mail-report[href^="mailto:?subject=Lagemeldung%20Beispielwil"]))

    view |> element("#log-sent") |> render_click()
    assert hd(Operations.list_journal()).event == "report_sent"
  end

  test "a pasted mail updates units, adds groups and the numbers", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/report/receive")
    paste(view, @mail)
    view |> form("#report-form") |> render_submit()

    ptf = Operations.get_team!(ctx.ptf.id)
    assert {ptf.status, ptf.members} == {"available", 4}

    sand = Enum.find(Operations.list_teams(), &(&1.name == "Gruppe Sand"))
    assert {sand.kind, sand.status, sand.members} == {"group", "on_site", 4}
    assert sand.station_id == ctx.south.id

    assert %{present: 14, free: 6, channel: "mail"} =
             Operations.latest_reports()[ctx.south.id]

    assert Operations.stats().present == 14

    {:ok, board, _} = live(ctx.conn, ~p"/")
    assert has_element?(board, "#report-badge-#{ctx.south.id}", "14 AdF")
    refute has_element?(board, "#report-badge-#{ctx.north.id}")
  end

  test "a unit we sent to an incident is not pulled off by a report", ctx do
    {:ok, incident} = Operations.create_incident(%{"title" => "Baum"}, [ctx.ptf.id], "t")
    {:ok, view, _} = live(ctx.conn, ~p"/report/receive")
    paste(view, @mail)
    assert has_element?(view, "#report-warnings", "4 PTF")
    view |> form("#report-form") |> render_submit()

    assert Operations.get_team!(ctx.ptf.id).incident_id == incident.id
  end

  test "a phone report is typed in, including a new group", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/report/receive")
    view |> form("#report-form", station_report: %{present: 9}) |> render_change()
    view |> element("#add-unit") |> render_click()

    view
    |> form("#report-form", %{
      "station_report" => %{free: 3, reporter: "Muster"},
      "units" => %{
        "0" => %{"status" => "break", "members" => "2"},
        "1" => %{"name" => "Gruppe Nord", "status" => "available", "members" => "4"}
      }
    })
    |> render_submit()

    assert %{present: 9, free: 3, channel: "phone"} = Operations.latest_reports()[ctx.south.id]
    assert Operations.get_team!(ctx.ptf.id).status == "break"
    assert Enum.any?(Operations.list_teams(), &(&1.name == "Gruppe Nord" and &1.members == 4))
  end

  test "rejects text that is not a report or comes from our own firehouse", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/report/receive")
    paste(view, "Guten Tag")
    assert has_element?(view, "#flash-error")
    paste(view, String.replace(@mail, "Beispielwil", "Musterdorf"))
    assert has_element?(view, "#flash-error")
    assert Operations.latest_reports() == %{}
  end

  test "no QR code for the firehouse that is not reachable", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/presence/#{ctx.south.id}")
    assert has_element?(view, "#remote-hint")
    refute has_element?(view, "#show-qr")

    {:ok, view, _} = live(ctx.conn, ~p"/presence/#{ctx.north.id}")
    assert has_element?(view, "#show-qr")
  end

  test "reset deletes the reports", ctx do
    {:ok, _} =
      Operations.record_report(
        ctx.south,
        %{"present" => 3, "reported_at" => DateTime.utc_now()},
        [],
        "t"
      )

    {:ok, :reset} = Operations.reset_event("t")
    assert Operations.latest_reports() == %{}
  end
end
