defmodule EmergencyResponseWeb.IncidentDialogTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations

  setup %{conn: conn} do
    {:ok, team} = Operations.create_team(%{"name" => "Gruppe 1"}, "test")

    {:ok, incident} =
      Operations.create_incident(%{"title" => "Keller", "description" => "nass"}, [], "EL")

    %{conn: init_test_session(conn, %{"locale" => "de"}), team: team, incident: incident}
  end

  defp type(view, params),
    do: view |> form("#incident-form", incident: params) |> render_change()

  defp save(view), do: view |> form("#incident-form") |> render_submit()

  test "a new incident starts with the essentials, the rest unfolds", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/incidents/new")
    assert has_element?(view, "#incident-more.hidden")

    view |> element("#toggle-more") |> render_click()
    refute has_element?(view, "#incident-more.hidden")
  end

  test "an existing incident shows everything", %{conn: conn, incident: incident} do
    {:ok, view, _html} = live(conn, ~p"/incidents/#{incident.id}")
    refute has_element?(view, "#incident-more.hidden")
  end

  test "what was not touched follows changes by others, own entries stay", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/incidents/#{ctx.incident.id}")
    type(view, %{title: "Keller Schule"})

    {:ok, _} = Operations.update_incident(ctx.incident, %{"contact" => "Meier"}, nil, "Andere")
    {:ok, _} = Operations.assign_team(ctx.team, ctx.incident.id, "Andere")

    assert has_element?(view, ~s(#incident-form input[name="incident[contact]"][value="Meier"]))
    assert has_element?(view, ~s(#incident-form input[value="Keller Schule"]))
    assert has_element?(view, ~s(#incident-form input[value="#{ctx.team.id}"][checked]))
    refute has_element?(view, "#incident-conflicts")

    save(view)
    saved = Operations.get_incident!(ctx.incident.id)
    assert %{title: "Keller Schule", contact: "Meier", teams: [_]} = saved
  end

  test "the same field changed twice is shown, saving then replaces it", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/incidents/#{ctx.incident.id}")
    type(view, %{description: "Öltank"})
    {:ok, _} = Operations.update_incident(ctx.incident, %{"description" => "Gas"}, nil, "Andere")

    assert has_element?(view, "#conflict-description", "Gas")
    save(view)
    assert Operations.get_incident!(ctx.incident.id).description == "Öltank"
  end

  test "the other entry can be kept", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/incidents/#{ctx.incident.id}")
    type(view, %{description: "Öltank"})
    {:ok, _} = Operations.update_incident(ctx.incident, %{"description" => "Gas"}, nil, "Andere")

    view |> element("#use-theirs-description") |> render_click()
    refute has_element?(view, "#incident-conflicts")
    save(view)
    assert Operations.get_incident!(ctx.incident.id).description == "Gas"
  end

  test "the compact list opens one incident at a time", %{conn: conn, incident: incident} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#assign-form-#{incident.id}")

    view |> element("#toggle-compact") |> render_click()
    assert_push_event(view, "store-compact", %{compact: true})
    refute has_element?(view, "#assign-form-#{incident.id}")

    view |> element("#toggle-incident-#{incident.id}") |> render_click()
    assert has_element?(view, "#assign-form-#{incident.id}")
    view |> element("#toggle-incident-#{incident.id}") |> render_click()
    refute has_element?(view, "#assign-form-#{incident.id}")
  end
end
