defmodule EmergencyResponseWeb.ReportControllerTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest, only: [live: 2, has_element?: 2]

  alias EmergencyResponse.Operations

  setup %{conn: conn} do
    {:ok, team} = Operations.create_team(%{"name" => "TLF"}, "t")

    {:ok, incident} =
      Operations.create_incident(
        %{
          "type" => "water_building",
          "title" => "Keller",
          "address" => "Hauptstrasse 1",
          "contact" => "Frau Muster",
          "description" => "Wasser 30 cm"
        },
        [team.id],
        "EL"
      )

    %{conn: init_test_session(conn, %{"locale" => "en"}), team: team, incident: incident}
  end

  defp report(conn) do
    conn |> get(~p"/export/report?tz=120") |> html_response(200) |> LazyHTML.from_document()
  end

  defp text(document, selector), do: document |> LazyHTML.query(selector) |> LazyHTML.text()

  test "the report lists each incident with its units and what was reported", ctx do
    {:ok, _} =
      Operations.add_note(
        %{"note" => "Besitzer informiert", "incident_id" => ctx.incident.id},
        "EL"
      )

    {:ok, _} = Operations.set_incident_status(ctx.incident, "done", "EL")
    {:ok, _} = Operations.create_incident(%{"type" => "tree"}, [], "EL")

    document = report(ctx.conn)

    assert text(document, "#report-incidents") =~ "2"
    assert text(document, "#report-done") =~ "1"
    assert text(document, "#report-units") =~ "1"

    row = text(document, "#report-incident-#{ctx.incident.id}")
    assert row =~ "Keller"
    assert row =~ "Hauptstrasse 1"
    assert row =~ "Frau Muster"
    assert row =~ "Wasser 30 cm"
    assert row =~ "Besitzer informiert"
    # Closed, but the unit that was on it is still named.
    assert text(document, "#report-incident-#{ctx.incident.id} .report-unit") =~ "TLF"

    assert LazyHTML.query(document, "#report-deleted") |> Enum.empty?()
    assert LazyHTML.query(document, "#print-button[data-print]") |> Enum.count() == 1
  end

  test "deleted incidents have a list of their own", ctx do
    {:ok, _} = Operations.delete_incident(ctx.incident, "EL")
    document = report(ctx.conn)

    assert text(document, "#report-deleted") =~ "Keller"
    assert LazyHTML.query(document, "#report-incident-#{ctx.incident.id}") |> Enum.empty?()
  end

  test "the settings link to the report", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/settings")
    assert has_element?(view, "#open-report[href^='/export/report']")
  end

  test "the incidents' CSV names the units of a closed incident and its duration", ctx do
    {:ok, _} = Operations.set_incident_status(ctx.incident, "done", "EL")

    [headers, row] =
      ctx.conn
      |> get(~p"/export/incidents.csv")
      |> response(200)
      |> String.split("\r\n", trim: true)

    assert String.ends_with?(headers, ";Teams;Duration (min)")
    assert String.ends_with?(row, ";TLF;0")
  end
end
