defmodule EmergencyResponse.StandbyTest do
  @moduledoc """
  The laptop as standby for a board on a server (`EmergencyResponse.Standby`): it fetches
  the copy from a real board through `/sync/latest.db`, and takes it over.
  """
  use EmergencyResponse.DataCase, async: false

  alias EmergencyResponse.{Accounts, Boards, Operations, Standby}

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp} do
    # The server, with its boards in their own files ...
    put_env(:boards_dir, Path.join(tmp, "boards"))
    start_supervised!(Boards)
    on_exit(&Boards.leave/0)
    {:ok, board} = Boards.open("Feuerwehr Nord")

    {:ok, key} =
      Boards.run(board.code, fn ->
        {:ok, _} = Operations.create_incident(%{"title" => "Keller Server"}, [], "Server")

        {:ok, _link, token} =
          Accounts.create_device_link(%{"name" => "Laptop KP"}, "t", "standby")

        {:ok, token}
      end)

    # ... and the laptop, whose database is the test's.
    put_env(Standby,
      url: "https://board.example.com/",
      key: board.code <> "-" <> key,
      req_options: [plug: {Req.Test, Standby}]
    )

    Req.Test.stub(Standby, &server/1)
    pid = start_supervised!(Standby)
    Req.Test.allow(Standby, self(), pid)
    on_exit(fn -> File.rm_rf(Path.dirname(Standby.copy_path())) end)
    EmergencyResponse.Cache.delete({Standby, :status})

    %{board: board, key: key, pid: pid}
  end

  defp put_env(key, value) do
    before = Application.get_env(:emergency_response, key)
    Application.put_env(:emergency_response, key, value)
    on_exit(fn -> Application.put_env(:emergency_response, key, before) end)
  end

  # The stub runs in the laptop's process, which must not stay on the server's board.
  defp server(conn) do
    EmergencyResponseWeb.Endpoint.call(conn, [])
  after
    Boards.leave()
  end

  defp titles, do: Operations.list_incidents(:all) |> Enum.map(& &1.title) |> Enum.sort()

  test "fetches the server's copy and takes it over", ctx do
    {:ok, _} = Operations.create_incident(%{"title" => "Keller Laptop"}, [], "KP")

    assert Standby.fetch_now() == :ok
    assert %{board: "Feuerwehr Nord", at: %DateTime{}, error: nil} = Standby.status()
    assert File.exists?(Standby.copy_path())

    # The key was used on the server.
    assert Boards.run(ctx.board.code, fn -> hd(Accounts.list_device_links()).last_used_at end)

    Operations.subscribe()
    assert {:ok, %NaiveDateTime{}} = Standby.take_over("Muster Anna")
    assert titles() == ["Keller Server"]
    assert_receive {Operations, {:changed, %{replaced: true}}}

    assert [%{event: "standby_taken_over", author: "Muster Anna"}] =
             Enum.filter(Operations.all_journal(), &(&1.event == "standby_taken_over"))
  end

  test "keeps the last good copy when a fetch fails", ctx do
    assert Standby.fetch_now() == :ok
    good = File.read!(Standby.copy_path())

    Req.Test.stub(Standby, &Plug.Conn.send_resp(&1, 200, "kein SQLite"))
    assert {:error, "the copy is not usable" <> _} = Standby.fetch_now()
    assert File.read!(Standby.copy_path()) == good

    Req.Test.stub(Standby, &Req.Test.transport_error(&1, :econnrefused))
    assert {:error, "the server cannot be reached" <> _} = Standby.fetch_now()
    assert %{error: "the server cannot be reached" <> _, at: %DateTime{}} = Standby.status()

    # Withdrawn on the server.
    Req.Test.stub(Standby, &server/1)

    Boards.run(ctx.board.code, fn ->
      {:ok, _} = Accounts.delete_device_link(hd(Accounts.list_device_links()), "t")
    end)

    assert {:error, "the server refused the standby key" <> _} = Standby.fetch_now()
  end

  test "reports a server of another version at the fetch and keeps the usable copy", ctx do
    assert Standby.fetch_now() == :ok
    good = File.read!(Standby.copy_path())

    Boards.run(ctx.board.code, fn ->
      Repo.query!("INSERT INTO schema_migrations (version) VALUES (99990101000000)")
    end)

    assert Standby.fetch_now() == {:error, :other_version}
    assert %{error: :other_version, at: %DateTime{}} = Standby.status()
    assert File.read!(Standby.copy_path()) == good
    refute File.exists?(Standby.copy_path() <> ".partial")
  end

  test "still has the copy after a restart while the server is down" do
    assert Standby.fetch_now() == :ok
    fetched = Standby.status()

    Req.Test.stub(Standby, &Req.Test.transport_error(&1, :econnrefused))
    restart()

    assert %{board: "Feuerwehr Nord", error: nil, at: %DateTime{} = at} =
             status = Standby.status()

    assert abs(DateTime.diff(at, fetched.at)) <= 2
    assert abs(NaiveDateTime.diff(status.local, fetched.local)) <= 2

    assert {:error, "the server cannot be reached" <> _} = Standby.fetch_now()
    assert %{at: ^at} = Standby.status()
    assert {:ok, %NaiveDateTime{}} = Standby.take_over("KP")
    assert titles() == ["Keller Server"]
  end

  test "warns after a restart if the laptop has another version than its copy" do
    assert Standby.fetch_now() == :ok
    Repo.query!("INSERT INTO schema_migrations (version) VALUES (99990101000000)")
    restart()
    assert %{error: :other_version, at: %DateTime{}} = Standby.status()
  end

  # Like a restart of the laptop, which forgets everything in memory.
  defp restart do
    :ok = stop_supervised(Standby)
    EmergencyResponse.Cache.delete({Standby, :status})
    Req.Test.allow(Standby, self(), start_supervised!(Standby))
  end

  test "takes over nothing without a copy, or from another version" do
    {:ok, _} = Operations.create_incident(%{"title" => "Keller Laptop"}, [], "KP")
    assert Standby.take_over("KP") == {:error, :no_copy}

    assert Standby.fetch_now() == :ok
    {:ok, conn} = Exqlite.Sqlite3.open(Standby.copy_path())

    :ok =
      Exqlite.Sqlite3.execute(
        conn,
        "DELETE FROM schema_migrations WHERE version = (SELECT max(version) FROM schema_migrations)"
      )

    :ok = Exqlite.Sqlite3.close(conn)

    assert Standby.take_over("KP") == {:error, :other_version}
    assert titles() == ["Keller Laptop"]
  end
end
