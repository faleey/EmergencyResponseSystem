defmodule EmergencyResponseWeb.ScreenLive do
  @moduledoc """
  Read-only situation display for a big TV in the command post: units with
  their state, open incidents and a map showing which unit is where.

  There is no GPS. A unit is shown at its assigned incident, or at its
  firehouse while it is available.
  """
  use EmergencyResponseWeb, :live_view

  import EmergencyResponseWeb.BoardComponents, only: [priority_mark: 1, stat: 1]

  alias EmergencyResponse.Operations.{Member, Snapshot, Team}
  alias EmergencyResponseWeb.{BoardData, Labels, MapConfig}

  @max_alerts 3

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Snapshot.subscribe()
      :timer.send_interval(30_000, :tick)
    end

    {:ok,
     socket
     |> assign(page_title: gettext("Big screen"))
     |> display(Snapshot.load())}
  end

  @impl true
  def handle_info({Snapshot, snapshot}, socket) do
    if Snapshot.newer?(snapshot, socket.assigns.snapshot),
      do: {:noreply, display(socket, snapshot)},
      else: {:noreply, socket}
  end

  def handle_info(:tick, socket), do: {:noreply, display(socket, socket.assigns.snapshot)}

  @impl true
  def handle_event("map_ready", _params, socket), do: {:reply, socket.assigns.map, socket}

  defp display(socket, snapshot) do
    %{settings: settings, teams: teams, stations: stations} = snapshot
    incidents = Snapshot.incidents(snapshot, :active)
    alerts = alerts(teams)

    map = %{
      config: MapConfig.build(settings),
      incidents: incident_markers(incidents),
      stations: station_markers(stations, teams)
    }

    socket
    |> assign(
      snapshot: snapshot,
      settings: settings,
      announcements: Enum.filter(snapshot.announcements, & &1.on_screen),
      stats: snapshot.stats,
      team_groups: BoardData.team_groups(stations, teams),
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
end
