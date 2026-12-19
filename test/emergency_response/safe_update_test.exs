defmodule EmergencyResponse.SafeUpdateTest do
  @moduledoc "What protects the boards when a new version is started."
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog

  alias EmergencyResponse.{Alerts, Backup, Boards}
  alias Exqlite.Sqlite3

  @moduletag :tmp_dir

  defp database(dir, versions) do
    path = Path.join(dir, "board.db")
    {:ok, conn} = Sqlite3.open(path)
    :ok = Sqlite3.execute(conn, "CREATE TABLE schema_migrations (version INTEGER)")

    for version <- versions,
        do: :ok = Sqlite3.execute(conn, "INSERT INTO schema_migrations VALUES (#{version})")

    :ok = Sqlite3.close(conn)
    path
  end

  defp updates(dir), do: dir |> Path.join("update-*.db") |> Path.wildcard()

  describe "before the migrations of a new version" do
    test "the state is kept if one is to run", %{tmp_dir: tmp} do
      db = database(tmp, [1, 2])

      assert {:ok, path} = Backup.before_update(db, tmp, [1, 2, 3])
      assert updates(tmp) == [path]
    end

    test "nothing is written without new migrations or for a new database", %{tmp_dir: tmp} do
      db = database(tmp, [1, 2])
      assert Backup.before_update(db, tmp, [1, 2]) == :ok
      assert Backup.before_update(Path.join(tmp, "new.db"), tmp, [1, 2]) == :ok
      assert updates(tmp) == []
    end

    test "the update goes ahead, but the operator is told, if no copy can be written",
         %{tmp_dir: tmp} do
      db = database(tmp, [1])

      log =
        capture_log(fn ->
          assert {:error, _} = Backup.before_update(db, Path.join(tmp, "missing"), [1, 2])
          _ = :sys.get_state(Alerts)
        end)

      assert log =~ "no copy before the update"
      assert Map.has_key?(Alerts.active(), {:update, db})
      Alerts.resolved({:update, db})
    end

    test "a board without new migrations starts without a copy", %{tmp_dir: tmp} do
      Application.put_env(:emergency_response, :boards_dir, tmp)
      on_exit(fn -> Application.put_env(:emergency_response, :boards_dir, nil) end)
      start_supervised!(Boards)
      {:ok, board} = Boards.open("Feuerwehr Nord")

      stop_supervised!(Boards)
      start_supervised!(Boards)
      :ok = Boards.enter(board.code)
      on_exit(&Boards.leave/0)

      assert updates(Path.join(Boards.path(board.code), "backups")) == []
    end
  end

  describe "boards in use" do
    setup %{tmp_dir: tmp} do
      Application.put_env(:emergency_response, :boards_dir, tmp)
      on_exit(fn -> Application.put_env(:emergency_response, :boards_dir, nil) end)
      start_supervised!(Boards)

      {:ok, north} = Boards.open("Feuerwehr Nord")
      {:ok, south} = Boards.open("Feuerwehr Süd")

      two_days_ago = System.os_time(:second) - 2 * 86_400

      for file <- ["board.db", "board.db-wal"],
          path = Path.join(Boards.path(south.code), file),
          File.exists?(path),
          do: File.touch!(path, two_days_ago)

      %{north: north, south: south}
    end

    test "lists the boards changed lately", ctx do
      assert [{board, %DateTime{}}] = Boards.recent(24)
      assert board.code == ctx.north.code
      assert length(Boards.recent(72)) == 2

      output = capture_io(fn -> Boards.print_recent(24) end)
      assert output =~ ctx.north.code
      assert output =~ "Feuerwehr Nord"
      refute output =~ ctx.south.code

      assert capture_io(fn -> Boards.print_recent(1) end) =~ ctx.north.code
      assert capture_io(fn -> Boards.print_recent(-1) end) =~ "No board changed"
    end
  end
end
