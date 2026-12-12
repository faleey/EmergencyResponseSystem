defmodule EmergencyResponseWeb.TeamDialogTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Operations, Personnel}

  setup %{conn: conn} do
    {:ok, team} = Operations.create_team(%{"name" => "Gruppe 1"}, "test")
    {:ok, tree} = Operations.create_incident(%{"title" => "Baum"}, [], "EL")
    {:ok, cellar} = Operations.create_incident(%{"title" => "Keller"}, [], "EL")

    %{
      conn: init_test_session(conn, %{"locale" => "de"}),
      team: Operations.get_team!(team.id),
      tree: tree,
      cellar: cellar
    }
  end

  defp type(view, params), do: view |> form("#team-form", team: params) |> render_change()
  defp save(view), do: view |> form("#team-form") |> render_submit()

  defp member!(name) do
    {:ok, member} = Personnel.create_member(%{"name" => name}, "test")
    member
  end

  defp crew(team), do: Operations.get_team!(team.id).crew |> Enum.map(& &1.name) |> Enum.sort()

  test "what was not touched follows changes by others, own entries stay", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/teams/#{ctx.team.id}")
    type(view, %{note: "mit Pumpe"})

    {:ok, _} = Operations.update_team(ctx.team, %{"phone" => "117"}, %{}, "Andere")
    {:ok, _} = Operations.assign_team(Operations.get_team!(ctx.team.id), ctx.tree.id, "Andere")
    refute has_element?(view, "#conflicts")

    save(view)
    saved = Operations.get_team!(ctx.team.id)
    assert %{note: "mit Pumpe", phone: "117", status: "alerted"} = saved
    assert saved.incident_id == ctx.tree.id
  end

  test "sending the team to another incident than somebody else is shown first", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/teams/#{ctx.team.id}")
    type(view, %{incident_id: ctx.cellar.id})
    {:ok, _} = Operations.assign_team(ctx.team, ctx.tree.id, "Andere")

    assert has_element?(view, "#conflict-incident_id", "Baum")
    view |> element("#use-theirs-incident_id") |> render_click()
    refute has_element?(view, "#conflicts")

    save(view)
    assert Operations.get_team!(ctx.team.id).incident_id == ctx.tree.id
  end

  test "saving after the notice replaces the other entry", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/teams/#{ctx.team.id}")
    type(view, %{incident_id: ctx.cellar.id})
    {:ok, _} = Operations.assign_team(ctx.team, ctx.tree.id, "Andere")

    save(view)
    assert Operations.get_team!(ctx.team.id).incident_id == ctx.cellar.id
    assert Operations.get_incident!(ctx.tree.id).status == "open"
  end

  test "the context refuses to overwrite unseen changes", ctx do
    {:ok, _} = Operations.update_team(ctx.team, %{"phone" => "117"}, %{}, "A")

    assert {:error, {:conflict, %{phone: "117"}}} =
             Operations.update_team(ctx.team, %{"phone" => "118"}, %{}, "B")
  end

  test "two people filling the same crew do not remove each other's AdF", ctx do
    [anna, beat] = Enum.map(~w(Anna Beat), &member!/1)
    {:ok, view, _html} = live(ctx.conn, ~p"/teams/#{ctx.team.id}/crew")

    view |> element(~s([phx-click="toggle_crew"][phx-value-id="#{anna.id}"])) |> render_click()
    {:ok, _} = Personnel.place_member(beat, ctx.team.id, "Andere")
    view |> element(~s([phx-click="save_crew"])) |> render_click()

    assert crew(ctx.team) == ~w(Anna Beat)
  end

  test "after a lost connection an outdated form does not undo an assignment", ctx do
    {:ok, before, _html} = live(ctx.conn, ~p"/teams/#{ctx.team.id}")

    [base] =
      before
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#team-base")
      |> LazyHTML.attribute("value")

    GenServer.stop(before.pid)
    {:ok, _} = Operations.assign_team(ctx.team, ctx.tree.id, "Andere")

    form = %{"base" => base, "note" => "mit Pumpe", "status" => "available", "incident_id" => ""}
    {:ok, view, _html} = live(ctx.conn, ~p"/teams/#{ctx.team.id}")
    view |> element("#team-form") |> render_change(%{"team" => form})
    refute has_element?(view, "#conflicts")
    save(view)

    assert %{note: "mit Pumpe", status: "alerted", incident_id: id} =
             Operations.get_team!(ctx.team.id)

    assert id == ctx.tree.id
  end
end
