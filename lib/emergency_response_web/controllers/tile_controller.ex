defmodule EmergencyResponseWeb.TileController do
  @moduledoc """
  Map tiles the laptop keeps for the time without internet
  (`EmergencyResponse.OfflineMap`). The map asks here first and, where this answers 404,
  the map service itself.

  Without a login, like the map services: a crew's phone shows the map of its job
  before it is approved in the command post's own network, and tiles are public data.
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.OfflineMap

  # What is sent is a file the laptop has downloaded as a tile, and only if it starts as
  # an image does: its content type is one of four image types, never one a browser runs.
  # sobelow_skip ["XSS.ContentType", "XSS.SendResp"]
  def show(conn, %{"key" => key, "z" => z, "x" => x, "y" => y}) do
    with true <- OfflineMap.enabled?(),
         {:ok, type, image} <- OfflineMap.read_tile(key, z, x, y) do
      conn
      |> put_resp_content_type(type, nil)
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("cache-control", "public, max-age=3600")
      |> send_resp(200, image)
    else
      _ -> send_resp(conn, 404, "")
    end
  end
end
