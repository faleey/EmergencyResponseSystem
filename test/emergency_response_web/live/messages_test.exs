defmodule EmergencyResponseWeb.MessagesTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Messaging, Operations, Personnel}

  setup do
    {:ok, station} = Operations.create_station(%{"name" => "Beispielwil"}, "t")
    {:ok, team} = Operations.create_team(%{"name" => "4 PTF", "station_id" => station.id}, "t")
    {:ok, 2} = Personnel.import_members("Kpl Muster Hans\nGfr Beispiel Anna", station.id, "t")
    [anna, hans] = Personnel.list_members()
    {:ok, hans} = Personnel.place_member(hans, team.id, "t")
    {:ok, anna} = Personnel.check_in(anna, station.id, "t")
    %{station: station, team: team, hans: hans, anna: anna}
  end

  defp phone(ctx, member) do
    conn = put_connect_params(ctx.conn, %{"member_token" => approved_phone_token(member)})
    {:ok, view, _} = live(conn, ~p"/join/#{ctx.station.join_token}")
    view
  end

  defp send_form(view, params),
    do: view |> element("form.message-form") |> render_submit(%{"message" => params})

  test "a unit's message reaches its crew only and can be confirmed", ctx do
    hans = phone(ctx, ctx.hans)
    anna = phone(ctx, ctx.anna)
    {:ok, board, _} = live(ctx.conn, ~p"/teams/#{ctx.team.id}/messages")
    send_form(board, %{"text" => "Bitte zurückkehren"})

    [message] = Operations.get_team!(ctx.team.id).messages
    assert has_element?(hans, "#unread-#{message.id}", "Bitte zurückkehren")
    assert_push_event(hans, "alert", %{priority: 1})
    refute has_element?(anna, "#unread-#{message.id}")
    assert has_element?(board, "#pending-message-#{message.id}")
    assert {:error, :not_found} = Messaging.confirm_message(ctx.anna, message.id)

    hans |> element("#confirm-#{message.id}") |> render_click()
    refute has_element?(hans, "#unread-#{message.id}")
    assert has_element?(hans, "#received-#{message.id}")
    refute has_element?(board, "#pending-message-#{message.id}")
    assert has_element?(board, "#thread-message-#{message.id}", "Kpl Muster Hans")

    events = Enum.map(Operations.all_journal(), & &1.event)
    assert "message_sent" in events and "message_confirmed" in events
  end

  test "a personal message is only seen by that person", ctx do
    hans = phone(ctx, ctx.hans)
    anna = phone(ctx, ctx.anna)
    {:ok, board, _} = live(ctx.conn, ~p"/announcements")
    board |> element("#message-member-#{ctx.anna.id}") |> render_click()
    assert_patch(board, ~p"/members/#{ctx.anna.id}/messages")
    send_form(board, %{"text" => "Bitte zum KP", "on_screen" => "true"})

    [%{id: id}] = Messaging.member_messages(ctx.anna.id)
    assert has_element?(anna, "#unread-#{id}", "Bitte zum KP")
    assert_push_event(anna, "alert", %{priority: 1})
    refute has_element?(hans, "#unread-#{id}")
    refute_push_event(hans, "alert", %{})
    assert {:error, :not_found} = Messaging.confirm_message(ctx.hans, id)
    assert Messaging.active_announcements() == []
    assert Messaging.unconfirmed_member_ids() == [ctx.anna.id]

    anna |> element("#confirm-#{id}") |> render_click()
    assert has_element?(anna, "#confirmed-#{id}")
    assert has_element?(board, "#thread-message-#{id}", "Gfr Beispiel Anna")
    assert Messaging.unconfirmed_member_ids() == []

    {:ok, _} = Personnel.check_out(ctx.anna, "t")
    assert has_element?(board, "#member-not-here")
    {:ok, board, _} = live(ctx.conn, ~p"/announcements")
    refute has_element?(board, "#message-member-#{ctx.anna.id}")
  end

  test "the check-in list links to a person's messages", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/presence/#{ctx.station.id}")

    assert has_element?(
             view,
             ~s(#message-#{ctx.anna.id}[href="/members/#{ctx.anna.id}/messages"])
           )
  end

  test "the thread contains the crew's feedback, which can be acknowledged there", ctx do
    {:ok, feedback} = Messaging.crew_feedback(ctx.hans, "message", "Strasse gesperrt")
    {:ok, board, _} = live(ctx.conn, ~p"/teams/#{ctx.team.id}/messages")
    assert has_element?(board, "#thread-feedback-#{feedback.id}", "Strasse gesperrt")
    board |> element("#thread-acknowledge-#{feedback.id}") |> render_click()
    refute has_element?(board, "#thread-acknowledge-#{feedback.id}")
  end

  test "an announcement reaches everybody, each confirms, until it is ended", ctx do
    hans = phone(ctx, ctx.hans)
    anna = phone(ctx, ctx.anna)
    {:ok, screen, _} = live(ctx.conn, ~p"/screen")
    {:ok, board, _} = live(ctx.conn, ~p"/announcements")

    send_form(board, %{"text" => "  "})
    assert Messaging.active_announcements() == []

    send_form(board, %{"text" => "Sammeln im Magazin", "on_screen" => "true"})
    [%{id: id}] = Messaging.active_announcements()
    assert has_element?(screen, "#screen-announcement-#{id}", "Sammeln im Magazin")

    hans |> element("#confirm-#{id}") |> render_click()
    hans |> render_click("confirm", %{"id" => "#{id}"})
    assert has_element?(hans, "#confirmed-#{id}")
    assert has_element?(anna, "#unread-#{id}")
    assert [%{receipts: [%{name: "Kpl Muster Hans"}]}] = Messaging.active_announcements()

    board |> element("#end-announcement-#{id}") |> render_click()
    refute has_element?(anna, "#unread-#{id}")
    refute has_element?(hans, "#confirmed-#{id}")
    refute has_element?(screen, "#screen-announcement-#{id}")
  end

  test "announcements stay off the big screen unless chosen", ctx do
    {:ok, _} = Messaging.send_message(nil, %{"text" => "Intern"}, "t")
    {:ok, screen, _} = live(ctx.conn, ~p"/screen")
    refute has_element?(screen, "#screen-announcements")
  end

  test "nothing is shown after checking out, and a reset clears messages", ctx do
    {:ok, message} = Messaging.send_message(nil, %{"text" => "Test"}, "t")
    {:ok, hans} = Personnel.check_out(ctx.hans, "t")
    refute has_element?(phone(ctx, hans), "#unread-#{message.id}")
    assert {:error, :not_found} = Messaging.confirm_message(hans, message.id)

    {:ok, :reset} = Operations.reset_event("t")
    assert Messaging.active_announcements() == []
  end
end
