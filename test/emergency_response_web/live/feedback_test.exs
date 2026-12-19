defmodule EmergencyResponseWeb.FeedbackTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Messaging, Operations, Personnel}

  setup %{conn: conn} do
    {:ok, north} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, team} = Operations.create_team(%{"name" => "5 MZF", "station_id" => north.id}, "t")

    {:ok, incident} =
      Operations.create_incident(%{"type" => "recon", "address" => "Dorfweg"}, [team.id], "t")

    {:ok, 1} = Personnel.import_members("Kpl Muster Hans", north.id, "t")
    [member] = Personnel.list_members()
    {:ok, member} = Personnel.place_member(member, team.id, "t")
    conn = init_test_session(conn, %{"locale" => "de"})

    %{conn: conn, north: north, team: team, incident: incident, member: member}
  end

  defp phone(ctx) do
    conn = put_connect_params(ctx.conn, %{"member_token" => approved_phone_token(ctx.member)})
    {:ok, view, _} = live(conn, ~p"/join/#{ctx.north.join_token}")
    view
  end

  defp send_feedback(view, kind, note) do
    view |> element("#join-feedback form") |> render_submit(%{"kind" => kind, "note" => note})
  end

  test "status buttons update team and incident", ctx do
    ctx |> phone() |> element("#feedback-on_site") |> render_click()
    assert Operations.get_team!(ctx.team.id).status == "on_site"
    assert Operations.get_incident!(ctx.incident.id).status == "in_progress"
  end

  test "support request stays on the board until seen, and the crew sees that", ctx do
    {:ok, board, _} = live(ctx.conn, ~p"/")
    view = phone(ctx)
    send_feedback(view, "support", "zweite Pumpe")

    [feedback] = Operations.get_team!(ctx.team.id).feedbacks
    assert has_element?(board, "#feedback-#{feedback.id}", "zweite Pumpe")
    assert has_element?(board, "#flash-error", "zweite Pumpe")
    assert_push_event(board, "alert", %{priority: 1})
    assert has_element?(view, "#sent-#{feedback.id}", "gesendet")

    board |> element("#acknowledge-#{feedback.id}") |> render_click()
    refute has_element?(board, "#feedback-#{feedback.id}")
    assert has_element?(view, "#sent-#{feedback.id}", "gesehen")

    entries = Operations.list_journal(incident_id: ctx.incident.id)
    assert Enum.any?(entries, &(&1.event == "team_feedback"))
  end

  test "finished by the only unit closes the incident and releases the unit", ctx do
    {:ok, board, _} = live(ctx.conn, ~p"/")
    view = phone(ctx)
    assert has_element?(view, "#feedback-finished[data-confirm]")
    send_feedback(view, "finished", "")

    incident = Operations.get_incident!(ctx.incident.id)
    assert incident.status == "done"
    assert incident.closed_at

    team = Operations.get_team!(ctx.team.id)
    assert {team.status, team.incident_id} == {"available", nil}
    assert [%{kind: "finished", id: id}] = team.feedbacks
    assert has_element?(board, "#feedback-#{id}")
    refute has_element?(view, "#job-navigation")
  end

  test "finished only informs the command post if the settings say so", ctx do
    {:ok, board, _} = live(ctx.conn, ~p"/settings")

    board
    |> form("#settings-form", settings: %{crew_closes_incidents: false})
    |> render_submit()

    ctx |> phone() |> send_feedback("finished", "")

    assert Operations.get_incident!(ctx.incident.id).status == "assigned"
    team = Operations.get_team!(ctx.team.id)
    assert team.incident_id == ctx.incident.id
    assert [%{kind: "finished"}] = team.feedbacks
  end

  test "finished keeps the incident open while another unit is assigned", ctx do
    {:ok, other} = Operations.create_team(%{"name" => "2 MPF"}, "t")
    {:ok, other} = Operations.assign_team(other, ctx.incident.id, "t")
    {:ok, _} = Operations.set_team_status(other, "on_site", "t")

    ctx |> phone() |> send_feedback("finished", "")

    assert Operations.get_incident!(ctx.incident.id).status == "in_progress"
    assert Operations.get_team!(ctx.team.id).status == "available"
    assert Operations.get_team!(other.id).incident_id == ctx.incident.id
  end

  test "a message needs a text and unknown kinds are ignored", ctx do
    view = phone(ctx)
    send_feedback(view, "message", "  ")
    send_feedback(view, "unavailable", "x")
    team = Operations.get_team!(ctx.team.id)
    assert {team.feedbacks, team.status} == {[], "alerted"}
  end

  test "nothing is sent for somebody who was just taken off the crew", ctx do
    {:ok, _} = Personnel.place_member(ctx.member, nil, "t")
    assert {:error, :no_team} = Messaging.crew_feedback(ctx.member, "support")
  end

  test "a report about the job before does not touch the team's new job", ctx do
    view = phone(ctx)

    assert has_element?(
             view,
             ~s(#join-feedback input[name="incident"][value="#{ctx.incident.id}"])
           )

    {:ok, next} = Operations.create_incident(%{"title" => "Keller"}, [], "t")
    {:ok, _} = Operations.assign_team(Operations.get_team!(ctx.team.id), next.id, "t")

    # Tapped while the phone still showed the first job.
    old = to_string(ctx.incident.id)

    for kind <- ~w(finished support on_site) do
      render_hook(view, "feedback", %{"kind" => kind, "incident" => old})
      assert has_element?(view, "#flash-error")
    end

    # A page without the incident is refused as well.
    render_hook(view, "feedback", %{"kind" => "finished"})

    team = Operations.get_team!(ctx.team.id)
    assert {team.incident_id, team.status, team.feedbacks} == {next.id, "alerted", []}
    assert Operations.get_incident!(next.id).status == "assigned"

    # A message is delivered whatever the job, and the page has moved on to the new one.
    render_hook(view, "feedback", %{"kind" => "message", "note" => "x", "incident" => old})
    assert [%{kind: "message"}] = Operations.get_team!(ctx.team.id).feedbacks

    send_feedback(view, "finished", "")
    assert Operations.get_incident!(next.id).status == "done"
  end

  test "the notice for a lost connection is ready on the page", ctx do
    assert has_element?(phone(ctx), "#join-offline")
  end

  test "the phone shows the assigned incident on a map once it has a position", ctx do
    view = phone(ctx)
    refute has_element?(view, ~s([phx-hook="JobMap"]))
    assert has_element?(view, ~s(#job-navigation[href$="destination=Dorfweg"]))

    {:ok, _} =
      Operations.update_incident(ctx.incident, %{"lat" => 46.95, "lon" => 7.45}, nil, "t")

    assert has_element?(
             view,
             ~s([phx-hook="JobMap"][data-lat="46.95"][data-lon="7.45"][data-icon])
           )

    assert has_element?(view, ~s(#job-navigation[href$="destination=46.95,7.45"]))
  end

  test "recon can be chosen as incident type", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/incidents/new")
    assert has_element?(view, ~s(#incident-form option[value="recon"]), "Erkundung")
  end

  test "reset clears feedback", ctx do
    {:ok, _} = Messaging.crew_feedback(ctx.member, "message", "x")
    {:ok, :reset} = Operations.reset_event("t")
    assert Messaging.recent_feedback(ctx.team.id) == []
  end
end
