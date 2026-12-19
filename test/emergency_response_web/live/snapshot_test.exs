defmodule EmergencyResponseWeb.SnapshotTest do
  @moduledoc """
  The board's pages show the state of the snapshot sent after each change, never an
  older one, and nothing is loaded for pages that are not open.
  """
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.Snapshot

  defp create_incident(title) do
    {:ok, incident} = Operations.create_incident(%{"title" => title}, [], "test")
    incident
  end

  test "the board, the screen and the printout follow a change", %{conn: conn} do
    {:ok, board, _} = live(conn, ~p"/")
    {:ok, screen, _} = live(conn, ~p"/screen")
    {:ok, print, _} = live(conn, ~p"/print")

    incident = create_incident("Keller")

    assert has_element?(board, "#incidents-#{incident.id}")
    assert render(screen) =~ "Keller"
    assert render(print) =~ "Keller"
  end

  test "a snapshot arriving late does not replace a newer one", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    old = Snapshot.load()
    incident = create_incident("Keller")
    assert has_element?(view, "#incidents-#{incident.id}")

    send(view.pid, {Snapshot, old})
    assert has_element?(view, "#incidents-#{incident.id}")
  end

  test "the filter is applied to the snapshot", %{conn: conn} do
    open = create_incident("Offen")
    done = create_incident("Erledigt")
    {:ok, _} = Operations.set_incident_status(done, "done", "test")

    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#incidents-#{open.id}")
    refute has_element?(view, "#incidents-#{done.id}")

    render_click(view, "filter", %{"filter" => "done"})
    refute has_element?(view, "#incidents-#{open.id}")
    assert has_element?(view, "#incidents-#{done.id}")
  end

  test "without open pages a change loads nothing for them" do
    queries = :counters.new(1, [])
    handler = "snapshot-test-#{System.unique_integer()}"

    :telemetry.attach(
      handler,
      [:emergency_response, :repo, :query],
      fn _, _, _, _ -> :counters.add(queries, 1, 1) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    Snapshot.publish()
    assert :counters.get(queries, 1) == 0

    :ok = Snapshot.subscribe()
    Snapshot.publish()
    assert :counters.get(queries, 1) > 0
    assert_received {Snapshot, %{incidents: []}}
  end
end
