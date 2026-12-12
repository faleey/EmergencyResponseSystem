defmodule EmergencyResponseWeb.CrewLeaderTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Operations, Personnel}

  setup do
    {:ok, team} = Operations.create_team(%{"name" => "5 MZF"}, "t")
    {:ok, 2} = Personnel.import_members("Kpl Muster Hans\nGfr Beispiel Anna", nil, "t")
    [anna, hans] = Personnel.list_members()
    %{team: team, anna: anna, hans: hans}
  end

  test "the leader is chosen from the selected crew", %{conn: conn} = ctx do
    {:ok, view, _} = live(conn, ~p"/teams/#{ctx.team.id}/crew")
    refute has_element?(view, "#crew-leader")

    view |> element("#crew-member-#{ctx.hans.id}") |> render_click()
    assert has_element?(view, ~s(#crew-leader option[value="#{ctx.hans.id}"]))
    refute has_element?(view, ~s(#crew-leader option[value="#{ctx.anna.id}"]))

    view |> element("#crew-leader-form") |> render_change(%{"leader_id" => ctx.hans.id})
    view |> element("#save-crew") |> render_click()
    view |> element("#toggle-team-#{ctx.team.id}") |> render_click()
    assert has_element?(view, "#team-details-#{ctx.team.id}")

    assert has_element?(view, "#leader-#{ctx.team.id}", "Kpl Muster Hans")
    assert Personnel.get_member(ctx.hans.id).team.leader.id == ctx.hans.id
  end

  test "deselecting the leader clears the choice", %{conn: conn} = ctx do
    ids = [ctx.hans.id, ctx.anna.id]
    {:ok, _} = Personnel.set_crew(ctx.team, ids, "t", leader_id: ctx.hans.id)
    {:ok, view, _} = live(conn, ~p"/teams/#{ctx.team.id}/crew")
    assert has_element?(view, ~s(#crew-leader option[selected][value="#{ctx.hans.id}"]))

    view |> element("#crew-member-#{ctx.hans.id}") |> render_click()
    view |> element("#save-crew") |> render_click()
    view |> element("#toggle-team-#{ctx.team.id}") |> render_click()
    assert has_element?(view, "#team-details-#{ctx.team.id}")

    refute has_element?(view, "#leader-#{ctx.team.id}")
    assert Operations.get_team!(ctx.team.id).leader_id == nil
  end
end
