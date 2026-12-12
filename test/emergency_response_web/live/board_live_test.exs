defmodule EmergencyResponseWeb.BoardLiveTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations

  setup %{conn: conn} do
    {:ok, team} = Operations.create_team(%{"name" => "Gruppe 1"}, "test")
    %{conn: init_test_session(conn, %{"locale" => "de"}), team: team}
  end

  test "renders the board in German", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/")
    assert html =~ "Einsatzlage"
    assert has_element?(view, "#panel-teams")
    assert has_element?(view, "#panel-incidents")
    assert has_element?(view, "#panel-journal")
  end

  test "creates an incident with an assigned team", %{conn: conn, team: team} do
    {:ok, view, _html} = live(conn, ~p"/incidents/new")

    view
    |> form("#incident-form",
      incident: %{type: "water_building", priority: "1", title: "Keller unter Wasser"}
    )
    |> render_submit(%{"incident" => %{"team_ids" => ["", to_string(team.id)]}})

    assert_patch(view, ~p"/")
    assert [incident] = Operations.list_incidents(:all)
    assert incident.title == "Keller unter Wasser"
    assert incident.status == "assigned"
    assert has_element?(view, "#incidents-#{incident.id}")
  end

  test "changes a team status from its card", %{conn: conn, team: team} do
    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#team-#{team.id}-status-unavailable") |> render_click()

    assert Operations.get_team!(team.id).status == "unavailable"
  end

  test "adds a journal note", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> form("#note-form", journal_entry: %{note: "Sandsäcke beim Magazin bereit"})
    |> render_submit()

    assert render(view) =~ "Sandsäcke beim Magazin bereit"
  end

  test "updates live when another device changes something", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    {:ok, incident} =
      Operations.create_incident(%{"type" => "tree", "title" => "Baum"}, [], "Andere")

    assert render(view) =~ "Baum"
    assert has_element?(view, "#incidents-#{incident.id}")
  end

  test "redirects to the PIN page when a PIN is configured", %{conn: conn} do
    Application.put_env(:emergency_response, :access_pin, "1234")
    on_exit(fn -> Application.put_env(:emergency_response, :access_pin, "") end)

    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/")
  end
end
