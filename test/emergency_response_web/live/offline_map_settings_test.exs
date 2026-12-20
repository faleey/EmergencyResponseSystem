defmodule EmergencyResponseWeb.OfflineMapSettingsTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{OfflineMap, Operations}

  @png <<0x89, "PNG", 13, 10, 26, 10, "a tile">>

  setup %{conn: conn} do
    :ok = OfflineMap.delete()
    on_exit(fn -> OfflineMap.delete() end)

    Req.Test.stub(OfflineMap, &Plug.Conn.send_resp(&1, 200, @png))
    Req.Test.allow(OfflineMap, self(), Process.whereis(OfflineMap))
    OfflineMap.subscribe()

    %{conn: init_test_session(conn, %{"locale" => "en"})}
  end

  defp use_map(attrs) do
    {:ok, _} = Operations.update_settings(Operations.get_settings(), attrs, "t")
  end

  test "the settings say what a download would fetch", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "#offline-map-status", "No map downloaded yet.")
    refute has_element?(view, "#offline-map-delete")
    small = view |> element("#offline-map-plan") |> render()

    large =
      view
      |> form("#offline-map-form", offline: %{radius: "20", zoom: "18"})
      |> render_change()

    # Too much for a map service that is free to use.
    assert has_element?(view, "#offline-map-plan", "too many")
    assert has_element?(view, "#offline-map-download[disabled]")
    refute large =~ small
  end

  test "the map is downloaded, used by the board's map, and can be deleted", %{conn: conn} do
    use_map(%{
      "map_base" => "custom",
      "map_custom_url" => "https://tiles.example.com/{z}/{x}/{y}.png"
    })

    {:ok, view, _html} = live(conn, ~p"/settings")

    view
    |> form("#offline-map-form", offline: %{radius: "2", zoom: "14"})
    |> render_submit()

    assert_receive {OfflineMap, %{state: :ready, tiles: tiles}}, 5_000
    assert tiles > 10

    assert has_element?(view, "#offline-map-status", "#{tiles} map tiles")
    assert has_element?(view, "#offline-map-status", "2 km around the centre, up to zoom 14")

    # The open maps are told to ask the laptop first.
    key = OfflineMap.key("https://tiles.example.com/{z}/{x}/{y}.png")
    offline = "/tiles/#{key}/{z}/{x}/{y}"
    assert_push_event view, "map:data", %{config: %{base: %{offline: ^offline}}}

    view |> element("#offline-map-delete") |> render_click()
    assert has_element?(view, "#offline-map-status", "No map downloaded yet.")
    assert OfflineMap.local_url("https://tiles.example.com/{z}/{x}/{y}.png") == nil
  end

  test "a download that fails says so", %{conn: conn} do
    Req.Test.stub(OfflineMap, &Plug.Conn.send_resp(&1, 503, ""))
    {:ok, view, _html} = live(conn, ~p"/settings")

    view |> form("#offline-map-form", offline: %{radius: "2", zoom: "16"}) |> render_submit()
    assert_receive {OfflineMap, %{state: :failed}}, 5_000

    assert has_element?(view, "#offline-map-error", "the map service cannot be reached")
  end

  test "OpenStreetMap's map is not offered for download", %{conn: conn} do
    use_map(%{"map_base" => "osm"})
    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "#offline-map-not-allowed")
    refute has_element?(view, "#offline-map-form")
  end
end
