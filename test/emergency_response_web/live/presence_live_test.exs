defmodule EmergencyResponseWeb.PresenceLiveTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Operations, Personnel}

  setup %{conn: conn} do
    {:ok, north} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, team} = Operations.create_team(%{"name" => "1 TLF", "station_id" => north.id}, "t")
    {:ok, 1} = Personnel.import_members("Kpl Muster Hans", north.id, "t")
    [member] = Personnel.list_members()

    %{
      conn: init_test_session(conn, %{"locale" => "de"}),
      north: north,
      team: team,
      member: member
    }
  end

  test "/presence opens the first firehouse", %{conn: conn, north: north} do
    path = ~p"/presence/#{north.id}"
    assert {:error, {:live_redirect, %{to: ^path}}} = live(conn, ~p"/presence")
  end

  test "tapping a name checks in, then the person can be placed", %{
    conn: conn,
    north: north,
    team: team,
    member: m
  } do
    {:ok, view, _html} = live(conn, ~p"/presence/#{north.id}")

    view |> element("#check-in-#{m.id}") |> render_click()
    assert has_element?(view, "#present-#{m.id}")

    view
    |> form("#place-form-#{m.id}", %{"member_id" => m.id, "team_id" => team.id})
    |> render_change()

    assert Personnel.get_member(m.id).team_id == team.id
  end

  test "imports AdF from pasted text", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/people")

    view
    |> form("#import-form",
      import: %{text: "Gfr Beispiel Anna\nSdt Test Peter", home_station_id: ""}
    )
    |> render_submit()

    assert length(Personnel.list_members()) == 3
    assert render(view) =~ "Gfr Beispiel Anna"
  end

  test "the board shows teams grouped by firehouse", %{conn: conn, north: north, team: team} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#station-group-#{north.id} #team-#{team.id}")
  end

  test "a person somebody else has deleted can neither be saved nor deleted", ctx do
    for submit <- [
          &(&1 |> form("#member-form", member: %{name: "Anders"}) |> render_submit()),
          &(&1 |> element("#delete-member") |> render_click())
        ] do
      {:ok, 1} = Personnel.import_members("Sdt Test Peter", nil, "t")
      member = Enum.find(Personnel.list_members(), &(&1.name == "Test Peter"))

      {:ok, view, _html} = live(ctx.conn, ~p"/people")
      render_click(view, "edit_member", %{"id" => to_string(member.id)})
      {:ok, _} = Personnel.delete_member(member, "Andere")
      submit.(view)

      refute has_element?(view, "#member-modal")
      assert has_element?(view, "#flash-error")
    end
  end
end
