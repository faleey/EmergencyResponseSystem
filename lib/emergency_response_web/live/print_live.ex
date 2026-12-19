defmodule EmergencyResponseWeb.PrintLive do
  @moduledoc """
  The situation on paper, to carry on by hand if the computer fails: open
  incidents, units with their crews, and empty rows. Stays current until printed.
  """
  use EmergencyResponseWeb, :live_view

  alias EmergencyResponse.Operations.{Member, Snapshot, Team}
  alias EmergencyResponseWeb.{BoardData, Labels}

  @blank_rows 6

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Snapshot.subscribe()
      :timer.send_interval(30_000, :tick)
    end

    {:ok,
     socket
     |> assign(
       page_title: gettext("Print situation"),
       board_name: EmergencyResponse.Boards.current_name(),
       blank_rows: @blank_rows
     )
     |> display(Snapshot.load())}
  end

  @impl true
  def handle_info({Snapshot, snapshot}, socket) do
    if Snapshot.newer?(snapshot, socket.assigns.snapshot),
      do: {:noreply, display(socket, snapshot)},
      else: {:noreply, socket}
  end

  def handle_info(:tick, socket), do: {:noreply, display(socket, socket.assigns.snapshot)}

  defp display(socket, snapshot) do
    assign(socket,
      snapshot: snapshot,
      settings: snapshot.settings,
      stats: snapshot.stats,
      incidents: Snapshot.incidents(snapshot, :active),
      team_groups: BoardData.team_groups(snapshot.stations, snapshot.teams),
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
end
