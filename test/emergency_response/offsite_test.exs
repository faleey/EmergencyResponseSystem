defmodule EmergencyResponse.OffsiteTest do
  @moduledoc """
  Copies in object storage (a bucket in memory, `EmergencyResponse.FakeS3`): what is
  written, that the provider cannot read it, and that a new server gets everything back.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias EmergencyResponse.{Backup, Boards, FakeS3, Offsite, Operations}

  @moduletag :tmp_dir
  @passphrase "a long passphrase for the test"

  setup do
    before = Application.get_env(:emergency_response, Offsite)

    Application.put_env(
      :emergency_response,
      Offsite,
      Keyword.merge(before,
        endpoint: "https://storage.example.ch",
        bucket: "bucket",
        prefix: "einsatzlage",
        access_key_id: "id",
        secret_access_key: "secret",
        passphrase: @passphrase,
        keep_days: 30
      )
    )

    on_exit(fn -> Application.put_env(:emergency_response, Offsite, before) end)

    store = start_supervised!(FakeS3)
    Req.Test.stub(Offsite, &FakeS3.call(&1, store))
    %{store: store}
  end

  defp put_env(key, value) do
    before = Application.get_env(:emergency_response, key)
    Application.put_env(:emergency_response, key, value)
    on_exit(fn -> Application.put_env(:emergency_response, key, before) end)
  end

  defp put_offsite(changes) do
    config = Application.get_env(:emergency_response, Offsite)
    Application.put_env(:emergency_response, Offsite, Keyword.merge(config, changes))
  end

  # A copy as Backup writes it, of a database with one journal line.
  defp backup_file(dir, note) do
    path = Path.join(dir, "backup-#{System.unique_integer([:positive])}.db")
    {:ok, conn} = Exqlite.Sqlite3.open(path)
    :ok = Exqlite.Sqlite3.execute(conn, "CREATE TABLE journal (note TEXT)")
    :ok = Exqlite.Sqlite3.execute(conn, "INSERT INTO journal VALUES ('#{note}')")
    :ok = Exqlite.Sqlite3.close(conn)
    path
  end

  describe "encryption" do
    test "only the same passphrase reads a copy" do
      blob = Offsite.encrypt("Keller Hauptstrasse 1")
      refute blob =~ "Keller"
      assert Offsite.decrypt(blob) == {:ok, "Keller Hauptstrasse 1"}

      put_offsite(passphrase: "another passphrase, also long")
      assert {:error, reason} = Offsite.decrypt(blob)
      assert reason =~ "passphrase"
      assert {:error, _} = Offsite.decrypt("not a copy")
    end
  end

  describe "with a single board" do
    test "uploads the newest copy, the copy of the day and the key", ctx do
      path = backup_file(ctx.tmp_dir, "Keller")
      assert :ok = Offsite.upload_backup(path, daily: ~D[2026-12-19])

      objects = FakeS3.objects(ctx.store)

      assert objects |> Map.keys() |> Enum.sort() == [
               "einsatzlage/_server/secret_key.enc",
               "einsatzlage/local/daily/2026-12-19.db.enc",
               "einsatzlage/local/latest.db.enc"
             ]

      assert Offsite.decrypt(objects["einsatzlage/local/latest.db.enc"]) ==
               {:ok, File.read!(path)}

      refute Enum.any?(Map.values(objects), &(&1 =~ "Keller"))
    end

    test "deletes the daily copies older than the days to keep", ctx do
      for date <- ~w(2026-10-01 2026-11-18 2026-11-19 2026-12-18),
          do: FakeS3.put_object(ctx.store, "einsatzlage/local/daily/#{date}.db.enc", "old")

      assert :ok = Offsite.upload_backup(backup_file(ctx.tmp_dir, "x"), daily: ~D[2026-12-19])

      days =
        for "einsatzlage/local/daily/" <> day <- Map.keys(FakeS3.objects(ctx.store)),
            do: day

      assert Enum.sort(days) ==
               ~w(2026-11-19.db.enc 2026-12-18.db.enc 2026-12-19.db.enc)
    end

    test "restores the newest copy, but does not overwrite a database", ctx do
      database = Path.join(ctx.tmp_dir, "einsatzlage.db")
      repo = Application.get_env(:emergency_response, EmergencyResponse.Repo)
      put_env(EmergencyResponse.Repo, Keyword.put(repo, :database, database))

      path = backup_file(ctx.tmp_dir, "Keller")
      :ok = Offsite.upload_backup(path)

      assert Offsite.restore("local") == :ok
      assert File.read!(database) == File.read!(path)

      assert Offsite.restore("local") == {:error, :exists}
      File.write!(database <> "-wal", "old")
      assert Offsite.restore("local", "latest", overwrite: true) == :ok
      refute File.exists?(database <> "-wal")
    end

    test "a missing copy or a wrong passphrase is reported", ctx do
      database = Path.join(ctx.tmp_dir, "einsatzlage.db")
      repo = Application.get_env(:emergency_response, EmergencyResponse.Repo)
      put_env(EmergencyResponse.Repo, Keyword.put(repo, :database, database))

      assert {:error, reason} = Offsite.restore("local", "2026-01-01")
      assert reason =~ "does not exist"

      :ok = Offsite.upload_backup(backup_file(ctx.tmp_dir, "x"))
      put_offsite(passphrase: "another passphrase, also long")
      assert {:error, reason} = Offsite.restore("local")
      assert reason =~ "passphrase"
      refute File.exists?(database)
    end

    test "storage that refuses the requests is an error, not a crash" do
      Req.Test.stub(Offsite, &Plug.Conn.send_resp(&1, 403, "<Code>AccessDenied</Code>"))
      assert {:error, reason} = Offsite.upload_backup(backup_file(System.tmp_dir!(), "x"))
      assert reason =~ "HTTP 403 AccessDenied"
    end
  end

  describe "with several boards" do
    setup %{tmp_dir: tmp} do
      put_env(:boards_dir, Path.join([tmp, "old", "boards"]))
      start_supervised!(Boards)
      on_exit(&Boards.leave/0)

      {:ok, north} = Boards.open("Feuerwehr Nord")
      {:ok, south} = Boards.open("Feuerwehr Süd")

      for {board, title} <- [{north, "Keller Nord"}, {south, "Keller Süd"}] do
        :ok = Boards.enter(board.code)
        {:ok, _} = Operations.create_incident(%{"title" => title}, [], "test")
        {:ok, path} = Backup.write(Path.join(Boards.path(board.code), "board.db"), tmp, "b")
        :ok = Offsite.upload_backup(path, daily: ~D[2026-12-19])
      end

      Boards.leave()
      %{north: north, south: south}
    end

    test "a new server gets every board, its name and password back", ctx do
      stop_supervised!(Boards)
      new_dir = Path.join([ctx.tmp_dir, "new", "boards"])
      File.mkdir_p!(new_dir)
      Application.put_env(:emergency_response, :boards_dir, new_dir)

      assert capture_io(fn -> assert Offsite.restore_all() == :ok end) =~ "restored"

      secret = File.read!(Path.join([ctx.tmp_dir, "new", ".emergency_response_secret"]))
      assert secret == EmergencyResponseWeb.Endpoint.config(:secret_key_base)

      start_supervised!(Boards)
      assert {:ok, _} = Boards.authenticate(ctx.north.code, ctx.north.password)

      :ok = Boards.enter(ctx.south.code)
      assert Enum.map(Operations.list_incidents(), & &1.title) == ["Keller Süd"]
    end

    test "boards that exist on the server are left as they are", ctx do
      assert capture_io(fn -> assert Offsite.restore_all() == :ok end) =~ "left as it is"
      assert Offsite.restore(ctx.north.code) == {:error, :exists}
    end

    test "an archive is copied as well", ctx do
      :ok = Boards.enter(ctx.north.code)
      {:ok, path} = Backup.archive()

      key = "einsatzlage/#{ctx.north.code}/archives/#{Path.basename(path)}.enc"
      assert {:ok, _} = ctx.store |> FakeS3.objects() |> Map.fetch!(key) |> Offsite.decrypt()
      assert %{offsite_at: %DateTime{}, offsite_error: nil} = Backup.status()
    end

    test "the backup process copies its backups and keeps the result", ctx do
      :ok = Boards.enter(ctx.north.code)
      pid = start_supervised!({Backup, board: ctx.north.code})
      Req.Test.allow(Offsite, self(), pid)

      send(pid, :backup)
      _ = :sys.get_state(pid)
      assert %{offsite_at: %DateTime{}, offsite_error: nil} = Backup.status()

      Req.Test.stub(Offsite, &Plug.Conn.send_resp(&1, 500, ""))
      {:ok, _} = Operations.create_incident(%{"title" => "Neu"}, [], "test")
      send(pid, :backup)
      _ = :sys.get_state(pid)
      assert %{offsite_error: "upload of " <> _} = Backup.status()

      # The operator hears of it once, and when it works again.
      _ = :sys.get_state(EmergencyResponse.Alerts)
      key = {:offsite, ctx.north.code}
      assert %{^key => "Board " <> _} = EmergencyResponse.Alerts.active()

      Req.Test.stub(Offsite, &FakeS3.call(&1, ctx.store))
      send(pid, :backup)
      _ = :sys.get_state(pid)
      _ = :sys.get_state(EmergencyResponse.Alerts)
      refute Map.has_key?(EmergencyResponse.Alerts.active(), key)
    end
  end
end
