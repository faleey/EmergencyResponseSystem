defmodule EmergencyResponseWeb.LoginTest do
  @moduledoc "Protection of the login with a PIN. For the internet see BoardsTest."
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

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
    test "links to the source code (AGPL)", %{conn: conn} do
      put_env(:source_url, "https://example.org/fork")
      html = html_response(get(conn, ~p"/login"), 200)

      assert [_] =
               html
               |> LazyHTML.from_document()
               |> LazyHTML.query(~s(#source-link[href="https://example.org/fork"]))
               |> Enum.to_list()
    end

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

  test "a proxy's headers are ignored in the command post's network", %{conn: conn} do
    conn = put_req_header(conn, "x-forwarded-for", "203.0.113.7")
    ip = conn.remote_ip
    conn = login(conn, @pin)
    assert conn.remote_ip == ip
    assert get_resp_header(conn, "strict-transport-security") == []
  end

  test "there is nothing to open with a single board", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/open")) == "/"
    assert redirected_to(post(conn, ~p"/open", %{"name" => "x", "opening_code" => ""})) == "/"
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
end
