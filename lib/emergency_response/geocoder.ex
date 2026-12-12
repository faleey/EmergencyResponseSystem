defmodule EmergencyResponse.Geocoder do
  @moduledoc """
  Address search. Default provider is the federal geo.admin.ch search
  (addresses, places, parcels in Switzerland); Nominatim (OpenStreetMap)
  is available for locations outside Switzerland.
  """

  @type result :: %{label: String.t(), lat: float(), lon: float()}

  @spec search(String.t(), String.t()) :: {:ok, [result]} | {:error, term()}
  def search(query, provider \\ "geoadmin")

  def search(query, provider) when is_binary(query) do
    query = String.trim(query)

    cond do
      String.length(query) < 3 -> {:ok, []}
      provider == "geoadmin" -> geoadmin(query)
      provider == "nominatim" -> nominatim(query)
      true -> {:ok, []}
    end
  end

  defp geoadmin(query) do
    "https://api3.geo.admin.ch/rest/services/api/SearchServer"
    |> Req.get(
      params: [searchText: query, type: "locations", sr: "4326", limit: 8],
      receive_timeout: 8_000,
      retry: false,
      connect_options: connect_options()
    )
    |> case do
      {:ok, %{status: 200, body: %{"results" => results}}} ->
        {:ok,
         for %{"attrs" => %{"label" => label, "lat" => lat, "lon" => lon}} <- results do
           %{label: strip_tags(label), lat: lat, lon: lon}
         end}

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp nominatim(query) do
    "https://nominatim.openstreetmap.org/search"
    |> Req.get(
      params: [q: query, format: "jsonv2", limit: 8],
      headers: [{"user-agent", "EmergencyResponseSystem/0.1 (self-hosted fire brigade board)"}],
      receive_timeout: 8_000,
      retry: false,
      connect_options: connect_options()
    )
    |> case do
      {:ok, %{status: 200, body: results}} when is_list(results) ->
        {:ok,
         for %{"display_name" => label, "lat" => lat, "lon" => lon} <- results do
           %{label: label, lat: to_float(lat), lon: to_float(lon)}
         end}

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp connect_options,
    do: [transport_opts: [cacerts: readable_certificates(:public_key.cacerts_get())]]

  @doc """
  The certificates Erlang can decode. A single invalid one among those of the computer
  otherwise makes every HTTPS request crash, e.g. the one the DYMO label printer software
  installs (its country is "USA" instead of "US").
  """
  def readable_certificates(certificates) do
    Enum.filter(certificates, fn {:cert, der, _decoded} ->
      try do
        :public_key.der_decode(:Certificate, der)
        true
      rescue
        _ -> false
      end
    end)
  end

  defp strip_tags(label), do: label |> String.replace(~r/<[^>]*>/, "") |> String.trim()

  defp to_float(value) when is_float(value), do: value
  defp to_float(value) when is_integer(value), do: value * 1.0

  defp to_float(value) when is_binary(value) do
    case Float.parse(value) do
      {f, _} -> f
      :error -> 0.0
    end
  end
end
