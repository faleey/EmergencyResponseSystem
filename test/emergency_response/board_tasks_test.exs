defmodule EmergencyResponse.BoardTasksTest do
  @moduledoc """
  Work started in another process stays on the board of the process that started it,
  with several boards and with a single one.
  """
  use ExUnit.Case, async: false

  alias EmergencyResponse.{Boards, Operations}

  defp titles, do: Enum.map(Operations.list_incidents(), & &1.title)

  defp add_incident(title) do
    {:ok, _} = Operations.create_incident(%{"title" => title}, [], "test")
    :ok
  end

  describe "with several boards" do
    @describetag :tmp_dir

    setup %{tmp_dir: dir} do
      before = Application.get_env(:emergency_response, :boards_dir)
      Application.put_env(:emergency_response, :boards_dir, dir)
      on_exit(fn -> Application.put_env(:emergency_response, :boards_dir, before) end)

      start_supervised!(Boards)
      on_exit(&Boards.leave/0)

      {:ok, north} = Boards.open("Feuerwehr Nord")
      {:ok, south} = Boards.open("Feuerwehr Süd")
      :ok = Boards.enter(south.code)
      :ok = add_incident("Keller Süd")
      :ok = Boards.enter(north.code)
      :ok = add_incident("Keller Nord")

      %{north: north, south: south}
    end

    test "async/1 works on the caller's board", %{north: north} do
      task = Boards.async(fn -> {Boards.current(), titles()} end)
      assert Task.await(task) == {north.code, ["Keller Nord"]}
    end

    test "start_task/1 works on the caller's board" do
      parent = self()
      {:ok, _pid} = Boards.start_task(fn -> send(parent, {:titles, titles()}) end)
      assert_receive {:titles, ["Keller Nord"]}
    end

    test "bind/1 works on the caller's board in every process" do
      results =
        1..3
        |> Task.async_stream(Boards.bind(fn n -> {n, titles()} end))
        |> Enum.map(fn {:ok, result} -> result end)

      assert results == [{1, ["Keller Nord"]}, {2, ["Keller Nord"]}, {3, ["Keller Nord"]}]
    end

    test "the board is the one at the time of binding", %{south: south} do
      fun = Boards.bind(&titles/0)
      :ok = Boards.enter(south.code)

      assert fun |> Task.async() |> Task.await() == ["Keller Nord"]
    end

    test "a plain Task has no board" do
      assert Task.await(Task.async(&Boards.current/0)) == nil
    end
  end

  describe "with a single board" do
    setup tags do
      EmergencyResponse.DataCase.setup_sandbox(tags)
      add_incident("Keller")
    end

    test "async/1 and bind/1 use the default database" do
      assert Boards.async(&titles/0) |> Task.await() == ["Keller"]
      assert Boards.bind(&titles/0) |> Task.async() |> Task.await() == ["Keller"]
      assert Boards.async(&Boards.current/0) |> Task.await() == nil
    end
  end
end
