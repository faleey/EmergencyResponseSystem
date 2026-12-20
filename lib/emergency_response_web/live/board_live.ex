defmodule EmergencyResponseWeb.BoardLive do
  @moduledoc """
  The live operations board: teams, incidents, map and journal on one screen.
  After every change made by anyone, the board's new state arrives as an
  `EmergencyResponse.Operations.Snapshot`, so all connected devices show the same
  picture without each of them loading it.

  The dialogs live in `EmergencyResponseWeb.BoardLive.*Dialog`. Each one opens
  itself (`open/3`), follows changes by others (`refresh/1`), handles its own
  events and renders its templates.
  """
  use EmergencyResponseWeb, :live_view

  import EmergencyResponseWeb.BoardComponents
  import EmergencyResponseWeb.BoardLive.Helpers

  alias EmergencyResponse.{
    Accounts,
    Backup,
    Boards,
    Messaging,
    OfflineMap,
    Operations,
    Standby
  }

  alias EmergencyResponse.Operations.{Incident, Snapshot}
  alias EmergencyResponseWeb.{BoardData, Labels, LiveHooks, MapConfig}

  alias EmergencyResponseWeb.BoardLive.{
    IncidentDialog,
    MessageDialog,
    SettingsDialog,
    StationDialog,
    TeamDialog,
    TypeDialog
  }

  @filters ~w(active done all)
  @tabs ~w(teams incidents map journal)

  @incident_events ~w(validate_incident save_incident delete_incident geocode pick_location clear_location toggle_more)
  @team_events ~w(validate_team save_team delete_team toggle_crew choose_leader recover_crew save_crew)
  @message_events ~w(send_message end_announcement)
  @station_events ~w(validate_station save_station delete_station clear_station_location)
  @type_events ~w(validate_type save_type)
  @settings_events ~w(validate_settings save_settings use_map_view reset_event fetch_standby take_over_standby
                      offline_map_plan offline_map_download offline_map_cancel offline_map_delete)

  ## Lifecycle

  @impl true
  def mount(_params, _session, socket) do
    connect_params = LiveHooks.connect_params(socket)

    if connected?(socket) do
      Operations.subscribe()
      Snapshot.subscribe()
      if OfflineMap.enabled?(), do: OfflineMap.subscribe()
      :timer.send_interval(30_000, :tick)
    end

    actor =
      LiveHooks.actor(
        socket,
        connect_params |> Map.get("user_name", "") |> to_string() |> clean_name()
      )

    socket =
      socket
      |> assign(
        actor: actor,
        board_name: Boards.current_name(),
        # A login has its name; a laptop's device is asked for one.
        ask_name: connected?(socket) and actor == "" and socket.assigns.account == nil,
        name_form: to_form(%{"name" => actor}, as: :user),
        filter: "active",
        tab: "incidents",
        open_team_id: nil,
        compact: connect_params["compact"] == true,
        open_incident_id: nil,
        conflicts: [],
        more: false,
        editing: nil,
        form: nil,
        standby: nil,
        offline_map: nil,
        offline_plan: nil,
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
        journal_newest_id: nil,
        journal_oldest_id: nil,
        journal_older?: false,
        journal_extended?: false,
        note_form: to_form(Operations.change_note())
      )
      |> display(Snapshot.load())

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

  defp dialog(action) when action in [:new_station, :edit_station], do: StationDialog
  defp dialog(action) when action in [:new_type, :edit_type], do: TypeDialog
  defp dialog(:settings), do: SettingsDialog

  defp refresh_dialog(%{assigns: %{live_action: :index}} = socket), do: socket
  defp refresh_dialog(socket), do: dialog(socket.assigns.live_action).refresh(socket)

  ## Live updates

  @impl true
  def handle_info({Snapshot, snapshot}, socket) do
    if Snapshot.newer?(snapshot, socket.assigns.snapshot),
      do: {:noreply, display(socket, snapshot)},
      else: {:noreply, socket}
  end

  # The whole board was replaced by the server's copy (EmergencyResponse.Standby): the
  # journal shown cannot be continued, so the page starts again.
  def handle_info({Operations, {:changed, %{replaced: true}}}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/")}

  # Sent right after the snapshot of the same change.
  def handle_info({Operations, {:changed, meta}}, socket) do
    {:noreply, socket |> refresh_dialog() |> notify_new_incident(meta)}
  end

  # The download of the map for the time without internet goes on or has ended. Once
  # there are tiles on the laptop or none any more, the map is told where to get them.
  def handle_info({OfflineMap, status}, socket) do
    before = socket.assigns.offline_map
    socket = assign(socket, offline_map: status)

    if before == nil or before.state != status.state,
      do: {:noreply, display(socket)},
      else: {:noreply, socket}
  end

  # For the times shown ("5 min ago") and the state of the backups.
  def handle_info(:tick, socket), do: {:noreply, display(socket)}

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
    {:noreply, socket |> assign(filter: filter) |> display()}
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
     |> display()}
  end

  def handle_event("toggle_incident", %{"id" => id}, socket) do
    id = parse_int(id)

    {:noreply,
     socket
     |> update(:open_incident_id, &if(&1 == id, do: nil, else: id))
     |> display()}
  end

  def handle_event("team_status", %{"id" => id, "status" => status}, socket) do
    with_team(socket, id, &Operations.set_team_status(&1, status, socket.assigns.actor))
  end

  def handle_event("acknowledge", %{"id" => id}, socket) do
    # Already acknowledged on another device or deleted: nothing left to do.
    _ = Messaging.acknowledge_feedback(parse_int(id), socket.assigns.actor)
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

  # Asked for by somebody, not after every change: the one query a page makes itself.
  def handle_event("older_journal", _params, socket) do
    case socket.assigns.journal_oldest_id do
      nil ->
        {:noreply, socket}

      oldest ->
        {entries, older?} =
          Operations.journal_page(before: oldest, limit: Snapshot.journal_limit())

        {:noreply,
         socket
         |> stream(:journal, entries, at: -1)
         |> assign(
           journal_oldest_id: oldest_id(entries) || oldest,
           journal_older?: older?,
           journal_extended?: true
         )}
    end
  end

  ## User name

  # With a login, the name is the login's.
  def handle_event(event, _params, %{assigns: %{account: %Accounts.Account{}}} = socket)
      when event in ~w(edit_name save_name),
      do: {:noreply, socket}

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

  def handle_event(event, params, socket) when event in @station_events,
    do: StationDialog.handle_event(event, params, socket)

  def handle_event(event, params, socket) when event in @type_events,
    do: TypeDialog.handle_event(event, params, socket)

  def handle_event(event, params, socket) when event in @settings_events,
    do: SettingsDialog.handle_event(event, params, socket)

  @impl true
  def handle_async(:geocode, result, socket),
    do: IncidentDialog.handle_async(:geocode, result, socket)

  ## Helpers

  # Shows the snapshot again, e.g. after the filter changed.
  defp display(socket), do: display(socket, socket.assigns.snapshot)

  defp display(socket, snapshot) do
    %{settings: settings, teams: teams, stations: stations} = snapshot
    incidents = Snapshot.incidents(snapshot, String.to_existing_atom(socket.assigns.filter))

    socket
    |> assign(
      snapshot: snapshot,
      settings: settings,
      map_config: MapConfig.build(settings),
      markers: BoardData.incident_markers(incidents),
      stats: snapshot.stats,
      teams: teams,
      teams_empty?: teams == [],
      stations: stations,
      announcements: snapshot.announcements,
      present_members: snapshot.present_members,
      unconfirmed_member_ids: snapshot.unconfirmed_member_ids,
      incident_types: snapshot.incident_types,
      team_groups: BoardData.team_groups(stations, teams),
      station_markers: BoardData.station_markers(stations),
      incidents_empty?: incidents == [],
      active_incidents: Snapshot.incidents(snapshot, :active),
      backup: Backup.status(),
      # On a laptop that could not take over the server's state, see Standby.
      standby_outdated?: Standby.status().error == :other_version,
      pending_phones: snapshot.pending_phones,
      now: DateTime.utc_now()
    )
    |> stream(:incidents, incidents, reset: true)
    |> stream_journal(snapshot)
    |> then(&push_event(&1, "map:data", map_payload(&1.assigns)))
  end

  # Journal entries are only added (or all deleted by "Reset board"), so only the new
  # ones are sent: with a full journal, sending all of them after every change was most
  # of the work and the data of a board page.
  #
  # The page shows as many as the snapshot has. Once somebody has loaded older ones
  # ("older_journal"), these stay below, and new ones no longer push any out.
  defp stream_journal(socket, %{journal: entries, journal_older?: older?}) do
    shown = socket.assigns.journal_newest_id

    if shown != nil and Enum.any?(entries, &(&1.id == shown)) do
      new = entries |> Enum.take_while(&(&1.id > shown)) |> Enum.reverse()

      if socket.assigns.journal_extended? do
        socket
        |> stream(:journal, new, at: 0)
        |> assign(journal_newest_id: newest_id(entries))
      else
        # The limit counts all children of the list, also the line "The journal is
        # empty": without the one more, the oldest entry of the snapshot would go, and
        # be missing between these and the older ones loaded later.
        socket
        |> stream(:journal, new, at: 0, limit: length(entries) + 1)
        |> assign(
          journal_newest_id: newest_id(entries),
          journal_oldest_id: oldest_id(entries),
          journal_older?: older?
        )
      end
    else
      socket
      |> stream(:journal, entries, reset: true)
      |> assign(
        journal_newest_id: newest_id(entries),
        journal_oldest_id: oldest_id(entries),
        journal_older?: older?,
        journal_extended?: false
      )
    end
  end

  defp newest_id([%{id: id} | _]), do: id
  defp newest_id([]), do: nil

  defp oldest_id([]), do: nil
  defp oldest_id(entries), do: List.last(entries).id

  defp map_payload(assigns) do
    %{
      config: assigns.map_config,
      markers: assigns.markers,
      stations: assigns.station_markers,
      labels: map_labels()
    }
  end

  defp map_labels do
    %{
      open: gettext("Open incident"),
      teams: gettext("Teams"),
      station: gettext("Firehouse"),
      incidents: gettext("Incidents"),
      show_all: gettext("Show all incidents")
    }
  end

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

  # Exposed to the template.
  defp map_enabled?(assigns), do: assigns.settings.map_enabled
end
