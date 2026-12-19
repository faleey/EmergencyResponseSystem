defmodule EmergencyResponse.RetentionTest do
  @moduledoc """
  How long archives are kept (`archive_keep_days`), here and in object storage
  (`EmergencyResponse.FakeS3`), and deleting a board with all its copies.
  """
  use ExUnit.Case, async: false

  alias EmergencyResponse.{Backup, Boards, FakeS3, Offsite}

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp} do
    put_env(Offsite,
      endpoint: "https://storage.example.ch",
      bucket: "bucket",
      prefix: "einsatzlage",
      access_key_id: "id",
      secret_access_key: "secret",
      passphrase: "a long passphrase for the test",
      keep_days: 30
    )

    store = start_supervised!(FakeS3)
    Req.Test.stub(Offsite, &FakeS3.call(&1, store))

    put_env(:boards_dir, Path.join(tmp, "boards"))
    start_supervised!(Boards)
    on_exit(&Boards.leave/0)

    {:ok, north} = Boards.open("Feuerwehr Nord")
    {:ok, south} = Boards.open("Feuerwehr Süd")
    %{store: store, north: north, south: south}
  end

  defp put_env(key, value) do
    before = Application.get_env(:emergency_response, key)
    value = if is_list(before) and is_list(value), do: Keyword.merge(before, value), else: value
    Application.put_env(:emergency_response, key, value)
    on_exit(fn -> Application.put_env(:emergency_response, key, before) end)
  end

  defp days_ago(days),
    do: NaiveDateTime.local_now() |> NaiveDateTime.to_date() |> Date.add(-days)

  defp name(prefix, date),
    do: "#{prefix}-#{Calendar.strftime(date, "%Y%m%d")}-120000-000000.db"

  defp backups(board), do: board.code |> Boards.path() |> Path.join("backups")

  defp files(dir), do: dir |> File.ls!() |> Enum.sort()

  describe "archives" do
    test "the day is read from the name" do
      assert Backup.file_date("archive-20261219-163000-123456.db") == ~D[2026-12-19]
      assert Backup.file_date("update-20250101-000000-000000.db") == ~D[2025-01-01]
      assert Backup.file_date("archive-20261399-000000-000000.db") == nil
      assert Backup.file_date("board.db") == nil
    end

    test "older than the days to keep are deleted, here and away", ctx do
      put_env(Backup, archive_keep_days: 365)
      dir = backups(ctx.north)
      old = days_ago(400)
      recent = days_ago(10)

      for prefix <- ["archive", "update", "backup"],
          date <- [old, recent],
          do: File.write!(Path.join(dir, name(prefix, date)), "x")

      for date <- [old, recent] do
        FakeS3.put_object(
          ctx.store,
          "einsatzlage/#{ctx.north.code}/archives/#{name("archive", date)}.enc",
          "x"
        )
      end

      FakeS3.put_object(
        ctx.store,
        "einsatzlage/#{ctx.south.code}/archives/#{name("archive", old)}.enc",
        "x"
      )

      :ok = Boards.enter(ctx.north.code)
      pid = start_supervised!({Backup, board: ctx.north.code})
      Req.Test.allow(Offsite, self(), pid)
      send(pid, :backup)
      _ = :sys.get_state(pid)

      kept = files(dir)
      assert name("archive", recent) in kept
      assert name("update", recent) in kept
      refute name("archive", old) in kept
      refute name("update", old) in kept
      # Scheduled backups have their own rule.
      assert name("backup", old) in kept

      keys = ctx.store |> FakeS3.objects() |> Map.keys()
      assert "einsatzlage/#{ctx.north.code}/archives/#{name("archive", recent)}.enc" in keys
      refute "einsatzlage/#{ctx.north.code}/archives/#{name("archive", old)}.enc" in keys
      # Another board's are its own business.
      assert "einsatzlage/#{ctx.south.code}/archives/#{name("archive", old)}.enc" in keys
    end

    test "are kept for good without days to keep", ctx do
      put_env(Backup, archive_keep_days: nil)
      dir = backups(ctx.north)
      File.write!(Path.join(dir, name("archive", days_ago(4000))), "x")

      :ok = Boards.enter(ctx.north.code)
      pid = start_supervised!({Backup, board: ctx.north.code})
      Req.Test.allow(Offsite, self(), pid)
      send(pid, :backup)
      _ = :sys.get_state(pid)

      assert name("archive", days_ago(4000)) in files(dir)
    end
  end

  describe "deleting a board" do
    setup ctx do
      :ok = Boards.enter(ctx.north.code)
      {:ok, path} = Backup.archive()
      :ok = Offsite.upload_backup(path, daily: ~D[2026-12-19])
      Boards.leave()
      :ok
    end

    defp keys_of(store, code),
      do:
        store |> FakeS3.objects() |> Map.keys() |> Enum.filter(&String.contains?(&1, "/#{code}/"))

    test "needs it deactivated first", ctx do
      assert Boards.delete(ctx.north.code) == {:error, :active}
      assert File.dir?(Boards.path(ctx.north.code))
      assert Boards.delete("000000") == {:error, :not_found}
    end

    test "deletes its folder and its copies away from the server", ctx do
      refute keys_of(ctx.store, ctx.north.code) == []
      {:ok, _} = Boards.deactivate(ctx.north.code)
      assert {:ok, _} = Boards.delete(ctx.north.code)

      refute File.exists?(Boards.path(ctx.north.code))
      assert Boards.get(ctx.north.code) == nil
      assert keys_of(ctx.store, ctx.north.code) == []
      assert Enum.map(Boards.list(), & &1.code) == [ctx.south.code]
    end

    test "deletes nothing if its copies cannot be deleted", ctx do
      {:ok, _} = Boards.deactivate(ctx.north.code)
      Req.Test.stub(Offsite, &Plug.Conn.send_resp(&1, 500, ""))

      assert {:error, reason} = Boards.delete(ctx.north.code)
      assert reason =~ "failed"
      assert Boards.get(ctx.north.code)
    end
  end
end
