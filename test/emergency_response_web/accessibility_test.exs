defmodule EmergencyResponseWeb.AccessibilityTest do
  @moduledoc "Every page and dialog, checked with `EmergencyResponse.Accessibility`."
  use EmergencyResponseWeb.ConnCase, async: false

  import EmergencyResponse.Accessibility
  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Messaging, Operations, Personnel}

  setup %{conn: conn} do
    place = %{"lat" => "47.0", "lon" => "8.0"}
    {:ok, station} = Operations.create_station(Map.put(place, "name", "Musterdorf"), "t")
    {:ok, other} = Operations.create_station(%{"name" => "Beispielwil"}, "t")

    {:ok, team} =
      Operations.create_team(
        %{"name" => "TLF", "callsign" => "11", "phone" => "1", "station_id" => station.id},
        "t"
      )

    {:ok, 3} = Personnel.import_members("Muster Hans\nBeispiel Anna\nTest Peter", station.id, "t")
    [anna, hans, _peter] = Personnel.list_members()
    {:ok, hans} = Personnel.place_member(hans, team.id, "t")
    {:ok, _} = Personnel.set_crew(team, [hans.id], "t")
    {:ok, _} = Personnel.check_in(anna, other.id, "t")

    {:ok, incident} =
      Operations.create_incident(
        Map.merge(place, %{
          "type" => "water_building",
          "title" => "Keller",
          "address" => "Hauptstrasse 1",
          "priority" => "1"
        }),
        [team.id],
        "EL"
      )

    {:ok, done} = Operations.create_incident(%{"type" => "tree"}, [], "EL")
    {:ok, _} = Operations.set_incident_status(done, "done", "EL")
    {:ok, _} = Operations.add_note(%{"note" => "Notiz", "incident_id" => incident.id}, "EL")

    {:ok, _} =
      Messaging.crew_feedback(Personnel.get_member(hans.id), "support", "Pumpe", incident.id)

    {:ok, _} = Messaging.send_message(Operations.get_team(team.id), %{"text" => "Zurück"}, "EL")
    {:ok, _} = Messaging.send_message(nil, %{"text" => "An alle", "on_screen" => "true"}, "EL")

    %{
      conn: put_connect_params(conn, %{"user_name" => "EL"}),
      station: station,
      team: team,
      hans: hans,
      anna: anna,
      incident: incident
    }
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp check(view, context) do
    view |> render() |> assert_accessible(context)
    view
  end

  test "the board, with cards open, as compact list and with all incidents", ctx do
    view = ctx.conn |> open(~p"/") |> check("board")
    view |> element("#toggle-team-#{ctx.team.id}") |> render_click()
    check(view, "open unit")
    view |> element("#filter-all") |> render_click()
    check(view, "all incidents")
    view |> element("#toggle-compact") |> render_click()
    check(view, "compact list")
    view |> element("#toggle-incident-#{ctx.incident.id}") |> render_click()
    check(view, "open incident in the compact list")
  end

  test "the dialogs of the board", ctx do
    for path <- [
          ~p"/incidents/new",
          ~p"/incidents/#{ctx.incident.id}",
          ~p"/teams/new",
          ~p"/teams/#{ctx.team.id}",
          ~p"/teams/#{ctx.team.id}/crew",
          ~p"/teams/#{ctx.team.id}/messages",
          ~p"/members/#{ctx.hans.id}/messages",
          ~p"/announcements",
          ~p"/stations/new",
          ~p"/stations/#{ctx.station.id}",
          ~p"/types/new",
          ~p"/settings"
        ] do
      view = ctx.conn |> open(path) |> check(path)
      assert has_element?(view, "[role=dialog][aria-modal=true][phx-hook=Dialog]"), path
    end
  end

  test "the question for the name is a dialog", ctx do
    view = build_conn() |> open(~p"/") |> check("name")
    assert has_element?(view, "#name-modal[role=dialog][phx-hook=Dialog]")
    # Escape cannot skip it, but closes it for somebody who has a name.
    refute has_element?(view, "#name-modal[phx-window-keydown]")

    view = open(ctx.conn, ~p"/")
    view |> element("#user-button") |> render_click()
    assert has_element?(view, "#name-modal[phx-window-keydown]")
  end

  test "errors are tied to their field", ctx do
    view = open(ctx.conn, ~p"/teams/new")
    view |> form("#team-form", %{"team" => %{"name" => ""}}) |> render_submit()

    check(view, "form with an error")
    assert has_element?(view, "#team_name[aria-invalid=true][aria-describedby=team_name-error]")
    assert has_element?(view, "#team_name-error")
    refute has_element?(view, "#team_callsign[aria-invalid]")
  end

  test "check-in and people", ctx do
    for path <- [~p"/presence/#{ctx.station.id}", ~p"/presence/#{ctx.station.id}/qr", ~p"/people"],
        do: ctx.conn |> open(path) |> check(path)

    view = open(ctx.conn, ~p"/people")
    view |> element("#edit-member-#{ctx.hans.id}") |> render_click()
    check(view, "edit a person")
    assert has_element?(view, "#member-modal[role=dialog][phx-hook=Dialog]")
  end

  test "the crew's phone, before and after the check-in", ctx do
    view = build_conn() |> open(~p"/join/#{ctx.station.join_token}") |> check("phone")
    view |> form("#join-search-form", %{"q" => "muster"}) |> render_change()
    check(view, "phone, names found")
    view |> element("#join-new-person") |> render_click()
    check(view, "phone, not in the list")

    view =
      build_conn()
      |> put_connect_params(%{"member_token" => approved_phone_token(ctx.hans)})
      |> open(~p"/join/#{ctx.station.join_token}")
      |> check("phone of a crew")

    # A new message is read out at once.
    assert has_element?(view, "[id^=unread-][role=alert]")
  end

  test "big screen, printout and report", ctx do
    ctx.conn |> open(~p"/screen") |> check("big screen")
    ctx.conn |> open(~p"/print") |> check("printout")
    ctx.conn |> get(~p"/export/report") |> html_response(200) |> assert_accessible("report")
  end

  test "what colours show is also there without them", ctx do
    view = open(ctx.conn, ~p"/")
    assert has_element?(view, "#filter-active[aria-pressed=true]")
    assert has_element?(view, "#tab-incidents[aria-current=true]")

    view |> element("#toggle-team-#{ctx.team.id}") |> render_click()
    assert has_element?(view, "#team-#{ctx.team.id}-status-alerted[aria-pressed=true]")

    # The current status can keep the focus, but does nothing.
    refute has_element?(view, "#team-#{ctx.team.id}-status-alerted[phx-click]")
    refute has_element?(view, "#team-#{ctx.team.id}-status-alerted[disabled]")

    view |> element("#toggle-compact") |> render_click()
    assert has_element?(view, "#toggle-incident-#{ctx.incident.id} .priority-mark", "!")

    view = open(ctx.conn, ~p"/teams/#{ctx.team.id}/crew")
    assert has_element?(view, "#crew-member-#{ctx.hans.id}[aria-pressed=true]")
    assert has_element?(view, "#crew-member-#{ctx.anna.id}[aria-pressed=false]")
  end

  test "selects that act at once open their list first", ctx do
    assert ctx.conn
           |> open(~p"/incidents/#{ctx.incident.id}")
           |> has_element?("#save-incident")

    {:ok, _} = Operations.create_team(%{"name" => "MZF"}, "t")

    assert ctx.conn
           |> open(~p"/")
           |> has_element?("#assign-select-#{ctx.incident.id}[data-instant]")

    assert ctx.conn
           |> open(~p"/presence/#{ctx.station.id}")
           |> has_element?("#place-select-#{ctx.hans.id}[data-instant]")
  end
end
