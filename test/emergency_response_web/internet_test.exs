defmodule EmergencyResponseWeb.InternetTest do
  @moduledoc "What differs when the board is on the internet, and the protection of the login."
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations
  alias EmergencyResponseWeb.LoginLimiter

  @pin "vier kurze Worte"

  setup %{conn: conn} do
    put_env(:access_pin, @pin)
    %{conn: %{conn | remote_ip: unique_ip()}}
  end

  defp put_env(key, value) do
    before = Application.get_env(:emergency_response, key)
    Application.put_env(:emergency_response, key, value)
    on_exit(fn -> Application.put_env(:emergency_response, key, before) end)
  end

  defp unique_ip do
    n = System.unique_integer([:positive])
    {10, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}
  end

  defp login(conn, pin), do: post(conn, ~p"/login", %{"pin" => pin})

  describe "login" do
    test "opens the board until the PIN is changed", %{conn: conn} do
      conn = login(conn, @pin)
      assert redirected_to(conn) == "/"
      assert {:ok, _view, _} = live(conn, ~p"/")

      Application.put_env(:emergency_response, :access_pin, "another secret")
      assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/")
    end

    test "does not accept a missing or malformed PIN", %{conn: conn} do
      assert html_response(post(conn, ~p"/login", %{}), 200)
      assert html_response(login(conn, %{"a" => "b"}), 200)
    end

    test "blocks an address after too many wrong attempts, not others", %{conn: conn} do
      for _ <- 1..LoginLimiter.max_attempts(), do: assert(html_response(login(conn, "x"), 200))

      blocked = login(conn, @pin)
      assert html_response(blocked, 429)
      assert [_] = get_resp_header(blocked, "retry-after")

      assert redirected_to(login(%{conn | remote_ip: unique_ip()}, @pin)) == "/"
    end
  end

  describe "login limiter" do
    test "lets an address try again after the waiting time" do
      ip = unique_ip()
      for _ <- 1..LoginLimiter.max_attempts(), do: assert(LoginLimiter.attempt(ip, 1000) == :ok)
      assert LoginLimiter.attempt(ip, 1100) == {:wait, 500}
      assert LoginLimiter.attempt(ip, 1600) == :ok
    end

    test "treats an IPv6 network as one address" do
      net = System.unique_integer([:positive]) |> rem(65_536)

      for n <- 1..LoginLimiter.max_attempts(),
          do: assert(LoginLimiter.attempt({0x2001, 0xDB8, 1, net, 0, 0, 0, n}, 1000) == :ok)

      assert {:wait, _} = LoginLimiter.attempt({0x2001, 0xDB8, 1, net, 9, 9, 9, 9}, 1000)
    end
  end

  describe "behind the proxy" do
    setup %{conn: conn} do
      conn =
        conn
        |> put_req_header("x-forwarded-for", "203.0.113.7")
        |> put_req_header("x-forwarded-proto", "https")

      %{conn: conn}
    end

    test "takes over the visitor's address and makes the cookie secure", %{conn: conn} do
      put_env(:internet, true)
      conn = login(conn, @pin)
      assert conn.remote_ip == {203, 0, 113, 7}
      assert conn.resp_cookies["_emergency_response_key"].secure
      assert [_] = get_resp_header(conn, "strict-transport-security")
    end

    test "the headers are ignored in the command post's network", %{conn: conn} do
      ip = conn.remote_ip
      conn = login(conn, @pin)
      assert conn.remote_ip == ip
      assert conn.scheme == :http
      assert get_resp_header(conn, "strict-transport-security") == []
    end
  end

  describe "backup download" do
    test "needs the PIN", %{conn: conn} do
      assert redirected_to(get(conn, ~p"/export/backup.db")) == "/login"
    end

    test "delivers a database file", %{conn: conn} do
      conn = conn |> login(@pin) |> get(~p"/export/backup.db")
      assert "SQLite format 3" <> _ = response(conn, 200)
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ~r/board-.*\.db/
    end
  end

  describe "check-in" do
    setup do
      {:ok, station} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
      {:ok, team} = Operations.create_team(%{"name" => "1 TLF", "station_id" => station.id}, "t")
      {:ok, _} = Operations.create_incident(%{"title" => "Keller"}, [team.id], "t")
      {:ok, 1} = Operations.import_members("Kpl Muster Hans", station.id, "t")
      [hans] = Operations.list_members()
      %{station: station, team: team, hans: hans}
    end

    test "shows job and messages only once the phone is approved", ctx do
      put_env(:internet, true)
      {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.station.join_token}")
      view |> form("#join-search-form", %{"q" => "muster"}) |> render_change()
      view |> element("#join-member-#{ctx.hans.id}") |> render_click()
      {:ok, _} = Operations.place_member(Operations.get_member(ctx.hans.id), ctx.team.id, "t")
      {:ok, message} = Operations.send_message(nil, %{"text" => "Sammeln"}, "t")

      assert has_element?(view, "#join-pending")
      refute has_element?(view, "#join-crew")
      refute has_element?(view, "#join-offline")
      refute has_element?(view, "#unread-#{message.id}")

      [phone] = Operations.list_phones()
      {:ok, _} = Operations.approve_phone(phone.id, "t")
      assert has_element?(view, "#join-crew", "Keller")
      assert has_element?(view, "#unread-#{message.id}")
    end

    test "limits the phones waiting for approval", ctx do
      for _ <- 1..100, do: {:ok, _} = Operations.register_phone(ctx.hans, ctx.station)
      assert {:error, :too_many_phones} = Operations.register_phone(ctx.hans, ctx.station)

      assert {:error, :too_many_phones} =
               Operations.self_register(ctx.station, %{"name" => "Neu Nora"})

      assert length(Operations.list_members()) == 1
    end
  end
end
