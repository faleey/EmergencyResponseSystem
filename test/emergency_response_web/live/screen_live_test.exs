defmodule EmergencyResponseWeb.ScreenLiveTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations

  setup do
    {:ok, station} =
      Operations.create_station(%{"name" => "Beispielwil", "lat" => 46.95, "lon" => 7.45}, "t")

    {:ok, team} = Operations.create_team(%{"name" => "4 PTF", "station_id" => station.id}, "t")
    %{station: station, team: team}
  end

  defp incident(attrs, team_ids) do
    {:ok, incident} =
      Operations.create_incident(Map.put_new(attrs, "type", "tree"), team_ids, "t")

    incident
  end

  test "opens from the board in its own window", %{conn: conn} do
    {:ok, board, _} = live(conn, ~p"/")
    assert has_element?(board, ~s(#screen-link[href="/screen"][target="_blank"]))
  end

  test "updates live when units and incidents change", %{conn: conn, team: team} do
    {:ok, view, _} = live(conn, ~p"/screen")
    assert has_element?(view, "#screen-incidents-empty")

    incident = incident(%{"address" => "Dorfweg 5"}, [team.id])
    assert has_element?(view, "#incidents-#{incident.id}", "4 PTF")
    assert has_element?(view, "#screen-team-#{team.id}", "Dorfweg 5")

    {:ok, _} = Operations.set_incident_status(incident, "done", "t")
    refute has_element?(view, "#incidents-#{incident.id}")
    refute has_element?(view, "#screen-team-#{team.id}", "Dorfweg 5")
  end

  test "the map has units at their firehouse or at their incident", %{conn: conn, team: team} do
    {:ok, view, _} = live(conn, ~p"/screen")
    view |> element("#screen-map") |> render_hook("map_ready")
    assert_reply view, %{incidents: [], stations: [%{teams: [%{name: "4 PTF"}]}]}

    incident(%{"lat" => 46.95, "lon" => 7.45}, [team.id])

    assert_push_event view, "screen:map", %{
      incidents: [%{lat: 46.95, teams: [%{name: "4 PTF"}]}],
      stations: [%{teams: []}]
    }
  end

  test "crew feedback shows until acknowledged, support first", %{conn: conn, team: team} = ctx do
    incident(%{}, [team.id])
    {:ok, 1} = Operations.import_members("Kpl Muster Hans", ctx.station.id, "t")
    {:ok, member} = Operations.place_member(hd(Operations.list_members()), team.id, "t")

    {:ok, view, _} = live(conn, ~p"/screen")
    refute has_element?(view, "#screen-alerts")

    for n <- 1..3, do: {:ok, _} = Operations.crew_feedback(member, "message", "Meldung #{n}")
    {:ok, support} = Operations.crew_feedback(member, "support", "Pumpe")

    assert has_element?(view, "#screen-alert-#{support.id}:first-child", "Pumpe")
    assert has_element?(view, "#screen-more-alerts", "+1")

    for f <- Operations.recent_feedback(team.id), do: Operations.acknowledge_feedback(f.id, "t")
    refute has_element?(view, "#screen-alerts")
  end
end
