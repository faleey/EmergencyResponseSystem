defmodule EmergencyResponse.OfflineMapTest do
  use EmergencyResponseWeb.ConnCase, async: false

  alias EmergencyResponse.OfflineMap
  alias EmergencyResponse.Operations.Settings
  alias EmergencyResponseWeb.MapConfig

  @url "https://tiles.example.com/{z}/{x}/{y}.png"
  @png <<0x89, "PNG", 13, 10, 26, 10, "a tile">>
  # A village in the middle of Switzerland.
  @lat 46.8
  @lon 8.23

  setup do
    :ok = OfflineMap.delete()
    on_exit(fn -> OfflineMap.delete() end)

    OfflineMap.subscribe()
    serve(fn conn -> Plug.Conn.send_resp(conn, 200, @png) end)
    # The download runs in the process of the offline map, for this test.
    Req.Test.allow(OfflineMap, self(), Process.whereis(OfflineMap))
    :ok
  end

  # The map service: tells the test which tile was asked for.
  defp serve(answer) do
    test = self()

    Req.Test.stub(OfflineMap, fn conn ->
      send(test, {:asked, conn.host, conn.request_path})
      answer.(conn)
    end)
  end

  defp download(urls \\ [@url], radius \\ 2, zoom \\ 12) do
    :ok = OfflineMap.download(urls, @lat, @lon, radius, zoom)
    assert_receive {OfflineMap, %{state: state} = status} when state in [:ready, :failed], 5_000
    status
  end

  defp asked do
    receive do
      {:asked, _host, path} -> [path | asked()]
    after
      0 -> []
    end
  end

  describe "the area" do
    test "is one tile per level where the map shows the whole region, and more with detail" do
      assert OfflineMap.plan(@lat, @lon, 2, 6).count == 1
      assert Enum.to_list(OfflineMap.plan(@lat, @lon, 2, 6).tiles) == [{6, 33, 22}]

      # 4 km across are about 20 tiles of 200 m at zoom 17, in each direction.
      detail = OfflineMap.plan(@lat, @lon, 2, 17)
      at_17 = Enum.count(detail.tiles, fn {z, _, _} -> z == 17 end)
      assert at_17 in 300..500
      assert detail.count == Enum.count(detail.tiles)
      assert OfflineMap.plan(@lat, @lon, 5, 17).count > detail.count
    end
  end

  describe "a download" do
    test "keeps the tiles of the area, and serves them" do
      assert OfflineMap.local_url(@url) == nil
      total = OfflineMap.plan(@lat, @lon, 2, 12).count

      status = download()

      assert %{
               state: :ready,
               tiles: ^total,
               total: ^total,
               missing: 0,
               radius_km: 2,
               max_zoom: 12
             } =
               status

      assert status.bytes == total * byte_size(@png)
      assert "/6/33/22.png" in asked()

      key = OfflineMap.key(@url)
      assert OfflineMap.local_url(@url) == "/tiles/#{key}/{z}/{x}/{y}"

      conn = get(build_conn(), "/tiles/#{key}/6/33/22")
      assert response(conn, 200) == @png
      assert get_resp_header(conn, "content-type") == ["image/png"]

      # Not there, of another map, or not a tile at all: the map asks the map service.
      for path <-
            ~w(/tiles/#{key}/6/1/1 /tiles/0123456789abcdef/6/33/22 /tiles/#{key}/6/33/..%2F22
                     /tiles/..%2F..%2Fx/6/33/22 /tiles/#{key}/6/33/22x) do
        assert response(get(build_conn(), path), 404) == ""
      end
    end

    test "tells the map where the laptop has its tiles" do
      settings = %Settings{map_base: "custom", map_custom_url: @url, map_overlay_url: ""}
      refute Map.has_key?(MapConfig.build(settings).base, :offline)

      download()
      key = OfflineMap.key(@url)

      assert %{url: @url, offline: "/tiles/" <> ^key <> "/{z}/{x}/{y}"} =
               MapConfig.build(settings).base

      # Another map has none.
      assert MapConfig.build(%Settings{map_base: "swisstopo_grey"}).base[:offline] == nil
    end

    test "is known again after a restart, and does not fetch what is there" do
      download()
      asked()

      :ok = Supervisor.terminate_child(EmergencyResponse.Supervisor, OfflineMap)
      {:ok, pid} = Supervisor.restart_child(EmergencyResponse.Supervisor, OfflineMap)

      status = OfflineMap.status()
      assert status.state == :ready
      assert status.tiles == OfflineMap.plan(@lat, @lon, 2, 12).count
      assert OfflineMap.local_url(@url)

      Req.Test.allow(OfflineMap, self(), pid)
      download()
      assert asked() == []
    end

    test "of base map and overlay keeps both, and drops the tiles of maps no longer used" do
      overlay = "https://overlay.example.com/{z}/{x}/{y}.png"
      status = download([@url, overlay, nil])
      assert status.tiles == 2 * OfflineMap.plan(@lat, @lon, 2, 12).count
      assert OfflineMap.local_url(overlay)

      download([overlay])
      assert OfflineMap.local_url(@url) == nil
      assert response(get(build_conn(), "/tiles/#{OfflineMap.key(@url)}/6/33/22"), 404)
      assert response(get(build_conn(), "/tiles/#{OfflineMap.key(overlay)}/6/33/22"), 200)
    end

    test "is refused for OpenStreetMap, for too large an area, and without a map" do
      osm = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
      assert {:error, :not_allowed} = OfflineMap.download([osm], @lat, @lon, 2, 12)
      assert {:error, :not_allowed} = OfflineMap.download([@url, osm], @lat, @lon, 2, 12)
      assert {:error, :too_many} = OfflineMap.download([@url], @lat, @lon, 20, 18)
      assert {:error, :no_map} = OfflineMap.download([nil, ""], @lat, @lon, 2, 12)
      assert asked() == []
      assert OfflineMap.status().state == :none
    end

    test "counts what the map service does not have, and keeps nothing that is no image" do
      serve(fn conn ->
        case conn.request_path do
          "/6/" <> _ -> Plug.Conn.send_resp(conn, 404, "")
          "/7/" <> _ -> Plug.Conn.send_resp(conn, 200, "<html>Please log in</html>")
          _ -> Plug.Conn.send_resp(conn, 200, @png)
        end
      end)

      total = OfflineMap.plan(@lat, @lon, 2, 12).count
      assert %{state: :ready, missing: 2, tiles: tiles} = download()
      assert tiles == total - 2

      key = OfflineMap.key(@url)
      assert response(get(build_conn(), "/tiles/#{key}/7/66/45"), 404)
    end

    test "stops when the map service cannot be reached, and goes on later" do
      serve(fn conn -> Plug.Conn.send_resp(conn, 503, "") end)

      assert %{state: :failed, tiles: 0, error: :unreachable} = download([@url], 2, 16)

      # Not all of the area was tried.
      assert length(asked()) < OfflineMap.plan(@lat, @lon, 2, 16).count

      serve(fn conn -> Plug.Conn.send_resp(conn, 200, @png) end)
      assert %{state: :ready, missing: 0, error: nil} = download([@url], 2, 16)
    end

    test "can be deleted" do
      download()
      :ok = OfflineMap.delete()

      assert OfflineMap.status().state == :none
      assert OfflineMap.local_url(@url) == nil
      refute File.exists?(OfflineMap.dir())
    end
  end
end
