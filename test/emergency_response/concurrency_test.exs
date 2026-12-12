defmodule EmergencyResponse.ConcurrencyTest do
  @moduledoc """
  Several devices at the same moment. The other tests share a single connection, where
  this cannot go wrong, so these use a board with a database file and a pool of its own.
  """
  use ExUnit.Case, async: false

  alias EmergencyResponse.{Boards, Operations, Personnel}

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

  defp at_once(board, items, fun) do
    items
    |> Task.async_stream(
      fn item ->
        :ok = Boards.enter(board.code)
        fun.(item)
      end,
      max_concurrency: @at_once,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, result} -> result end)
  end

  test "incidents reported at the same time all get a number of their own", %{board: board} do
    results =
      at_once(board, 1..40, &Operations.create_incident(%{"title" => "Keller #{&1}"}, [], "EL"))

    numbers = for {:ok, incident} <- results, do: incident.number
    assert Enum.sort(numbers) == Enum.to_list(1..40)
  end

  test "everybody checking in at the same time is present", %{board: board, station: station} do
    members =
      for n <- 1..40 do
        {:ok, member} = Personnel.create_member(%{"name" => "Muster #{n}"}, "test")
        member
      end

    {tablet, phones} = Enum.split(members, 20)
    results = at_once(board, tablet, &Personnel.check_in(&1, station.id, "Tablet"))
    assert Enum.all?(results, &match?({:ok, _}, &1))
    results = at_once(board, phones, &Personnel.register_phone(&1, station))
    assert Enum.all?(results, &match?({:ok, _}, &1))

    assert Operations.stats().present == 40
  end

  test "teams assigned at the same time all arrive", %{board: board} do
    teams =
      for n <- 1..20 do
        {:ok, team} = Operations.create_team(%{"name" => "Gruppe #{n}"}, "test")
        team
      end

    {:ok, incident} = Operations.create_incident(%{"title" => "Damm"}, [], "EL")
    results = at_once(board, teams, &Operations.assign_team(&1, incident.id, "EL"))

    assert Enum.all?(results, &match?({:ok, _}, &1))
    assert length(Operations.get_incident!(incident.id).teams) == 20
  end
end
