defmodule EmergencyResponseWeb.BoardData do
  @moduledoc "Prepares operations data for display; shared by the board and the big screen."

  alias EmergencyResponse.Operations.{Incident, Station}
  alias EmergencyResponseWeb.Labels

  @doc "Teams grouped by their station (stations in order, then teams without one)."
  def team_groups(stations, teams) do
    groups =
      for station <- stations, do: {station, Enum.filter(teams, &(&1.station_id == station.id))}

    case Enum.filter(teams, &is_nil(&1.station_id)) do
      [] -> groups
      unassigned -> groups ++ [{nil, unassigned}]
    end
  end

  def station_markers(stations) do
    for %Station{lat: lat, lon: lon} = s <- stations, lat != nil and lon != nil do
      %{id: s.id, name: s.name, short: s.short, lat: lat, lon: lon}
    end
  end

  @doc "Incidents with a position, in the given order: the map expects the most urgent first."
  def incident_markers(incidents) do
    for %Incident{lat: lat, lon: lon} = i <- incidents, lat != nil and lon != nil do
      %{
        id: i.id,
        number: i.number,
        lat: lat,
        lon: lon,
        title: Labels.incident_label(i),
        icon: Labels.type_icon(i.type),
        type: "#{Labels.type_icon(i.type)} #{Labels.incident_type(i.type)}",
        address: i.address,
        status: Labels.incident_status(i.status),
        done: i.status == "done",
        color: if(i.status == "done", do: "#71717a", else: Labels.priority_color(i.priority)),
        teams: Enum.map(i.teams, & &1.name)
      }
    end
  end
end
