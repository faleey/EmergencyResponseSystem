defmodule EmergencyResponseWeb.MapConfig do
  @moduledoc """
  Turns the map settings into the tile layer configuration used by the
  Leaflet hooks. swisstopo layers come from the free geo.admin.ch WMTS
  in Web Mercator (EPSG:3857).
  """

  alias EmergencyResponse.OfflineMap
  alias EmergencyResponse.Operations.Settings

  @swisstopo "https://wmts.geo.admin.ch/1.0.0/%{layer}/default/current/3857/{z}/{x}/{y}.jpeg"
  @swisstopo_attr ~s(© <a href="https://www.swisstopo.admin.ch/" target="_blank">swisstopo</a>)

  def build(%Settings{} = s) do
    %{
      enabled: s.map_enabled,
      base: s |> base() |> offline(),
      overlay:
        if(s.map_overlay_url != "",
          do: offline(%{url: s.map_overlay_url, opacity: s.map_overlay_opacity})
        ),
      center: [s.map_lat, s.map_lon],
      zoom: s.map_zoom
    }
  end

  @doc "The tile URLs of the settings' base map and overlay, the latter nil if there is none."
  def tile_urls(%Settings{} = s),
    do: [base(s).url, if(s.map_overlay_url != "", do: s.map_overlay_url)]

  # Where the laptop keeps this layer's tiles for the time without internet, the map asks
  # it first (`offline`), see EmergencyResponse.OfflineMap.
  defp offline(%{url: url} = layer) do
    case OfflineMap.local_url(url) do
      nil -> layer
      local -> Map.put(layer, :offline, local)
    end
  end

  defp base(%Settings{map_base: "swisstopo_color"}),
    do: swisstopo("ch.swisstopo.pixelkarte-farbe", 18)

  defp base(%Settings{map_base: "swisstopo_grey"}),
    do: swisstopo("ch.swisstopo.pixelkarte-grau", 18)

  defp base(%Settings{map_base: "swissimage"}),
    do: swisstopo("ch.swisstopo.swissimage", 19)

  defp base(%Settings{map_base: "osm"}) do
    %{
      url: "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
      attribution:
        ~s(© <a href="https://www.openstreetmap.org/copyright" target="_blank">OpenStreetMap</a>),
      maxNativeZoom: 19,
      maxZoom: 20
    }
  end

  defp base(%Settings{map_base: "custom", map_custom_url: url} = s) when url != "" do
    %{url: url, attribution: s.map_custom_attribution, maxNativeZoom: 19, maxZoom: 20}
  end

  defp base(_), do: swisstopo("ch.swisstopo.pixelkarte-farbe", 18)

  defp swisstopo(layer, max_native) do
    %{
      url: String.replace(@swisstopo, "%{layer}", layer),
      attribution: @swisstopo_attr,
      maxNativeZoom: max_native,
      maxZoom: 20
    }
  end
end
