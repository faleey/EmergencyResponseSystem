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

    refute has_element?(view, "#team-details-#{team.id}")
    view |> element("#toggle-team-#{team.id}") |> render_click()
    view |> element("#team-#{team.id}-status-unavailable") |> render_click()

    assert Operations.get_team!(team.id).status == "unavailable"
  end

  test "only one unit is open at a time, and it stays open on changes", ctx do
    {:ok, other} = Operations.create_team(%{"name" => "Gruppe 2"}, "test")
    {:ok, view, _html} = live(ctx.conn, ~p"/")

    view |> element("#toggle-team-#{ctx.team.id}") |> render_click()
    {:ok, _} = Operations.set_team_status(other, "break", "Andere")
    assert has_element?(view, "#team-details-#{ctx.team.id}")

    view |> element("#toggle-team-#{other.id}") |> render_click()
    refute has_element?(view, "#team-details-#{ctx.team.id}")
    view |> element("#toggle-team-#{other.id}") |> render_click()
    refute has_element?(view, "#team-details-#{other.id}")
  end

  test "closing always asks first, also without a unit", %{conn: conn, team: team} do
    {:ok, without} = Operations.create_incident(%{"title" => "Baum"}, [], "EL")
    {:ok, with_team} = Operations.create_incident(%{"title" => "Keller"}, [team.id], "EL")
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#incident-#{without.id}-done[data-confirm]")
    assert has_element?(view, "#incident-#{with_team.id}-done[data-confirm]")
  end

  test "adds a journal note", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> form("#note-form", journal_entry: %{note: "Sandsäcke beim Magazin bereit"})
    |> render_submit()

    assert render(view) =~ "Sandsäcke beim Magazin bereit"
  end

  test "the journal shows new entries on top, and is empty after a reset", %{conn: conn} do
    {:ok, first} = Operations.add_note(%{"note" => "Erste"}, "EL")
    {:ok, view, _html} = live(conn, ~p"/")

    entries = fn ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#journal > li[id^=journal-]:not(#journal-empty)")
      |> LazyHTML.attribute("id")
    end

    {:ok, second} = Operations.add_note(%{"note" => "Zweite"}, "Andere")
    {:ok, third} = Operations.add_note(%{"note" => "Dritte"}, "Andere")

    ids = entries.()
    assert Enum.take(ids, 3) == Enum.map([third, second, first], &"journal-#{&1.id}")
    assert ids == Enum.uniq(ids)

    {:ok, :reset} = Operations.reset_event("EL")
    refute "journal-#{third.id}" in entries.()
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
