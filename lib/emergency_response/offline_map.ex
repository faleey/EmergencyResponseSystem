defmodule EmergencyResponse.OfflineMap do
  @moduledoc """
  The map without internet, for the laptop in the command post's own network: the map
  tiles of an area around the map's centre are downloaded once, while the laptop has
  internet, and kept in the folder `tiles` next to the database. The devices then ask
  the laptop for a tile first (`EmergencyResponseWeb.TileController`), and the map
  service only for those it does not have.

  One area is kept, for the base map and the overlay of the settings at the time of the
  download: `tiles/<key of the tile URL>/<z>/<x>/<y>` and `tiles/map.json`, which says
  what it is. Tiles that are already there are not fetched again, so a download that
  was stopped goes on where it was.

  Not on a server on the internet, where the devices reach the map service anyway. And
  not from openstreetmap.org, whose tile usage policy forbids downloading tiles ahead;
  a tile server of one's own is fine. swisstopo's free geodata may be used with its
  source named, within fair use: the download fetches two tiles at a time and the
  area is limited (`@max_tiles`).
  """
  use GenServer

  require Logger

  alias EmergencyResponse.{Boards, Cache, Geocoder, Repo}

  @topic "offline_map"
  # From the whole region on one tile down to the chosen detail.
  @min_zoom 6
  @max_tiles 40_000
  @max_tile_bytes 2_000_000
  # In a row, e.g. without internet: no point in trying the rest.
  @max_failures 30
  @none %{state: :none, tiles: 0, total: 0, missing: 0, bytes: 0, error: nil}

  ## Configuration

  @doc "Whether this installation can keep the map: a single board, not on the internet."
  def enabled?, do: not Boards.enabled?()

  @doc "The process, only if `enabled?/0`."
  def children, do: if(enabled?(), do: [__MODULE__], else: [])

  defp config, do: Application.get_env(:emergency_response, __MODULE__, [])

  @doc "The folder with the tiles."
  def dir do
    config()[:dir] || Repo.config()[:database] |> Path.dirname() |> Path.join("tiles")
  end

  def max_tiles, do: @max_tiles

  @doc "Whether tiles of this URL may be downloaded ahead."
  def allowed?(url) when is_binary(url) do
    # Without the braces of {z}, {x} and {y}, which are not allowed in an address.
    case url |> String.replace(["{", "}"], "") |> URI.new() do
      {:ok, %URI{scheme: scheme, host: host}} when scheme in ["https", "http"] and host != nil ->
        not (host == "openstreetmap.org" or String.ends_with?(host, ".openstreetmap.org"))

      _ ->
        false
    end
  end

  def allowed?(_), do: false

  ## What is there

  @doc """
  What is kept or being downloaded: `state` is `:none`, `:running`, `:ready` (also if
  the download was stopped: what is there is used) or `:failed`; `tiles` of `total` are
  there, `missing` could not be fetched; with `radius_km`, `max_zoom` and the time `at`.
  `error` says why it failed: `:unreachable` (the map service) or `:crashed`.
  """
  def status, do: Cache.get({__MODULE__, :status}, @none)

  @doc "The current process receives `{EmergencyResponse.OfflineMap, status}` on changes."
  def subscribe, do: Phoenix.PubSub.subscribe(EmergencyResponse.PubSub, @topic)

  @doc """
  The address at which the laptop serves the tiles of the map service at `url`, as a
  template like the service's own, or nil if it has none of them.
  """
  def local_url(url) when is_binary(url) and url != "" do
    key = key(url)
    if key in Cache.get({__MODULE__, :keys}, []), do: "/tiles/#{key}/{z}/{x}/{y}"
  end

  def local_url(_), do: nil

  @doc """
  A tile the laptop has, as `{:ok, content type, image}`. All parts come from a request's
  path, as text: only a key of a map that is kept and whole numbers lead to a file.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def read_tile(key, z, x, y) do
    with true <- key in Cache.get({__MODULE__, :keys}, []),
         {z, ""} <- Integer.parse(z),
         {x, ""} <- Integer.parse(x),
         {y, ""} <- Integer.parse(y),
         {:ok, image} <- File.read(file(key, {z, x, y})),
         type when is_binary(type) <- content_type(image) do
      {:ok, type, image}
    else
      _ -> :error
    end
  end

  @doc "The kind of image in a tile file, by its first bytes."
  def content_type(<<0xFF, 0xD8, _::binary>>), do: "image/jpeg"
  def content_type(<<0x89, "PNG", _::binary>>), do: "image/png"
  def content_type(<<"RIFF", _::binary-4, "WEBP", _::binary>>), do: "image/webp"
  def content_type(<<"GIF8", _::binary>>), do: "image/gif"
  def content_type(_), do: nil

  ## The area

  @doc """
  The tiles of the square `radius_km` around a point for the zoom levels up to
  `max_zoom`, as a stream of `{z, x, y}`, and how many they are.
  """
  def plan(lat, lon, radius_km, max_zoom) do
    north = lat + radius_km / 111.32
    south = lat - radius_km / 111.32
    spread = radius_km / (111.32 * :math.cos(lat * :math.pi() / 180))

    ranges =
      for z <- @min_zoom..max(max_zoom, @min_zoom) do
        {x1, y1} = tile(north, lon - spread, z)
        {x2, y2} = tile(south, lon + spread, z)
        {z, x1..x2//1, y1..y2//1}
      end

    count =
      ranges |> Enum.map(fn {_, xs, ys} -> Range.size(xs) * Range.size(ys) end) |> Enum.sum()

    tiles =
      Stream.flat_map(ranges, fn {z, xs, ys} -> for x <- xs, y <- ys, do: {z, x, y} end)

    %{count: count, tiles: tiles}
  end

  # The tile a point is on (Web Mercator, as all the map services here use).
  defp tile(lat, lon, z) do
    n = Integer.pow(2, z)
    lat = lat |> max(-85.0) |> min(85.0)
    rad = lat * :math.pi() / 180
    x = (lon + 180) / 360 * n
    y = (1 - :math.log(:math.tan(rad) + 1 / :math.cos(rad)) / :math.pi()) / 2 * n
    {clamp(floor(x), n), clamp(floor(y), n)}
  end

  defp clamp(value, n), do: value |> max(0) |> min(n - 1)

  ## Downloading

  # The files below are all in the configured folder `dir/0`: under the key of a tile URL
  # (16 hex digits of its hash, or a folder found in there) and the tile's numbers.

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Starts downloading the tiles of the map services `urls` around a point. Returns `:ok`,
  or `{:error, :running | :not_allowed | :too_many | :no_map}`. Tiles of other map
  services that were kept before are deleted.
  """
  def download(urls, lat, lon, radius_km, max_zoom) do
    urls = urls |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq()

    cond do
      urls == [] -> {:error, :no_map}
      not Enum.all?(urls, &allowed?/1) -> {:error, :not_allowed}
      plan(lat, lon, radius_km, max_zoom).count * length(urls) > @max_tiles -> {:error, :too_many}
      true -> GenServer.call(__MODULE__, {:download, urls, {lat, lon, radius_km, max_zoom}})
    end
  end

  @doc "Stops a running download. What it has fetched stays, and is used."
  def cancel, do: GenServer.call(__MODULE__, :cancel)

  @doc "Deletes all tiles."
  def delete, do: GenServer.call(__MODULE__, :delete, :timer.minutes(2))

  @impl true
  def init(_opts) do
    Process.flag(:trap_exit, true)
    restore()
    {:ok, %{worker: nil, meta: nil}}
  end

  @impl true
  def handle_call({:download, _, _}, _from, %{worker: pid} = state) when is_pid(pid),
    do: {:reply, {:error, :running}, state}

  # sobelow_skip ["Traversal.FileModule"]
  def handle_call({:download, urls, {lat, lon, radius_km, max_zoom} = area}, _from, state) do
    keys = Enum.map(urls, &key/1)
    for old <- kept_keys(), old not in keys, do: File.rm_rf(Path.join(dir(), old))

    total = plan(lat, lon, radius_km, max_zoom).count * length(urls)

    meta = %{
      urls: urls,
      lat: lat,
      lon: lon,
      radius_km: radius_km,
      max_zoom: max_zoom,
      total: total,
      at: DateTime.utc_now(:second)
    }

    Cache.put({__MODULE__, :keys}, keys)
    put_status(Map.merge(meta, %{state: :running, tiles: 0, missing: 0, bytes: 0, error: nil}))

    server = self()
    {:ok, worker} = Task.start_link(Boards.bind(fn -> work(server, urls, area) end))
    {:reply, :ok, %{state | worker: worker, meta: meta}}
  end

  def handle_call(:cancel, _from, %{worker: pid} = state) when is_pid(pid) do
    Process.exit(pid, :kill)
    {:reply, :ok, finish(state, :ready, nil)}
  end

  def handle_call(:cancel, _from, state), do: {:reply, :ok, state}

  # sobelow_skip ["Traversal.FileModule"]
  def handle_call(:delete, _from, state) do
    if is_pid(state.worker), do: Process.exit(state.worker, :kill)
    File.rm_rf(dir())
    Cache.put({__MODULE__, :keys}, [])
    put_status(@none)
    {:reply, :ok, %{state | worker: nil, meta: nil}}
  end

  @impl true
  def handle_info({:progress, pid, counts}, %{worker: pid} = state) do
    put_status(Map.merge(status(), counts))
    {:noreply, state}
  end

  def handle_info({:done, pid, counts, error}, %{worker: pid} = state) do
    put_status(Map.merge(status(), counts))
    {:noreply, finish(state, if(error, do: :failed, else: :ready), error)}
  end

  # The worker has crashed.
  def handle_info({:EXIT, pid, reason}, %{worker: pid} = state) when reason != :normal do
    Logger.error("Download of the offline map stopped: #{inspect(reason)}")
    {:noreply, finish(state, :failed, :crashed)}
  end

  def handle_info(_message, state), do: {:noreply, state}

  # Writes down what is there, so that it is known after a restart.
  # sobelow_skip ["Traversal.FileModule"]
  defp finish(state, result, error) do
    status = Map.merge(status(), %{state: result, error: error, at: DateTime.utc_now(:second)})
    put_status(status)

    meta =
      Map.take(status, [
        :urls,
        :lat,
        :lon,
        :radius_km,
        :max_zoom,
        :total,
        :tiles,
        :missing,
        :bytes,
        :at
      ])

    File.mkdir_p!(dir())
    File.write!(meta_path(), Jason.encode!(meta))
    %{state | worker: nil, meta: nil}
  end

  defp put_status(status) do
    Cache.put({__MODULE__, :status}, status)
    Phoenix.PubSub.broadcast(EmergencyResponse.PubSub, @topic, {__MODULE__, status})
  end

  # After a restart: what map.json says, if its tiles are still there.
  # sobelow_skip ["Traversal.FileModule"]
  defp restore do
    with {:ok, json} <- File.read(meta_path()),
         {:ok, %{"urls" => urls, "at" => at} = meta} when is_list(urls) <- Jason.decode(json),
         {:ok, at, _} <- DateTime.from_iso8601(at) do
      Cache.put({__MODULE__, :keys}, Enum.map(urls, &key/1))

      Cache.put({__MODULE__, :status}, %{
        state: :ready,
        urls: urls,
        lat: meta["lat"],
        lon: meta["lon"],
        radius_km: meta["radius_km"],
        max_zoom: meta["max_zoom"],
        total: meta["total"] || 0,
        tiles: meta["tiles"] || 0,
        missing: meta["missing"] || 0,
        bytes: meta["bytes"] || 0,
        at: at,
        error: nil
      })
    else
      _ ->
        Cache.put({__MODULE__, :keys}, [])
        Cache.put({__MODULE__, :status}, @none)
    end
  end

  defp kept_keys do
    case File.ls(dir()) do
      {:ok, names} -> Enum.filter(names, &File.dir?(Path.join(dir(), &1)))
      {:error, _} -> []
    end
  end

  ## The worker

  defp work(server, urls, {lat, lon, radius_km, max_zoom}) do
    plan = plan(lat, lon, radius_km, max_zoom)
    # Once for all tiles, see Geocoder.readable_certificates/1.
    certificates = Geocoder.readable_certificates(:public_key.cacerts_get())
    jobs = Stream.flat_map(urls, fn url -> Stream.map(plan.tiles, &{url, &1, certificates}) end)

    {counts, error} =
      jobs
      |> Task.async_stream(Boards.bind(&fetch/1),
        max_concurrency: 2,
        timeout: 60_000,
        on_timeout: :kill_task
      )
      |> Enum.reduce_while({%{tiles: 0, missing: 0, bytes: 0}, 0}, fn result,
                                                                      {counts, failures} ->
        {counts, failures} = count(result, counts, failures)

        if rem(counts.tiles + counts.missing, 20) == 0,
          do: send(server, {:progress, self(), counts})

        if failures >= @max_failures,
          do: {:halt, {counts, :unreachable}},
          else: {:cont, {counts, failures}}
      end)
      |> case do
        {counts, :unreachable} -> {counts, :unreachable}
        {counts, _failures} -> {counts, nil}
      end

    send(server, {:done, self(), counts, error})
  end

  defp count({:ok, {:ok, bytes}}, counts, _failures),
    do: {%{counts | tiles: counts.tiles + 1, bytes: counts.bytes + bytes}, 0}

  # The map service has no such tile, e.g. outside the country it covers.
  defp count({:ok, :none}, counts, _failures), do: {%{counts | missing: counts.missing + 1}, 0}

  defp count(_failed, counts, failures),
    do: {%{counts | missing: counts.missing + 1}, failures + 1}

  defp fetch({url, {z, x, y} = tile, certificates}) do
    path = file(key(url), tile)

    case File.stat(path) do
      {:ok, %File.Stat{size: size}} when size > 0 ->
        {:ok, size}

      _ ->
        [
          url: tile_url(url, z, x, y),
          headers: [{"user-agent", "Einsatzlage offline map"}],
          decode_body: false,
          receive_timeout: 20_000,
          connect_options: [transport_opts: [cacerts: certificates]],
          retry: :transient,
          max_retries: 2
        ]
        |> Keyword.merge(config()[:req_options] || [])
        |> Req.get()
        |> case do
          {:ok, %{status: 200, body: body}}
          when is_binary(body) and byte_size(body) <= @max_tile_bytes ->
            if content_type(body), do: write(path, body), else: :error

          {:ok, %{status: status}} when status in [204, 400, 404] ->
            :none

          _ ->
            :error
        end
    end
  end

  # Renamed once complete, so that half a tile is never served.
  # sobelow_skip ["Traversal.FileModule"]
  defp write(path, body) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path <> ".part", body)
    File.rename!(path <> ".part", path)
    {:ok, byte_size(body)}
  end

  @doc "The address of a tile at the map service, from its URL template."
  def tile_url(url, z, x, y) do
    url
    |> String.replace("{z}", Integer.to_string(z))
    |> String.replace("{x}", Integer.to_string(x))
    |> String.replace("{y}", Integer.to_string(y))
    |> String.replace("{s}", "a")
    |> String.replace("{r}", "")
  end

  ## Files

  @doc "Names the folder of a map service's tiles: the same URL, the same folder."
  def key(url),
    do: :sha256 |> :crypto.hash(url) |> Base.encode16(case: :lower) |> binary_part(0, 16)

  defp file(key, {z, x, y}), do: Path.join([dir(), key, "#{z}", "#{x}", "#{y}"])
  defp meta_path, do: Path.join(dir(), "map.json")
end
