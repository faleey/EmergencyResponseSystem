defmodule EmergencyResponseWeb.JoinLink do
  @moduledoc """
  Link and QR code for the self check-in at a firehouse.

  The link uses the address the board itself was opened with. If that is
  `localhost`, phones could not reach it, so this computer's address on the
  local network is used instead. It also carries the language of the board, so
  that the phone shows the same one.
  """

  alias EmergencyResponse.Boards

  @local_hosts ~w(localhost 127.0.0.1 ::1)

  @doc "Full check-in URL, or nil if this computer has no network address."
  def url(board_uri, token, locale), do: url(board_uri, token, locale, &lan_ip/0)

  @doc false
  def url(board_uri, token, locale, lan_ip) do
    uri = URI.parse(board_uri)
    host = if uri.host in @local_hosts, do: lan_ip.(), else: uri.host

    if host do
      URI.to_string(%URI{
        scheme: uri.scheme,
        host: host,
        port: uri.port,
        path: "/join/#{token}",
        query: URI.encode_query(%{"locale" => locale})
      })
    end
  end

  @doc "The firehouse's token for the link. With several boards it also names the board."
  def token(station) do
    case Boards.current() do
      nil -> station.join_token
      code -> code <> "-" <> station.join_token
    end
  end

  @doc "The firehouse's token without the board."
  def station_token(token), do: token |> String.split("-") |> List.last()

  @doc "Makes the current process work on the board of the link."
  def enter_board(token) do
    if Boards.enabled?(),
      do: token |> String.split("-") |> hd() |> Boards.enter(),
      else: :ok
  end

  @doc """
  The QR code of `url` as markup to put into a page: an inline SVG that scales with its
  container. Safe, as EQRCode draws only rectangles.
  """
  def qr(url), do: {:safe, qr_svg(url)}

  @doc "QR code as an inline SVG that scales with its container."
  def qr_svg(url) do
    url
    |> EQRCode.encode(:m)
    |> EQRCode.svg(viewbox: true)
    |> String.replace(~r/^<\?xml[^>]*\?>\s*/, "")
  end

  defp lan_ip do
    case :inet.getifaddrs() do
      {:ok, interfaces} -> lan_ip(interfaces)
      _ -> nil
    end
  end

  defp lan_ip(interfaces) do
    interfaces
    |> Enum.filter(fn {_name, opts} -> :up in Keyword.get(opts, :flags, []) end)
    |> Enum.flat_map(fn {name, opts} ->
      for {:addr, ip} <- opts, private?(ip), do: {name, ip}
    end)
    # Prefer Wi-Fi/Ethernet (en0, eth0, wlan0) over virtual interfaces and VPNs.
    |> Enum.sort_by(fn {name, _ip} ->
      {not String.starts_with?(to_string(name), ["en", "eth", "wl"]), name}
    end)
    |> case do
      [{_name, ip} | _] -> ip |> :inet.ntoa() |> to_string()
      [] -> nil
    end
  end

  defp private?({192, 168, _, _}), do: true
  defp private?({10, _, _, _}), do: true
  defp private?({172, b, _, _}) when b in 16..31, do: true
  defp private?(_), do: false
end
