defmodule EmergencyResponseWeb.ScreenLive do
  @moduledoc """
  Read-only situation display for a big TV in the command post: units with
  their state, open incidents and a map showing which unit is where.

  There is no GPS. A unit is shown at its assigned incident, or at its
  firehouse while it is available.
  """
  use EmergencyResponseWeb, :live_view

  import EmergencyResponseWeb.BoardComponents, only: [stat: 1, report_badge: 1]

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.{Member, Team}
  alias EmergencyResponseWeb.{BoardData, Labels, MapConfig}

  @max_alerts 3

  @impl true
  def mount(_params, _session, socket) do
    connect_params = if connected?(socket), do: get_connect_params(socket) || %{}, else: %{}

    if connected?(socket) do
      Operations.subscribe()
      :timer.send_interval(30_000, :tick)
    end

    {:ok,
     socket
     |> assign(page_title: gettext("Big screen"), tz_offset: tz_offset(connect_params))
     |> load()}
  end

  @impl true
  def handle_info({Operations, {:changed, _meta}}, socket), do: {:noreply, load(socket)}
  def handle_info(:tick, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("map_ready", _params, socket), do: {:reply, socket.assigns.map, socket}

  defp load(socket) do
    settings = Operations.get_settings()
    incidents = Operations.list_incidents(:active)
    teams = Operations.list_teams()
    stations = Operations.list_stations()
    alerts = alerts(teams)

    map = %{
      config: MapConfig.build(settings),
      incidents: incident_markers(incidents),
      stations: station_markers(stations, teams)
    }

    socket
    |> assign(
      settings: settings,
      announcements: Enum.filter(Operations.active_announcements(), & &1.on_screen),
      stats: Operations.stats(),
      team_groups: BoardData.team_groups(stations, teams),
      reports: Operations.latest_reports(),
      incident_count: length(incidents),
      alerts: Enum.take(alerts, @max_alerts),
      more_alerts: max(length(alerts) - @max_alerts, 0),
      map: map,
      now: DateTime.utc_now()
    )
    |> stream(:incidents, incidents, reset: true)
    |> push_event("screen:map", map)
  end

  # Feedback from crews nobody at the command post has acknowledged yet,
  # requests for support first, then the oldest.
  defp alerts(teams) do
    for(team <- teams, f <- team.feedbacks, do: {team, f})
    |> Enum.sort_by(fn {_team, f} -> {f.kind != "support", f.id} end)
  end

  defp incident_markers(incidents) do
    teams = Map.new(incidents, &{&1.id, Enum.map(&1.teams, fn t -> unit(t) end)})

    for marker <- BoardData.incident_markers(incidents),
        do: %{marker | teams: Map.fetch!(teams, marker.id)}
  end

  defp station_markers(stations, teams) do
    for marker <- BoardData.station_markers(stations) do
      here = for t <- teams, t.station_id == marker.id and t.status == "available", do: unit(t)
      Map.put(marker, :teams, here)
    end
  end

  defp unit(%Team{} = team),
    do: %{name: team.name, color: Labels.team_status_color(team.status)}

  defp tz_offset(%{"tz_offset" => o}) when is_integer(o) and o in -840..840, do: o
  defp tz_offset(_), do: 0
end
