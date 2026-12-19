defmodule EmergencyResponse.ConcurrencyTest do
  @moduledoc """
  Several devices at the same moment. The other tests share a single connection, where
  this cannot go wrong, so these use a board with a database file and a pool of its own.
  """
  use ExUnit.Case, async: false

  alias EmergencyResponse.{Boards, Operations, Personnel}
  alias EmergencyResponse.Operations.Snapshot

  @moduletag :tmp_dir
  @at_once 5

  setup %{tmp_dir: dir} do
    before = Application.get_env(:emergency_response, :boards_dir)
    Application.put_env(:emergency_response, :boards_dir, dir)
    on_exit(fn -> Application.put_env(:emergency_response, :boards_dir, before) end)

    start_supervised!(Boards)
    {:ok, board} = Boards.open("Feuerwehr Test")
    :ok = Boards.enter(board.code)
    on_exit(&Boards.leave/0)

    {:ok, station} = Operations.create_station(%{"name" => "Magazin", "short" => "M"}, "test")
    %{board: board, station: station}
  end

  defp at_once(items, fun) do
    items
    |> Task.async_stream(Boards.bind(fun), max_concurrency: @at_once, timeout: :infinity)
    |> Enum.map(fn {:ok, result} -> result end)
  end

  test "incidents reported at the same time all get a number of their own" do
    results =
      at_once(1..40, &Operations.create_incident(%{"title" => "Keller #{&1}"}, [], "EL"))

    numbers = for {:ok, incident} <- results, do: incident.number
    assert Enum.sort(numbers) == Enum.to_list(1..40)
  end

  test "everybody checking in at the same time is present", %{station: station} do
    members =
      for n <- 1..40 do
        {:ok, member} = Personnel.create_member(%{"name" => "Muster #{n}"}, "test")
        member
      end

    {tablet, phones} = Enum.split(members, 20)
    results = at_once(tablet, &Personnel.check_in(&1, station.id, "Tablet"))
    assert Enum.all?(results, &match?({:ok, _}, &1))
    results = at_once(phones, &Personnel.register_phone(&1, station))
    assert Enum.all?(results, &match?({:ok, _}, &1))

    assert Operations.stats().present == 40
  end

  test "teams assigned at the same time all arrive" do
    teams =
      for n <- 1..20 do
        {:ok, team} = Operations.create_team(%{"name" => "Gruppe #{n}"}, "test")
        team
      end

    {:ok, incident} = Operations.create_incident(%{"title" => "Damm"}, [], "EL")
    results = at_once(teams, &Operations.assign_team(&1, incident.id, "EL"))

    assert Enum.all?(results, &match?({:ok, _}, &1))
    assert length(Operations.get_incident!(incident.id).teams) == 20
  end

  test "the newest snapshot has every change made at the same time" do
    :ok = Snapshot.subscribe()
    at_once(1..40, &Operations.create_incident(%{"title" => "Keller #{&1}"}, [], "EL"))

    snapshots = received_snapshots()
    newest = Enum.max_by(snapshots, & &1.version)

    assert length(newest.incidents) == 40
    # Changes made while a snapshot was loading are sent with the next one.
    assert length(snapshots) <= 40
  end

  defp received_snapshots do
    receive do
      {Snapshot, snapshot} -> [snapshot | received_snapshots()]
    after
      0 -> []
    end
  end
end
