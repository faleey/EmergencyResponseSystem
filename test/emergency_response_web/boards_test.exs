defmodule EmergencyResponseWeb.BoardsTest do
  @moduledoc """
  Several boards in one installation, above all that they are kept apart. Uses real
  boards with database files of their own.
  """
  use ExUnit.Case, async: false

  use EmergencyResponseWeb, :verified_routes
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn

  alias EmergencyResponse.{Backup, Boards, Messaging, Operations, Personnel, Repo}
  alias EmergencyResponse.Operations.IncidentTypes

  @endpoint EmergencyResponseWeb.Endpoint
  @opening_code "oeffne dich bitte"
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    put_env(:boards_dir, dir)
    put_env(:opening_code, @opening_code)
    put_env(:cache_incident_types, true)
    start_supervised!(Boards)
    on_exit(&Boards.leave/0)

    {:ok, north} = Boards.open("Feuerwehr Nord")
    {:ok, south} = Boards.open("Feuerwehr Süd")
    %{conn: new_conn(), north: north, south: south}
  end

  defp put_env(key, value) do
    before = Application.get_env(:emergency_response, key)
    Application.put_env(:emergency_response, key, value)
    on_exit(fn -> Application.put_env(:emergency_response, key, before) end)
  end

  defp new_conn do
    n = System.unique_integer([:positive])
    ip = "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"

    build_conn()
    |> put_req_header("x-forwarded-for", ip)
    |> put_req_header("x-forwarded-proto", "https")
  end

  defp login(conn, code, password),
    do: post(conn, ~p"/login", %{"board" => code, "password" => password})

  defp logged_in(board), do: login(new_conn(), board.code, board.password)

  # Runs on a board without leaving it set in the test's process.
  defp on(board, fun) do
    :ok = Boards.enter(board.code)
    result = fun.()
    Boards.leave()
    result
  end

  defp add_incident(board, title),
    do: on(board, fn -> Operations.create_incident(%{"title" => title}, [], "t") end)

  describe "opening" do
    test "creates a board with code and password and logs in", %{conn: conn} do
      params = %{"name" => "Feuerwehr West", "opening_code" => @opening_code}
      conn = post(conn, ~p"/open", params)
      assert redirected_to(conn) == "/access"

      [west] = Enum.filter(Boards.list(), &(&1.name == "Feuerwehr West"))
      assert west.code =~ ~r/\A\d{6}\z/
      assert west.password =~ ~r/\A[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}\z/

      page = conn |> get(~p"/access") |> html_response(200)
      assert page =~ west.password
      assert page =~ "/login?board=#{west.code}"
      assert {:ok, view, _} = live(conn, ~p"/")
      assert has_element?(view, "#board-title", "Feuerwehr West")
    end

    test "needs the opening code and a name", %{conn: conn} do
      for params <- [
            %{"name" => "X", "opening_code" => "falsch"},
            %{"name" => "X", "opening_code" => ""},
            %{"name" => "X"},
            %{"name" => " ", "opening_code" => @opening_code},
            %{"opening_code" => @opening_code}
          ] do
        assert html_response(post(conn, ~p"/open", params), 200)
      end

      assert length(Boards.list()) == 2
    end

    test "is closed if the operator has not set a code", %{conn: conn} do
      Application.put_env(:emergency_response, :opening_code, "")
      assert html_response(post(conn, ~p"/open", %{"name" => "X", "opening_code" => ""}), 200)
      assert length(Boards.list()) == 2
    end
  end

  describe "login" do
    test "forgives how code and password are typed", %{north: north} do
      code = String.slice(north.code, 0, 3) <> " " <> String.slice(north.code, 3, 3)
      password = " " <> (north.password |> String.upcase() |> String.replace("-", " "))
      assert redirected_to(login(new_conn(), code, password)) == "/"
    end

    test "needs the password of this very board", ctx do
      for {code, password} <- [
            {ctx.north.code, ctx.south.password},
            {ctx.north.code, ""},
            {"000000", ctx.north.password},
            {"../" <> ctx.north.code, ctx.south.password},
            {nil, nil},
            {%{"a" => "b"}, ["c"]}
          ] do
        assert html_response(login(new_conn(), code, password), 200)
      end
    end

    test "blocks an address after too many attempts", %{conn: conn, north: north} do
      for _ <- 1..10, do: login(conn, north.code, "falsch")
      assert html_response(login(conn, north.code, north.password), 429)
      params = %{"name" => "X", "opening_code" => @opening_code}
      assert html_response(post(conn, ~p"/open", params), 429)
      assert redirected_to(logged_in(north)) == "/"
    end

    test "is required for everything", %{conn: conn} do
      for path <- [~p"/access", ~p"/export/backup.db", ~p"/export/journal.csv", ~p"/", ~p"/print"],
          do: assert(redirected_to(get(conn, path)) == "/login")
    end

    test "uses a secure cookie and the visitor's address from the proxy", %{north: north} do
      conn = login(new_conn(), north.code, north.password)
      assert conn.resp_cookies["_emergency_response_key"].secure
      assert [_] = get_resp_header(conn, "strict-transport-security")
      assert {10, _, _, _} = conn.remote_ip
    end

    test "a new password logs the other devices out, not the own one", %{north: north} do
      other = logged_in(north)
      own = post(logged_in(north), ~p"/access/password")
      assert redirected_to(own) == "/access"

      assert {:ok, _, _} = live(own, ~p"/")
      assert {:error, {:redirect, %{to: "/login"}}} = live(other, ~p"/")
      assert html_response(login(new_conn(), north.code, north.password), 200)
      assert redirected_to(logged_in(Boards.get(north.code))) == "/"
    end
  end

  describe "separation" do
    test "every board shows only its own data and changes", ctx do
      {:ok, north, _} = live(logged_in(ctx.north), ~p"/")
      {:ok, south, _} = live(logged_in(ctx.south), ~p"/")
      {:ok, incident} = add_incident(ctx.north, "Keller Nord")

      assert has_element?(north, "#incidents-#{incident.id}", "Keller Nord")
      refute has_element?(south, "#incidents-#{incident.id}")
      assert on(ctx.south, fn -> Operations.list_incidents(:all) end) == []
      refute_received {Operations, _}
    end

    test "changes are announced only on the own board", ctx do
      on(ctx.south, &Operations.subscribe/0)
      add_incident(ctx.north, "Keller")
      refute_received {Operations, _}
      add_incident(ctx.south, "Baum")
      assert_received {Operations, {:changed, _}}
    end

    test "a connection's process does not stay on the previous visitor's board", ctx do
      add_incident(ctx.north, "Keller Nord")
      # In tests the requests run in the test's process, like those of a connection.
      north = get(logged_in(ctx.north), ~p"/export/incidents.csv")
      assert response(north, 200) =~ "Keller Nord"
      assert Boards.current() == ctx.north.code

      assert redirected_to(get(new_conn(), ~p"/export/incidents.csv")) == "/login"
      assert Boards.current() == nil
      assert Repo.get_dynamic_repo() == Repo

      refute response(get(logged_in(ctx.south), ~p"/export/incidents.csv"), 200) =~ "Keller Nord"
    end

    test "a session cannot be moved to another board", ctx do
      conn = ctx.north |> logged_in() |> get(~p"/access")

      forged =
        init_test_session(new_conn(), %{
          "board" => ctx.south.code,
          "key" => get_session(conn, "key")
        })

      assert {:error, {:redirect, %{to: "/login"}}} = live(forged, ~p"/")
    end

    test "incident types, backups and the download belong to the board", ctx do
      on(ctx.north, fn ->
        type = hd(IncidentTypes.all())
        {:ok, _} = Operations.save_incident_type(type, %{"name" => "Nur Nord"}, "t")
        assert "Nur Nord" in Enum.map(IncidentTypes.all(), & &1.name)
      end)

      on(ctx.south, fn ->
        refute "Nur Nord" in Enum.map(IncidentTypes.all(), & &1.name)
      end)

      add_incident(ctx.north, "Keller Nord")
      assert {:ok, path} = on(ctx.north, &Backup.archive/0)
      assert path =~ "/#{ctx.north.code}/backups/archive-"

      download = fn board -> response(get(logged_in(board), ~p"/export/backup.db"), 200) end
      assert download.(ctx.north) =~ "Keller Nord"
      refute download.(ctx.south) =~ "Keller Nord"
    end

    test "a quiet board is not copied over and over", ctx do
      server = start_supervised!({Backup, board: ctx.north.code})
      dir = Path.join(Boards.path(ctx.north.code), "backups")
      db = Path.join(Boards.path(ctx.north.code), "board.db")

      backups = fn ->
        send(server, :backup)
        _ = :sys.get_state(server)
        length(Path.wildcard(Path.join(dir, "backup-*.db")))
      end

      quiet = fn ->
        for f <- [db, db <> "-wal"], do: File.touch!(f, System.os_time(:second) - 3600)
      end

      quiet.()
      assert backups.() == 1
      quiet.()
      assert backups.() == 1
      add_incident(ctx.north, "Keller")
      assert backups.() == 2
    end

    test "resetting one board leaves the others alone", ctx do
      add_incident(ctx.north, "Keller Nord")
      add_incident(ctx.south, "Keller Süd")
      {:ok, _} = on(ctx.north, fn -> Operations.reset_event("t") end)
      assert on(ctx.north, fn -> Operations.list_incidents(:all) end) == []
      assert [%{title: "Keller Süd"}] = on(ctx.south, fn -> Operations.list_incidents(:all) end)
    end

    test "boards are there again after a restart", ctx do
      add_incident(ctx.north, "Keller Nord")
      :ok = stop_supervised(Boards)
      start_supervised!(Boards)
      assert [%{title: "Keller Nord"}] = on(ctx.north, fn -> Operations.list_incidents(:all) end)
      assert redirected_to(logged_in(ctx.north)) == "/"
    end
  end

  describe "check-in" do
    setup ctx do
      for board <- [ctx.north, ctx.south] do
        on(board, fn ->
          {:ok, station} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
          {:ok, 1} = Personnel.import_members("Kpl Muster Hans", station.id, "t")
        end)
      end

      station = on(ctx.north, fn -> hd(Operations.list_stations()) end)
      %{station: station, token: "#{ctx.north.code}-#{station.join_token}"}
    end

    defp choose_hans(view) do
      view |> form("#join-search-form", %{"q" => "muster"}) |> render_change()
      view |> element("[id^=join-member-]") |> render_click()
    end

    test "the QR code leads to the right board", ctx do
      {:ok, view, _} = live(logged_in(ctx.north), ~p"/presence/#{ctx.station.id}/qr")
      assert has_element?(view, "#join-url", "/join/#{ctx.token}")
      refute has_element?(view, "#join-wifi-hint")

      {:ok, phone, _} = live(ctx.conn, ~p"/join/#{ctx.token}")
      choose_hans(phone)
      assert on(ctx.north, &Personnel.count_pending_phones/0) == 1
      assert on(ctx.south, &Personnel.count_pending_phones/0) == 0
    end

    test "a code for another or no board is refused", ctx do
      {:ok, view, _} =
        live(ctx.conn, ~p"/join/#{ctx.south.code <> "-" <> ctx.station.join_token}")

      assert has_element?(view, "#join-invalid")

      for token <- [ctx.station.join_token, "000000-#{ctx.station.join_token}", "x"],
          do: assert({:error, {:redirect, %{to: "/login"}}} = live(ctx.conn, ~p"/join/#{token}"))
    end

    test "an approved phone is not recognised on another board", ctx do
      {token, south_token} =
        {on(ctx.north, fn ->
           {:ok, phone} = Personnel.register_phone(hd(Personnel.list_members()), ctx.station)
           {:ok, _} = Personnel.approve_phone(phone.id, "t")
           EmergencyResponseWeb.JoinLive.sign(phone)
         end),
         on(ctx.south, fn ->
           station = hd(Operations.list_stations())
           {:ok, _} = Personnel.register_phone(hd(Personnel.list_members()), station)
           "#{ctx.south.code}-#{station.join_token}"
         end)}

      conn = put_connect_params(ctx.conn, %{"member_token" => token})
      {:ok, north, _} = live(conn, ~p"/join/#{ctx.token}")
      assert has_element?(north, "#join-check-out")
      {:ok, south, _} = live(conn, ~p"/join/#{south_token}")
      refute has_element?(south, "#join-check-out")
      assert has_element?(south, "#join-search-form")
    end

    test "shows job and messages only once the phone is approved", ctx do
      {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.token}")
      choose_hans(view)

      message =
        on(ctx.north, fn ->
          {:ok, team} = Operations.create_team(%{"name" => "1 TLF"}, "t")
          {:ok, _} = Operations.create_incident(%{"title" => "Keller"}, [team.id], "t")
          {:ok, _} = Personnel.place_member(hd(Personnel.list_members()), team.id, "t")
          {:ok, message} = Messaging.send_message(nil, %{"text" => "Sammeln"}, "t")
          message
        end)

      assert has_element?(view, "#join-pending")
      refute has_element?(view, "#join-crew")
      refute has_element?(view, "#join-offline")
      refute has_element?(view, "#unread-#{message.id}")

      on(ctx.north, fn ->
        {:ok, _} = Personnel.approve_phone(hd(Personnel.list_phones()).id, "t")
      end)

      assert has_element?(view, "#join-crew", "Keller")
      assert has_element?(view, "#unread-#{message.id}")
    end

    test "limits the phones waiting for approval", ctx do
      on(ctx.north, fn ->
        hans = hd(Personnel.list_members())
        for _ <- 1..100, do: {:ok, _} = Personnel.register_phone(hans, ctx.station)
        assert {:error, :too_many_phones} = Personnel.register_phone(hans, ctx.station)

        assert {:error, :too_many_phones} =
                 Personnel.self_register(ctx.station, %{"name" => "Neu Nora"})
      end)
    end
  end
end
