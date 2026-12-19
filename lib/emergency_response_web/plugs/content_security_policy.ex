defmodule EmergencyResponseWeb.Plugs.ContentSecurityPolicy do
  @moduledoc """
  Tells the browser where the pages may load from, so that injected markup cannot run
  scripts or send data elsewhere: scripts only from the board itself (and the one inline
  script of the root layout, by its nonce `@csp_nonce`), connections only to the board,
  and the page may not be shown inside another site.

  Images may come from anywhere, as map tiles come from the server chosen in the
  settings, also over http in the command post's own network. Inline styles are allowed
  for the map and LiveView, which set them while running.
  """
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    nonce = 18 |> :crypto.strong_rand_bytes() |> Base.encode64()

    conn
    |> assign(:csp_nonce, nonce)
    |> put_resp_header("content-security-policy", policy(conn, nonce))
  end

  defp policy(conn, nonce) do
    Enum.join(
      [
        "default-src 'self'",
        "script-src 'self' 'nonce-#{nonce}'",
        "style-src 'self' 'unsafe-inline'",
        "img-src 'self' data: blob: https: http:",
        "font-src 'self' data:",
        # 'self' includes the page's own websocket only in newer browsers.
        "connect-src 'self' #{websocket(conn)}",
        "object-src 'none'",
        "base-uri 'self'",
        "form-action 'self'",
        "frame-ancestors 'none'"
      ],
      "; "
    )
  end

  defp websocket(%Plug.Conn{scheme: scheme, host: host, port: port}) do
    ws = if scheme == :https, do: "wss", else: "ws"
    default? = (scheme == :https and port == 443) or (scheme == :http and port == 80)
    if default?, do: "#{ws}://#{host}", else: "#{ws}://#{host}:#{port}"
  end
end
