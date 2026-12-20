defmodule EmergencyResponseWeb.BoardLiveTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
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

  describe "older journal entries" do
    alias EmergencyResponse.Operations.Snapshot

    defp notes(range) do
      for n <- range do
        {:ok, entry} = Operations.add_note(%{"note" => "Meldung #{n}"}, "EL")
        entry
      end
    end

    # The whole journal, newest first; the setup's team has made its first entry.
    defp journal, do: Operations.list_journal(limit: 10_000)

    defp journal_ids(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#journal > li[id^=journal-]:not(#journal-empty)")
      |> LazyHTML.attribute("id")
    end

    defp dom_ids(entries), do: Enum.map(entries, &"journal-#{&1.id}")

    test "are not offered while the board shows the whole journal", %{conn: conn} do
      notes(1..3)
      {:ok, view, _html} = live(conn, ~p"/")

      assert journal_ids(view) == dom_ids(journal())
      refute has_element?(view, "#journal-older")
    end

    test "are loaded below page by page, until the first entry", %{conn: conn} do
      limit = Snapshot.journal_limit()
      notes(1..(2 * limit + 5))
      all = journal()
      {:ok, view, _html} = live(conn, ~p"/")

      assert journal_ids(view) == all |> Enum.take(limit) |> dom_ids()

      view |> element("#journal-older") |> render_click()
      assert journal_ids(view) == all |> Enum.take(2 * limit) |> dom_ids()
      assert has_element?(view, "#journal-older")

      view |> element("#journal-older") |> render_click()
      assert journal_ids(view) == dom_ids(all)
      refute has_element?(view, "#journal-older")
    end

    test "stay when new entries arrive, and go with a reset", %{conn: conn} do
      limit = Snapshot.journal_limit()
      notes(1..(limit + 2))
      old = journal()
      {:ok, view, _html} = live(conn, ~p"/")

      # Without older ones loaded, a new entry pushes the oldest out.
      [first_new] = notes(1..1)
      assert journal_ids(view) == [first_new | Enum.take(old, limit - 1)] |> dom_ids()
      assert has_element?(view, "#journal-older")

      view |> element("#journal-older") |> render_click()
      assert journal_ids(view) == dom_ids([first_new | old])
      refute has_element?(view, "#journal-older")

      [second_new] = notes(1..1)
      assert journal_ids(view) == dom_ids([second_new, first_new | old])
      refute has_element?(view, "#journal-older")

      {:ok, :reset} = Operations.reset_event("EL")
      ids = journal_ids(view)
      assert length(ids) < limit
      refute "journal-#{second_new.id}" in ids
      refute has_element?(view, "#journal-older")
    end

    test "of another day show their date", %{conn: conn} do
      [yesterday, today] = notes(1..2)

      EmergencyResponse.Repo.update_all(
        from(j in EmergencyResponse.Operations.JournalEntry, where: j.id == ^yesterday.id),
        set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -2, :day)]
      )

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#journal-#{yesterday.id} .journal-day")
      refute has_element?(view, "#journal-#{today.id} .journal-day")
    end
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
