defmodule EmergencyResponseWeb.PrintLive do
  @moduledoc """
  The situation on paper, to carry on by hand if the computer fails: open
  incidents, units with their crews, and empty rows. Stays current until printed.
  """
  use EmergencyResponseWeb, :live_view

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.{Member, Team}
  alias EmergencyResponseWeb.{BoardData, Labels}

  @blank_rows 6

  @impl true
  def mount(_params, _session, socket) do
    connect_params = if connected?(socket), do: get_connect_params(socket) || %{}, else: %{}

    if connected?(socket) do
      Operations.subscribe()
      :timer.send_interval(30_000, :tick)
    end

    {:ok,
     socket
     |> assign(
       page_title: gettext("Print situation"),
       board_name: EmergencyResponse.Boards.current_name(),
       tz_offset: tz_offset(connect_params),
       blank_rows: @blank_rows
     )
     |> load()}
  end

  @impl true
  def handle_info({Operations, {:changed, _meta}}, socket), do: {:noreply, load(socket)}
  def handle_info(:tick, socket), do: {:noreply, load(socket)}

  defp load(socket) do
    assign(socket,
      settings: Operations.get_settings(),
      stats: Operations.stats(),
      incidents: Operations.list_incidents(:active),
      team_groups: BoardData.team_groups(Operations.list_stations(), Operations.list_teams()),
      now: DateTime.utc_now()
    )
  end

  # The names if known, else the number of people.
  defp crew(%Team{crew: [_ | _] = crew, leader_id: leader_id}) do
    Enum.map_join(crew, ", ", fn m ->
      if m.id == leader_id,
        do: "#{Member.display_name(m)} (#{gettext("Leader")})",
        else: Member.display_name(m)
    end)
  end

  defp crew(%Team{} = team) do
    case Team.strength(team) do
      0 -> ""
      n -> "#{n} AdF"
    end
  end

  defp tz_offset(%{"tz_offset" => o}) when is_integer(o) and o in -840..840, do: o
  defp tz_offset(_), do: 0
end
