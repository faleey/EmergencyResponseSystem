defmodule EmergencyResponse.BackupTest do
  # Uses a database file of its own, as the test database is inside a transaction.
  use ExUnit.Case, async: true

  alias EmergencyResponse.Backup
  alias Exqlite.Sqlite3

  @moduletag :tmp_dir

  # A name with a quote, which has to be escaped in the SQL statement.
  setup %{tmp_dir: tmp} do
    dir = Path.join(tmp, "l'usb")
    File.mkdir_p!(dir)
    %{dir: dir, db: Path.join(tmp, "live.db")}
  end

  defp notes(path) do
    {:ok, conn} = Sqlite3.open(path, mode: :readonly)
    {:ok, statement} = Sqlite3.prepare(conn, "SELECT note FROM journal")
    {:ok, rows} = Sqlite3.fetch_all(conn, statement)
    :ok = Sqlite3.release(conn, statement)
    :ok = Sqlite3.close(conn)
    List.flatten(rows)
  end

  test "includes changes that are only in the WAL file of the running board", ctx do
    {:ok, live} = Sqlite3.open(ctx.db)
    :ok = Sqlite3.execute(live, "PRAGMA journal_mode = WAL")
    :ok = Sqlite3.execute(live, "CREATE TABLE journal (note TEXT)")
    :ok = Sqlite3.execute(live, "INSERT INTO journal VALUES ('Keller')")
    assert File.stat!(ctx.db <> "-wal").size > 0

    assert {:ok, path} = Backup.write(ctx.db, ctx.dir, "backup")
    assert notes(path) == ["Keller"]
    assert File.ls!(ctx.dir) == [Path.basename(path)]
    :ok = Sqlite3.close(live)
  end

  test "reports a missing folder instead of creating it", ctx do
    missing = Path.join(ctx.dir, "unplugged")
    assert {:error, reason} = Backup.write(ctx.db, missing, "backup")
    assert is_binary(reason)
    refute File.exists?(missing)
  end

  test "a missing database is an error, not an empty backup", ctx do
    assert {:error, _} = Backup.write(ctx.db, ctx.dir, "backup")
    assert File.ls!(ctx.dir) == []
  end

  test "keeps the newest backups and every archive", ctx do
    for name <- ~w(backup-1.db backup-2.db backup-3.db backup-4.db.partial archive-0.db),
        do: File.write!(Path.join(ctx.dir, name), "")

    Backup.prune(ctx.dir, 2)
    assert ctx.dir |> File.ls!() |> Enum.sort() == ~w(archive-0.db backup-2.db backup-3.db)
  end
end
