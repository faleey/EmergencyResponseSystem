defmodule EmergencyResponseWeb.PhoneApprovalTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Messaging, Operations, Personnel}

  setup %{conn: conn} do
    {:ok, station} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, team} = Operations.create_team(%{"name" => "1 TLF", "station_id" => station.id}, "t")
    {:ok, incident} = Operations.create_incident(%{"title" => "Keller"}, [team.id], "t")
    {:ok, 1} = Personnel.import_members("Kpl Muster Hans", station.id, "t")
    [hans] = Personnel.list_members()
    conn = init_test_session(conn, %{"locale" => "de"})
    %{conn: conn, station: station, team: team, incident: incident, hans: hans}
  end

  # Scans the QR code with a new phone and chooses Hans.
  defp choose_hans(ctx) do
    {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.station.join_token}")
    view |> form("#join-search-form", %{"q" => "muster"}) |> render_change()
    view |> element("#join-member-#{ctx.hans.id}") |> render_click()
    {view, List.last(Personnel.list_phones())}
  end

  defp present?(ctx), do: Personnel.get_member(ctx.hans.id).present_station_id != nil

  test "an unapproved phone checks in and sees its job, but cannot act", ctx do
    {view, phone} = choose_hans(ctx)
    {:ok, _} = Personnel.place_member(Personnel.get_member(ctx.hans.id), ctx.team.id, "t")
    {:ok, message} = Messaging.send_message(nil, %{"text" => "Sammeln"}, "t")

    assert present?(ctx)
    assert has_element?(view, "#join-code", phone.code)
    assert has_element?(view, "#join-crew", "1 TLF")
    assert has_element?(view, "#unread-#{message.id}")
    refute has_element?(view, "#confirm-#{message.id}")
    refute has_element?(view, "#join-feedback")
    refute has_element?(view, "#join-check-out")

    # Not just hidden: forged events are refused as well.
    render_click(view, "feedback", %{"kind" => "finished"})
    render_click(view, "feedback", %{"kind" => "on_site"})
    render_click(view, "confirm", %{"id" => "#{message.id}"})
    render_click(view, "check_out", %{})

    assert Operations.get_incident!(ctx.incident.id).status == "assigned"
    assert %{status: "alerted", feedbacks: []} = Operations.get_team!(ctx.team.id)
    assert [%{receipts: []}] = Messaging.active_announcements()
    assert present?(ctx)
  end

  test "approving on the check-in page unlocks the phone live", ctx do
    {:ok, board, _} = live(ctx.conn, ~p"/")
    refute has_element?(board, "#pending-phones-link")
    {view, phone} = choose_hans(ctx)
    {:ok, _} = Personnel.place_member(Personnel.get_member(ctx.hans.id), ctx.team.id, "t")
    assert has_element?(board, "#pending-phones-link")

    {:ok, tablet, _} = live(ctx.conn, ~p"/presence/#{ctx.station.id}")
    assert has_element?(tablet, "#phone-#{phone.id}", phone.code)
    tablet |> element("#approve-phone-#{phone.id}") |> render_click()

    refute has_element?(tablet, "#pending-phones")
    refute has_element?(board, "#pending-phones-link")
    refute has_element?(view, "#join-pending")
    view |> element("#feedback-on_site") |> render_click()
    assert Operations.get_team!(ctx.team.id).status == "on_site"
  end

  test "a name with a connected phone cannot be taken over without approval", ctx do
    {first, phone} = choose_hans(ctx)
    {:ok, _} = Personnel.approve_phone(phone.id, "EL")
    {:ok, _} = Personnel.check_out(Personnel.get_member(ctx.hans.id), "t")

    {second, other} = choose_hans(ctx)
    {:ok, message} = Messaging.send_message(ctx.hans, %{"text" => "Privat"}, "t")
    assert has_element?(second, "#join-taken", other.code)
    refute has_element?(second, "#unread-#{message.id}")
    render_click(second, "check_in", %{})
    refute present?(ctx)

    # The new phone replaces the old one.
    {:ok, _} = Personnel.approve_phone(other.id, "EL")
    refute has_element?(second, "#join-taken")
    second |> element("#join-check-in") |> render_click()
    assert present?(ctx)
    assert has_element?(first, "#join-search-form")
    assert [%{id: id}] = Personnel.list_phones()
    assert id == other.id
  end

  test "a phone that is turned down returns to the name search", ctx do
    {view, phone} = choose_hans(ctx)
    {:ok, tablet, _} = live(ctx.conn, ~p"/presence/#{ctx.station.id}")
    tablet |> element("#reject-phone-#{phone.id}") |> render_click()
    assert has_element?(view, "#join-search-form")
    assert has_element?(view, "#flash-error")
  end

  test "a lost phone is disconnected in the personnel list", ctx do
    {view, phone} = choose_hans(ctx)
    {:ok, _} = Personnel.approve_phone(phone.id, "EL")
    {:ok, people, _} = live(ctx.conn, ~p"/people")
    people |> element("#edit-member-#{ctx.hans.id}") |> render_click()
    people |> element("#disconnect-phone") |> render_click()

    refute has_element?(people, "#disconnect-phone")
    assert has_element?(view, "#join-search-form")

    # Its token is worthless from now on.
    token = EmergencyResponseWeb.JoinLive.sign(phone)
    conn = put_connect_params(ctx.conn, %{"member_token" => token})
    {:ok, view, _} = live(conn, ~p"/join/#{ctx.station.join_token}")
    assert has_element?(view, "#join-search-form")
  end

  test "\"not me\" disconnects the phone without an error", ctx do
    {view, _} = choose_hans(ctx)
    view |> element("#join-forget") |> render_click()
    assert has_element?(view, "#join-search-form")
    refute has_element?(view, "#flash-error")
    assert Personnel.list_phones() == []
  end

  test "approvals survive a reset, waiting phones do not", ctx do
    {_, phone} = choose_hans(ctx)
    {:ok, _} = Personnel.approve_phone(phone.id, "EL")
    choose_hans(ctx)
    {:ok, :reset} = Operations.reset_event("t")
    assert [%{id: id}] = Personnel.list_phones()
    assert id == phone.id
  end
end
