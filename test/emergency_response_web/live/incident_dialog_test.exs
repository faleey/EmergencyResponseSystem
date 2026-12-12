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
    refute has_element?(view, "#conflicts")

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
    refute has_element?(view, "#conflicts")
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

  # After a lost connection the dialog opens with the current state, and the browser sends
  # the form as it was before, including the state it was based on.
  describe "after a lost connection" do
    defp base(view) do
      [value] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#incident-base")
        |> LazyHTML.attribute("value")

      value
    end

    setup ctx do
      {:ok, before, _html} = live(ctx.conn, ~p"/incidents/#{ctx.incident.id}")
      form = %{"title" => "Keller Schule", "description" => "nass", "contact" => ""}
      form = Map.merge(form, %{"base" => base(before), "team_ids" => [""]})
      GenServer.stop(before.pid)
      %{form: form}
    end

    defp reconnect(ctx, form) do
      {:ok, view, _html} = live(ctx.conn, ~p"/incidents/#{ctx.incident.id}")
      view |> element("#incident-form") |> render_change(%{"incident" => form})
      view
    end

    test "untouched fields and teams do not undo what others have changed", ctx do
      {:ok, _} = Operations.update_incident(ctx.incident, %{"contact" => "Meier"}, nil, "A")
      {:ok, _} = Operations.assign_team(ctx.team, ctx.incident.id, "A")

      view = reconnect(ctx, ctx.form)
      refute has_element?(view, "#conflicts")
      save(view)

      assert %{title: "Keller Schule", contact: "Meier", teams: [_], status: "assigned"} =
               Operations.get_incident!(ctx.incident.id)
    end

    test "teams assigned meanwhile stay even if nothing else has changed", ctx do
      {:ok, other} = Operations.create_incident(%{"title" => "Dach"}, [ctx.team.id], "A")
      {:ok, second} = Operations.create_team(%{"name" => "Gruppe 2"}, "A")
      {:ok, view, _html} = live(ctx.conn, ~p"/incidents/#{other.id}")
      form = %{"title" => "Dach", "base" => base(view), "team_ids" => ["", "#{ctx.team.id}"]}
      GenServer.stop(view.pid)
      {:ok, _} = Operations.assign_team(second, other.id, "A")

      view = reconnect(%{ctx | incident: other}, form)
      save(view)
      assert length(Operations.get_incident!(other.id).teams) == 2
    end

    test "the same field changed by both is shown", ctx do
      {:ok, _} = Operations.update_incident(ctx.incident, %{"title" => "Heizung"}, nil, "A")
      view = reconnect(ctx, ctx.form)
      assert has_element?(view, "#conflict-title", "Heizung")
    end

    test "saving with an outdated form asks first", ctx do
      {:ok, _} = Operations.update_incident(ctx.incident, %{"title" => "Heizung"}, nil, "A")
      {:ok, view, _html} = live(ctx.conn, ~p"/incidents/#{ctx.incident.id}")

      view |> element("#incident-form") |> render_submit(%{"incident" => ctx.form})
      assert has_element?(view, "#conflict-title", "Heizung")
      assert Operations.get_incident!(ctx.incident.id).title == "Heizung"

      save(view)
      assert Operations.get_incident!(ctx.incident.id).title == "Keller Schule"
    end

    test "an unusable base is ignored", ctx do
      for base <- ["", "x", "[]", ~s({"id":#{ctx.incident.id},"lat":"x"})] do
        view = reconnect(ctx, %{ctx.form | "base" => base})
        assert has_element?(view, ~s(#incident-form input[value="Keller Schule"]))
      end
    end
  end
end
