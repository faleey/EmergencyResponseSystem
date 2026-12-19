defmodule EmergencyResponseWeb.ContentSecurityPolicyTest do
  use EmergencyResponseWeb.ConnCase, async: true

  defp policy(conn), do: conn |> get_resp_header("content-security-policy") |> List.first()

  test "pages allow scripts only from the board and the layout's script by its nonce",
       %{conn: conn} do
    conn = get(conn, ~p"/")
    policy = policy(conn)

    assert policy =~ "default-src 'self'"
    assert policy =~ "frame-ancestors 'none'"
    assert policy =~ "connect-src 'self' ws://www.example.com"
    [_, nonce] = Regex.run(~r/script-src 'self' 'nonce-([^']+)'/, policy)

    scripts =
      conn
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query("script:not([src])")

    assert LazyHTML.attribute(scripts, "nonce") == [nonce]
  end

  test "every page gets a new nonce", %{conn: conn} do
    nonce = fn -> Regex.run(~r/'nonce-([^']+)'/, policy(get(conn, ~p"/"))) end
    refute nonce.() == nonce.()
  end

  test "behind the HTTPS proxy the websocket is wss", %{conn: conn} do
    assert policy(get(conn, "https://board.example.ch/")) =~
             "connect-src 'self' wss://board.example.ch;"
  end
end
