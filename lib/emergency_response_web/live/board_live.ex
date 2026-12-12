defmodule EmergencyResponseWeb.BoardLive do
  @moduledoc """
  The live operations board: teams, incidents, map and journal on one screen.
  Every change made by anyone is broadcast by `EmergencyResponse.Operations`
  and reloaded here, so all connected devices show the same picture.

  The dialogs live in `EmergencyResponseWeb.BoardLive.*Dialog`. Each one opens
  itself (`open/3`), follows changes by others (`refresh/1`), handles its own
  events and renders its templates.
  """
  use EmergencyResponseWeb, :live_view

  import EmergencyResponseWeb.BoardComponents
  import EmergencyResponseWeb.BoardLive.Helpers

  alias EmergencyResponse.{Backup, Boards, Operations}
  alias EmergencyResponse.Operations.Incident
  alias EmergencyResponseWeb.{BoardData, Labels, MapConfig}

  alias EmergencyResponseWeb.BoardLive.{
    IncidentDialog,
    MessageDialog,
    SettingsDialog,
    TeamDialog
  }

  @filters ~w(active done all)
  @tabs ~w(teams incidents map journal)

  @incident_events ~w(validate_incident save_incident delete_incident geocode pick_location clear_location toggle_more)
  @team_events ~w(validate_team save_team delete_team toggle_crew choose_leader save_crew)
  @message_events ~w(send_message end_announcement)
  @settings_events ~w(validate_station save_station delete_station clear_station_location validate_type save_type validate_settings save_settings use_map_view reset_event)

  ## Lifecycle

  @impl true
  def mount(_params, _session, socket) do
    connect_params = if connected?(socket), do: get_connect_params(socket) || %{}, else: %{}

    if connected?(socket) do
      Operations.subscribe()
      :timer.send_interval(30_000, :tick)
    end

    actor = connect_params |> Map.get("user_name", "") |> to_string() |> clean_name()

    socket =
      socket
      |> assign(
        actor: actor,
        board_name: Boards.current_name(),
        ask_name: connected?(socket) and actor == "",
        name_form: to_form(%{"name" => actor}, as: :user),
        tz_offset: tz_offset(connect_params),
        filter: "active",
        tab: "incidents",
        open_team_id: nil,
        compact: connect_params["compact"] == true,
        open_incident_id: nil,
        conflicts: [],
        more: false,
        editing: nil,
        form: nil,
        initial_team_ids: [],
        selected_team_ids: [],
        incident_journal: [],
        geo_results: [],
        geo_status: nil,
        map_view: nil,
        crew_ids: [],
        leader_id: nil,
        crew_candidates: [],
        thread: [],
        message_form_no: 0,
        note_form: to_form(Operations.change_note())
      )
      |> load_board()

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    assign(socket, editing: nil, form: nil, page_title: page_title(socket.assigns))
  end

  defp apply_action(socket, action, params), do: dialog(action).open(socket, action, params)

  defp dialog(action) when action in [:new_incident, :edit_incident], do: IncidentDialog
  defp dialog(action) when action in [:new_team, :edit_team, :crew], do: TeamDialog

  defp dialog(action) when action in [:messages, :member_messages, :announcements],
    do: MessageDialog

  defp dialog(_settings), do: SettingsDialog

  defp refresh_dialog(%{assigns: %{live_action: :index}} = socket), do: socket
  defp refresh_dialog(socket), do: dialog(socket.assigns.live_action).refresh(socket)

  ## Live updates

  @impl true
  def handle_info({Operations, {:changed, meta}}, socket) do
    socket =
      socket
      |> load_board()
      |> refresh_dialog()
      |> notify_new_incident(meta)

    {:noreply, socket}
  end

  def handle_info(:tick, socket) do
    {:noreply, load_board(socket)}
  end

  defp notify_new_incident(socket, %{new_incident: %Incident{} = incident, actor: actor}) do
    if actor != socket.assigns.actor do
      socket
      |> put_flash(
        :info,
        gettext("New incident #%{number}: %{title}",
          number: incident.number,
          title: Labels.incident_label(incident)
        )
      )
      |> push_event("alert", %{priority: incident.priority})
    else
      socket
    end
  end

  defp notify_new_incident(socket, %{feedback: %{team: team, kind: kind, note: note}}) do
    level = if kind == "support", do: :error, else: :info

    socket
    |> put_flash(level, "#{team} – #{Labels.feedback_text(kind, note)}")
    |> push_event("alert", %{priority: if(kind == "support", do: 1, else: 2)})
  end

  defp notify_new_incident(socket, _meta), do: socket

  ## Board events

  @impl true
  def handle_event("filter", %{"filter" => filter}, socket) when filter in @filters do
    {:noreply, socket |> assign(filter: filter) |> load_board()}
  end

  def handle_event("tab", %{"tab" => tab}, socket) when tab in @tabs do
    {:noreply, assign(socket, tab: tab)}
  end

  # One at a time, so the list stays short.
  def handle_event("toggle_team", %{"id" => id}, socket) do
    id = parse_int(id)
    {:noreply, update(socket, :open_team_id, &if(&1 == id, do: nil, else: id))}
  end

  # The incidents are streamed, so changing how they look means sending them again.
  def handle_event("toggle_compact", _params, socket) do
    compact = not socket.assigns.compact

    {:noreply,
     socket
     |> assign(compact: compact, open_incident_id: nil)
     |> push_event("store-compact", %{compact: compact})
     |> load_board()}
  end

  def handle_event("toggle_incident", %{"id" => id}, socket) do
    id = parse_int(id)

    {:noreply,
     socket
     |> update(:open_incident_id, &if(&1 == id, do: nil, else: id))
     |> load_board()}
  end

  def handle_event("team_status", %{"id" => id, "status" => status}, socket) do
    with_team(socket, id, &Operations.set_team_status(&1, status, socket.assigns.actor))
  end

  def handle_event("acknowledge", %{"id" => id}, socket) do
    # Already acknowledged on another device or deleted: nothing left to do.
    _ = Operations.acknowledge_feedback(parse_int(id), socket.assigns.actor)
    {:noreply, socket}
  end

  def handle_event("release_team", %{"id" => id}, socket) do
    with_team(socket, id, &Operations.assign_team(&1, nil, socket.assigns.actor))
  end

  def handle_event("assign_team", %{"team_id" => ""}, socket), do: {:noreply, socket}

  def handle_event("assign_team", %{"team_id" => team_id, "incident_id" => incident_id}, socket) do
    with_team(
      socket,
      team_id,
      &Operations.assign_team(&1, parse_int(incident_id), socket.assigns.actor)
    )
  end

  def handle_event("incident_status", %{"id" => id, "status" => status}, socket) do
    case id |> parse_int() |> Operations.get_incident() do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("This incident no longer exists."))}

      incident ->
        result(socket, Operations.set_incident_status(incident, status, socket.assigns.actor))
    end
  end

  def handle_event("locate", %{"id" => id}, socket) do
    {:noreply, socket |> assign(tab: "map") |> push_event("map:focus", %{id: parse_int(id)})}
  end

  ## Map hook events

  def handle_event("map_ready", _params, socket) do
    {:reply, map_payload(socket.assigns), socket}
  end

  def handle_event("map_moved", %{"lat" => lat, "lon" => lon, "zoom" => zoom}, socket) do
    {:noreply, assign(socket, map_view: %{lat: lat, lon: lon, zoom: zoom})}
  end

  def handle_event("open_incident", %{"id" => id}, socket) do
    {:noreply, push_patch(socket, to: ~p"/incidents/#{parse_int(id)}")}
  end

  ## Journal

  def handle_event("save_note", %{"journal_entry" => params}, socket) do
    case Operations.add_note(params, socket.assigns.actor) do
      {:ok, _} -> {:noreply, assign(socket, note_form: to_form(Operations.change_note()))}
      {:error, changeset} -> {:noreply, assign(socket, note_form: to_form(changeset))}
    end
  end

  ## User name

  def handle_event("edit_name", _params, socket) do
    {:noreply,
     assign(socket,
       ask_name: true,
       name_form: to_form(%{"name" => socket.assigns.actor}, as: :user)
     )}
  end

  def handle_event("cancel_name", _params, socket) do
    {:noreply, assign(socket, ask_name: false)}
  end

  def handle_event("save_name", %{"user" => %{"name" => name}}, socket) do
    case clean_name(name) do
      "" ->
        {:noreply, socket}

      name ->
        {:noreply,
         socket
         |> assign(actor: name, ask_name: false)
         |> push_event("store-name", %{name: name})}
    end
  end

  ## Dialog events

  def handle_event("use_theirs", params, socket) do
    case socket.assigns.live_action do
      :index -> {:noreply, socket}
      action -> dialog(action).handle_event("use_theirs", params, socket)
    end
  end

  def handle_event(event, params, socket) when event in @incident_events,
    do: IncidentDialog.handle_event(event, params, socket)

  def handle_event(event, params, socket) when event in @team_events,
    do: TeamDialog.handle_event(event, params, socket)

  def handle_event(event, params, socket) when event in @message_events,
    do: MessageDialog.handle_event(event, params, socket)

  def handle_event(event, params, socket) when event in @settings_events,
    do: SettingsDialog.handle_event(event, params, socket)

  @impl true
  def handle_async(:geocode, result, socket),
    do: IncidentDialog.handle_async(:geocode, result, socket)

  ## Helpers

  defp load_board(socket) do
    settings = Operations.get_settings()
    incidents = Operations.list_incidents(String.to_existing_atom(socket.assigns.filter))
    teams = Operations.list_teams()
    stations = Operations.list_stations()
    map_config = MapConfig.build(settings)
    markers = BoardData.incident_markers(incidents)

    socket
    |> assign(
      settings: settings,
      map_config: map_config,
      markers: markers,
      stats: Operations.stats(),
      teams: teams,
      teams_empty?: teams == [],
      stations: stations,
      announcements: Operations.active_announcements(),
      reachable_members: Operations.reachable_members(settings),
      unconfirmed_member_ids: Operations.unconfirmed_member_ids(),
      incident_types: Operations.list_incident_types(),
      team_groups: BoardData.team_groups(stations, teams),
      station_markers: BoardData.station_markers(stations),
      reports: Operations.latest_reports(),
      incidents_empty?: incidents == [],
      active_incidents: Operations.list_incidents(:active),
      backup: Backup.status(),
      pending_phones: Operations.count_pending_phones(),
      now: DateTime.utc_now()
    )
    |> stream(:incidents, incidents, reset: true)
    |> stream(:journal, Operations.list_journal(limit: 200), reset: true)
    |> then(&push_event(&1, "map:data", map_payload(&1.assigns)))
  end

  defp map_payload(assigns) do
    %{
      config: assigns.map_config,
      markers: assigns.markers,
      stations: assigns.station_markers,
      labels: map_labels()
    }
  end

  defp map_labels,
    do: %{open: gettext("Open"), teams: gettext("Teams"), station: gettext("Firehouse")}

  defp with_team(socket, id, fun) do
    case id |> parse_int() |> Operations.get_team() do
      nil -> {:noreply, put_flash(socket, :error, gettext("This team no longer exists."))}
      team -> result(socket, fun.(team))
    end
  end

  defp result(socket, {:ok, _}), do: {:noreply, socket}

  defp result(socket, {:error, reason}),
    do: {:noreply, put_flash(socket, :error, error_message(reason))}

  defp page_title(assigns) do
    case assigns.settings.event_name do
      "" -> gettext("Operations board")
      name -> name
    end
  end

  defp clean_name(name), do: name |> String.trim() |> String.slice(0, 60)

  defp tz_offset(%{"tz_offset" => offset}) when is_integer(offset) and offset in -840..840,
    do: offset

  defp tz_offset(_), do: 0

  # Exposed to the template.
  defp map_enabled?(assigns), do: assigns.settings.map_enabled
end
