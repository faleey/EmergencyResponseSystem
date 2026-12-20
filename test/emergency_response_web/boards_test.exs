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

  alias EmergencyResponse.{Accounts, Backup, Boards, Messaging, Operations, Personnel, Push, Repo}
  alias EmergencyResponse.Operations.IncidentTypes

  @endpoint EmergencyResponseWeb.Endpoint
  @opening_code "oeffne dich bitte"
  @password "sicheres passwort"
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    put_env(:boards_dir, dir)
    put_env(:opening_code, @opening_code)
    put_env(:cache_incident_types, true)
    start_supervised!(Boards)
    on_exit(&Boards.leave/0)

    {:ok, north} = Boards.open("Feuerwehr Nord")
    {:ok, south} = Boards.open("Feuerwehr Süd")

    # Every board has its admin, with the same username on both.
    for board <- [north, south] do
      {:ok, _} =
        on(board, fn ->
          Accounts.create_first_admin(%{"name" => "Admin", "username" => "admin"}, @password)
        end)
    end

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

  defp login(conn, code, username, password),
    do: post(conn, ~p"/login", %{"board" => code, "username" => username, "password" => password})

  defp logged_in(board), do: login(new_conn(), board.code, "admin", @password)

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
    @opening %{
      "name" => "Feuerwehr West",
      "opening_code" => @opening_code,
      "admin_name" => "Muster Anna",
      "username" => "anna",
      "password" => @password
    }

    test "creates a board with its first admin and logs in", %{conn: conn} do
      conn = post(conn, ~p"/open", @opening)
      assert redirected_to(conn) == "/access"

      [west] = Enum.filter(Boards.list(), &(&1.name == "Feuerwehr West"))
      assert west.code =~ ~r/\A\d{6}\z/

      page = conn |> get(~p"/access") |> html_response(200)
      assert page =~ "/login?board=#{west.code}"
      refute page =~ west.password

      assert {:ok, view, _} = live(conn, ~p"/")
      assert has_element?(view, "#board-title", "Feuerwehr West")
      assert has_element?(view, "#account-link", "Muster Anna")
      assert {:ok, _, _} = live(conn, ~p"/accounts")

      assert [%{username: "anna", role: "admin"}] = on(west, &Accounts.list_accounts/0)
      assert redirected_to(login(new_conn(), west.code, "anna", @password)) == "/"
    end

    test "needs the opening code, a name and the admin's login", %{conn: conn} do
      for params <- [
            %{@opening | "opening_code" => "falsch"},
            %{@opening | "opening_code" => ""},
            Map.delete(@opening, "opening_code"),
            %{@opening | "name" => " "},
            Map.delete(@opening, "name"),
            %{@opening | "admin_name" => ""},
            %{@opening | "username" => "Anna Muster"},
            %{@opening | "password" => "zu kurz"}
          ] do
        assert html_response(post(conn, ~p"/open", params), 200)
      end

      assert length(Boards.list()) == 2
    end

    test "is closed if the operator has not set a code", %{conn: conn} do
      Application.put_env(:emergency_response, :opening_code, "")
      assert redirected_to(post(conn, ~p"/open", %{@opening | "opening_code" => ""})) == "/login"
      assert length(Boards.list()) == 2
    end
  end

  describe "login" do
    test "forgives how code and username are typed", %{north: north} do
      code = String.slice(north.code, 0, 3) <> " " <> String.slice(north.code, 3, 3)
      assert redirected_to(login(new_conn(), code, " Admin ", @password)) == "/"
    end

    test "needs the login of this very board", ctx do
      on(ctx.south, fn ->
        {:ok, _, _} =
          Accounts.create_account(
            %{"name" => "Süd", "username" => "sued", "role" => "admin"},
            "t"
          )
      end)

      for {code, username, password} <- [
            {ctx.north.code, "admin", "falsch"},
            {ctx.north.code, "sued", @password},
            {ctx.north.code, "admin", ""},
            {ctx.north.code, "", ctx.north.password},
            {"000000", "admin", @password},
            {"../" <> ctx.north.code, "sued", @password},
            {nil, nil, nil},
            {%{"a" => "b"}, ["c"], %{}}
          ] do
        assert html_response(login(new_conn(), code, username, password), 200)
      end
    end

    test "blocks an address after too many attempts", %{conn: conn, north: north} do
      for _ <- 1..10, do: login(conn, north.code, "admin", "falsch")
      assert html_response(login(conn, north.code, "admin", @password), 429)
      assert html_response(post(conn, ~p"/open", %{"name" => "X"}), 429)
      assert redirected_to(logged_in(north)) == "/"
    end

    test "is required for everything", %{conn: conn} do
      for path <-
            ~w(/access /account /accounts /setup /export/backup.db /export/journal.csv /export/report / /print /screen),
          do: assert(redirected_to(get(conn, path)) == "/login")
    end

    test "uses a secure cookie and the visitor's address from the proxy", %{north: north} do
      conn = logged_in(north)
      assert conn.resp_cookies["_emergency_response_key"].secure
      assert [_] = get_resp_header(conn, "strict-transport-security")
      assert {10, _, _, _} = conn.remote_ip
    end

    test "a new own password logs the other devices out, not the own one", %{north: north} do
      other = logged_in(north)

      own =
        post(logged_in(north), ~p"/account/password", %{
          "current" => @password,
          "new" => "neues langes passwort"
        })

      assert redirected_to(own) == "/account"
      assert {:ok, _, _} = live(own, ~p"/")
      assert {:error, {:redirect, %{to: "/login"}}} = live(other, ~p"/")
      assert html_response(login(new_conn(), north.code, "admin", @password), 200)
      assert redirected_to(login(new_conn(), north.code, "admin", "neues langes passwort")) == "/"
    end

    test "the board password no longer works once the board has logins", %{north: north} do
      assert html_response(login(new_conn(), north.code, "", north.password), 200)
    end
  end

  describe "logins of the command post" do
    defp revealed(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#revealed-value")
      |> LazyHTML.text()
      |> String.trim()
    end

    defp add_login(view, username, role \\ "command_post") do
      view
      |> form("#account-form",
        account: %{name: "Muster #{username}", username: username, role: role}
      )
      |> render_submit()

      revealed(view)
    end

    defp account_id(board, username),
      do: on(board, fn -> Enum.find(Accounts.list_accounts(), &(&1.username == username)).id end)

    test "an admin adds a login, which logs in with the shown password", %{north: north} do
      {:ok, view, _} = live(logged_in(north), ~p"/accounts")
      password = add_login(view, "beat")
      assert has_element?(view, "#revealed-username", "beat")

      conn = login(new_conn(), north.code, "beat", password)
      assert redirected_to(conn) == "/"
      {:ok, board, _} = live(conn, ~p"/")
      assert has_element?(board, "#account-link")
      refute has_element?(board, "#user-button")

      # A command post login does not manage logins.
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/accounts")
    end

    test "a new password, a deactivation or a deletion logs the login out", %{north: north} do
      {:ok, admin, _} = live(logged_in(north), ~p"/accounts")
      first = add_login(admin, "beat")
      id = account_id(north, "beat")

      beat = login(new_conn(), north.code, "beat", first)
      {:ok, _, _} = live(beat, ~p"/")
      # Phoenix closes the socket with this id, and with it the open pages.
      EmergencyResponseWeb.Endpoint.subscribe("account:#{north.code}:#{id}")

      admin |> element("#reset-#{id}") |> render_click()
      second = revealed(admin)
      refute second == first
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
      assert {:error, {:redirect, %{to: "/login"}}} = live(beat, ~p"/")
      assert html_response(login(new_conn(), north.code, "beat", first), 200)

      beat = login(new_conn(), north.code, "beat", second)
      admin |> element("#active-#{id}") |> render_click()
      assert {:error, {:redirect, %{to: "/login"}}} = live(beat, ~p"/")
      assert html_response(login(new_conn(), north.code, "beat", second), 200)

      admin |> element("#active-#{id}") |> render_click()
      assert redirected_to(login(new_conn(), north.code, "beat", second)) == "/"

      admin |> element("#delete-#{id}") |> render_click()
      refute has_element?(admin, "#accounts-#{id}")
      assert html_response(login(new_conn(), north.code, "beat", second), 200)
    end

    test "a new admin manages logins, and the last admin stays", %{north: north} do
      {:ok, admin, _} = live(logged_in(north), ~p"/accounts")
      password = add_login(admin, "beat")
      id = account_id(north, "beat")
      own = account_id(north, "admin")

      admin |> element("#role-#{id}") |> render_click()
      assert {:ok, _, _} = live(login(new_conn(), north.code, "beat", password), ~p"/accounts")

      # One's own login cannot be changed here.
      refute has_element?(admin, "#delete-#{own}")
      render_click(admin, "delete_account", %{"id" => to_string(own)})
      assert on(north, fn -> Accounts.get_account(own) end)
    end

    test "a login is only for its own board", %{north: north, south: south} do
      {:ok, view, _} = live(logged_in(north), ~p"/accounts")
      password = add_login(view, "beat")
      assert html_response(login(new_conn(), south.code, "beat", password), 200)
    end
  end

  describe "device links" do
    defp device_link(board, name) do
      {:ok, view, _} = live(logged_in(board), ~p"/accounts")
      view |> form("#device-form", device_link: %{name: name}) |> render_submit()

      url =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#revealed-value")
        |> LazyHTML.text()
        |> String.trim()

      {view, URI.parse(url).path}
    end

    test "open the big screen and the printout, nothing else", %{north: north} do
      {_, path} = device_link(north, "Grossbildschirm")
      assert path =~ ~r"\A/device/#{north.code}-"

      conn = get(new_conn(), path)
      assert redirected_to(conn) == "/screen"
      conn = recycle(conn)

      assert {:ok, _, _} = live(conn, ~p"/screen")
      assert {:ok, _, _} = live(conn, ~p"/print")
      assert {:error, {:redirect, %{to: "/screen"}}} = live(conn, ~p"/")
      assert redirected_to(get(conn, ~p"/export/backup.db")) == "/screen"
      assert redirected_to(get(conn, ~p"/account")) == "/screen"
    end

    test "stop working when withdrawn", %{north: north} do
      {admin, path} = device_link(north, "Grossbildschirm")
      conn = recycle(get(new_conn(), path))
      {:ok, _, _} = live(conn, ~p"/screen")
      id = on(north, fn -> hd(Accounts.list_device_links()).id end)
      EmergencyResponseWeb.Endpoint.subscribe("device:#{north.code}:#{id}")

      admin |> element("#delete-device-#{id}") |> render_click()

      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
      assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/screen")
      assert redirected_to(get(new_conn(), path)) == "/login"
    end

    test "do not open another board", %{north: north, south: south} do
      {_, path} = device_link(north, "Grossbildschirm")
      [_, token] = Regex.run(~r"-(.+)\z", path)
      assert redirected_to(get(new_conn(), "/device/#{south.code}-#{token}")) == "/login"
      assert redirected_to(get(new_conn(), "/device/kaputt")) == "/login"
    end
  end

  describe "the operator" do
    test "gives a board's admin a new password, or a new login", %{north: north} do
      out =
        ExUnit.CaptureIO.capture_io(fn -> Boards.print_admin_password(north.code, "admin") end)

      [_, password] = Regex.run(~r/password (\S+)/, out)
      assert html_response(login(new_conn(), north.code, "admin", @password), 200)
      assert redirected_to(login(new_conn(), north.code, "admin", password)) == "/"

      out =
        ExUnit.CaptureIO.capture_io(fn -> Boards.print_admin_password(north.code, "Notfall") end)

      [_, password] = Regex.run(~r/password (\S+)/, out)
      conn = login(new_conn(), north.code, "notfall", password)
      assert {:ok, _, _} = live(conn, ~p"/accounts")

      assert ExUnit.CaptureIO.capture_io(fn -> Boards.print_admin_password("000000", "x") end) =~
               "no board"

      assert Boards.current() == nil
    end
  end

  describe "standby keys" do
    defp standby_key(board) do
      {:ok, view, _} = live(logged_in(board), ~p"/accounts")
      view |> form("#standby-form", standby: %{name: "Laptop KP"}) |> render_submit()

      [_, key] =
        Regex.run(
          ~r/STANDBY_KEY=(\S+)/,
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("#revealed-value")
          |> LazyHTML.text()
        )

      {view, key}
    end

    defp sync(key) do
      new_conn()
      |> put_req_header("authorization", "Bearer " <> key)
      |> get(~p"/sync/latest.db")
    end

    test "fetch the board's copy, without logins", %{north: north} do
      {view, key} = standby_key(north)
      assert key =~ ~r/\A#{north.code}-/
      assert render(view) =~ "STANDBY_URL="

      conn = sync(key)
      assert conn.status == 200
      assert "SQLite format 3" <> _ = conn.resp_body
      refute conn.resp_body =~ "pbkdf2"
      assert get_resp_header(conn, "x-board-name") == [URI.encode("Feuerwehr Nord")]
      assert has_element?(view, "#standby-keys", "Laptop KP")
    end

    test "only with the right key of the right board", %{north: north, south: south} do
      {_, key} = standby_key(north)
      [_, token] = String.split(key, "-", parts: 2)

      assert response(sync(south.code <> "-" <> token), 401)
      assert response(sync(north.code <> "-falsch"), 401)
      assert response(get(new_conn(), ~p"/sync/latest.db"), 401)

      # It opens no pages, and a device link fetches no copy.
      assert redirected_to(get(new_conn(), "/device/#{key}")) == "/login"
      {:ok, devices, _} = live(logged_in(north), ~p"/accounts")
      devices |> form("#device-form", device_link: %{name: "TV"}) |> render_submit()

      link =
        devices
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#revealed-value")
        |> LazyHTML.text()

      [_, display] = Regex.run(~r"/device/(\S+)", link)
      assert response(sync(display), 401)
    end

    test "stop working when withdrawn or the board is deactivated", %{north: north} do
      {_, key} = standby_key(north)
      assert response(sync(key), 200)

      {:ok, _} = Boards.deactivate(north.code)
      assert response(sync(key), 403)
      {:ok, _} = Boards.activate(north.code)
      assert response(sync(key), 200)

      {:ok, view, _} = live(logged_in(north), ~p"/accounts")
      id = on(north, fn -> hd(Accounts.list_device_links()).id end)
      view |> element("#delete-standby-#{id}") |> render_click()
      assert response(sync(key), 401)
    end
  end

  describe "a board from before personal logins" do
    setup do
      {:ok, west} = Boards.open("Feuerwehr West")
      %{west: west}
    end

    test "its admin logs in with the board password once and creates a login", %{west: west} do
      conn = login(new_conn(), west.code, "", west.password)
      assert redirected_to(conn) == "/setup"
      conn = recycle(conn)
      assert {:error, {:redirect, %{to: "/setup"}}} = live(conn, ~p"/")

      assert html_response(
               post(conn, ~p"/setup", %{
                 "name" => "Anna",
                 "username" => "anna",
                 "password" => "kurz"
               }),
               200
             )

      conn =
        post(conn, ~p"/setup", %{"name" => "Anna", "username" => "anna", "password" => @password})

      assert redirected_to(conn) == "/accounts"
      assert {:ok, _, _} = live(recycle(conn), ~p"/accounts")

      assert html_response(login(new_conn(), west.code, "", west.password), 200)
      assert redirected_to(login(new_conn(), west.code, "anna", @password)) == "/"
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
          "account" => get_session(conn, "account"),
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
      # The copy is for a laptop: without the logins and their password hashes.
      refute download.(ctx.north) =~ "pbkdf2"

      # A server keeps no map for the time without internet, and serves none.
      {:ok, view, _} = live(logged_in(ctx.north), ~p"/settings")
      refute has_element?(view, "#offline-map-status")
      assert response(get(new_conn(), "/tiles/0123456789abcdef/6/33/22"), 404)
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

    test "notifications reach the phones of the board they are about, and no copy", ctx do
      test = self()

      Req.Test.stub(Push, fn conn ->
        send(test, {:pushed, conn.request_path})
        Plug.Conn.send_resp(conn, 201, "")
      end)

      {public, _} = :crypto.generate_key(:ecdh, :prime256v1)

      keys = %{
        "p256dh" => Base.url_encode64(public, padding: false),
        "auth" => Base.url_encode64(:crypto.strong_rand_bytes(16), padding: false)
      }

      # On each board, Hans is checked in with an approved phone that turned them on.
      for board <- [ctx.north, ctx.south] do
        on(board, fn ->
          [member] = Personnel.list_members()
          station = hd(Operations.list_stations())
          {:ok, _} = Personnel.check_in(member, station.id, "t")
          {:ok, phone} = Personnel.register_phone(member, station)
          {:ok, phone} = Personnel.approve_phone(phone.id, "t")
          endpoint = "https://fcm.googleapis.com/send/#{board.code}"
          params = %{"endpoint" => endpoint, "keys" => keys}
          {:ok, _} = Push.subscribe(phone, params, locale: "de", path: "/join/x")
        end)
      end

      {:ok, _} = on(ctx.north, fn -> Messaging.send_message(nil, %{"text" => "Nord"}, "EL") end)

      path = "/send/#{ctx.north.code}"
      assert_received {:pushed, ^path}
      refute_received {:pushed, _}

      # The copy is for a laptop, which could not send them.
      refute response(get(logged_in(ctx.north), ~p"/export/backup.db"), 200) =~ "googleapis"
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
