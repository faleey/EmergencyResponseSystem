defmodule EmergencyResponse.Operations do
  @moduledoc """
  Coordination of incidents (Schadenplätze), teams and the operations journal.

  All writes run in a transaction, write their journal entries in the same
  transaction and broadcast `{EmergencyResponse.Operations, {:changed, meta}}`
  on the PubSub topic of the current board once committed, so every connected
  LiveView updates live.

  Built-in rules (kept here, not in the UI):

    * Assigning a team that is available/out of service/on break alerts it.
    * Releasing a team without giving a status makes it available again.
    * Setting a team to available or out of service releases it.
    * The first team assigned to an open incident marks it as assigned;
      a team reporting "on site" marks it as in progress.
    * If the last team leaves an incident that is merely "assigned",
      the incident goes back to open.
    * Closing an incident releases all its teams as available. Teams cannot be
      assigned to a closed incident (`{:error, :incident_closed}`).
    * Incident numbers are used once per event, also after deleting an incident.
  """

  import Ecto.Query, warn: false

  alias EmergencyResponse.{Backup, Boards, Repo}

  alias EmergencyResponse.Operations.{
    Incident,
    IncidentType,
    IncidentTypes,
    JournalEntry,
    Member,
    Message,
    MessageReceipt,
    Phone,
    Settings,
    Station,
    StationReport,
    Team,
    TeamFeedback
  }

  @pubsub EmergencyResponse.PubSub

  @max_pending_phones 100

  ## PubSub

  def subscribe, do: Phoenix.PubSub.subscribe(@pubsub, topic())

  defp topic, do: "operations:#{Boards.current()}"

  defp broadcast(result, actor, extra \\ %{})

  defp broadcast({:ok, _} = result, actor, extra) do
    Phoenix.PubSub.broadcast(
      @pubsub,
      topic(),
      {__MODULE__, {:changed, Map.put(extra, :actor, actor)}}
    )

    result
  end

  defp broadcast(error, _actor, _extra), do: error

  ## Queries

  @doc "Incidents for the board. `filter` is :active, :done or :all."
  def list_incidents(filter \\ :active) do
    Incident
    |> filter_incidents(filter)
    |> order_by([i], asc: fragment("CASE WHEN ? = 'done' THEN 1 ELSE 0 END", i.status))
    # Unknown (0) may turn out to be urgent, so it comes right after high.
    |> order_by([i],
      asc: fragment("CASE ? WHEN 1 THEN 1 WHEN 0 THEN 2 WHEN 2 THEN 3 ELSE 4 END", i.priority),
      asc: i.number
    )
    |> preload(teams: ^from(t in Team, order_by: [t.position, t.name]))
    |> Repo.all()
  end

  defp filter_incidents(query, :active), do: where(query, [i], i.status != "done")
  defp filter_incidents(query, :done), do: where(query, [i], i.status == "done")
  defp filter_incidents(query, _all), do: query

  def get_incident!(id) do
    Incident
    |> preload(teams: ^from(t in Team, order_by: [t.position, t.name]))
    |> Repo.get!(id)
  end

  @doc "Like get_incident!/1 but returns nil (e.g. when someone else deleted it)."
  def get_incident(id) when is_integer(id) do
    Incident
    |> preload(teams: ^from(t in Team, order_by: [t.position, t.name]))
    |> Repo.get(id)
  end

  def get_incident(_), do: nil

  def get_team(id) when is_integer(id), do: Team |> preload(^team_preloads()) |> Repo.get(id)
  def get_team(_), do: nil

  def list_teams do
    Team
    |> order_by([t], asc: t.position, asc: t.name)
    |> preload(^team_preloads())
    |> Repo.all()
  end

  def get_team!(id), do: Team |> preload(^team_preloads()) |> Repo.get!(id)

  defp team_preloads do
    [
      :incident,
      :station,
      :leader,
      crew: from(m in Member, order_by: [m.name]),
      # Only what nobody of the crew has confirmed yet.
      messages:
        from(m in Message,
          left_join: r in assoc(m, :receipts),
          where: is_nil(r.id),
          order_by: [desc: m.id]
        ),
      # Only what the command post has not acknowledged yet.
      feedbacks: from(f in TeamFeedback, where: is_nil(f.acknowledged_at), order_by: [desc: f.id])
    ]
  end

  @doc "Most recent journal entries first."
  def list_journal(opts \\ []) do
    limit = Keyword.get(opts, :limit, 300)

    JournalEntry
    |> then(fn q ->
      case Keyword.get(opts, :incident_id) do
        nil -> q
        id -> where(q, [j], j.incident_id == ^id)
      end
    end)
    |> order_by([j], desc: j.id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "The complete journal in chronological order (for export)."
  def all_journal, do: JournalEntry |> order_by([j], asc: j.id) |> Repo.all()

  @doc "Counts for the header bar."
  def stats do
    incidents =
      from(i in Incident, group_by: i.status, select: {i.status, count(i.id)})
      |> Repo.all()
      |> Map.new()

    urgent =
      Repo.one(
        from i in Incident, where: i.priority == 1 and i.status != "done", select: count(i.id)
      )

    teams =
      from(t in Team, group_by: t.status, select: {t.status, count(t.id)})
      |> Repo.all()
      |> Map.new()

    deployed_members =
      from(t in Team,
        where: t.status in ["alerted", "en_route", "on_site"],
        preload: [:crew]
      )
      |> Repo.all()
      |> Enum.map(&Team.strength/1)
      |> Enum.sum()

    present =
      from(m in Member,
        where: not is_nil(m.present_station_id),
        group_by: m.present_station_id,
        select: {m.present_station_id, count(m.id)}
      )
      |> Repo.all()
      |> Map.new()
      |> Map.merge(reported_present())

    %{
      open: Map.get(incidents, "open", 0),
      assigned: Map.get(incidents, "assigned", 0),
      in_progress: Map.get(incidents, "in_progress", 0),
      done: Map.get(incidents, "done", 0),
      urgent: urgent,
      teams_available: Map.get(teams, "available", 0),
      teams_deployed:
        Map.get(teams, "alerted", 0) + Map.get(teams, "en_route", 0) +
          Map.get(teams, "on_site", 0),
      teams_total: teams |> Map.values() |> Enum.sum(),
      deployed_members: deployed_members,
      present: present |> Map.values() |> Enum.sum(),
      present_by_station: present
    }
  end

  ## Settings

  def get_settings do
    Repo.one(from s in Settings, limit: 1) || Repo.insert!(%Settings{})
  end

  def change_settings(%Settings{} = settings, attrs \\ %{}),
    do: Settings.changeset(settings, attrs)

  def update_settings(%Settings{} = settings, attrs, actor) do
    settings
    |> Settings.changeset(attrs)
    |> Repo.update()
    |> case do
      {:ok, _} = ok -> broadcast(ok, actor, %{settings: true})
      error -> error
    end
  end

  ## Incidents

  def change_incident(%Incident{} = incident, attrs \\ %{}),
    do: Incident.changeset(incident, attrs)

  @doc "Creates an incident and assigns the given team ids to it."
  def create_incident(attrs, team_ids, actor) do
    Repo.transact(fn ->
      number = last_incident_number() + 1

      with {:ok, incident} <-
             %Incident{number: number} |> Incident.changeset(attrs) |> Repo.insert() do
        journal("incident_created", incident_params(incident), actor, incident_id: incident.id)
        sync_teams(incident, team_ids, actor)
        {:ok, get_incident!(incident.id)}
      end
    end)
    |> case do
      {:ok, incident} = ok -> broadcast(ok, actor, %{new_incident: incident})
      error -> error
    end
  end

  # The journal also knows the deleted ones. Their numbers have been used on the radio
  # and on paper and must not come to mean something else.
  defp last_incident_number do
    in_journal =
      from j in JournalEntry,
        where: j.event == "incident_created",
        select: max(fragment("json_extract(?, '$.number')", j.params))

    max(Repo.one(from i in Incident, select: max(i.number)) || 0, Repo.one(in_journal) || 0)
  end

  @doc """
  Updates an incident. `team_ids` is the complete list of teams that should be
  assigned afterwards, or `nil` to leave assignments untouched.

  `incident` is the state the user has been looking at. Only what differs from it is
  saved. If somebody else has changed the same field since, nothing is saved and
  `{:error, {:conflict, current_incident}}` is returned. The status is exempt, as it
  also changes by itself.
  """
  def update_incident(%Incident{} = incident, attrs, team_ids, actor) do
    Repo.transact(fn ->
      changeset = Incident.changeset(incident, attrs)
      current = get_incident(incident.id) || Repo.rollback(:not_found)

      cond do
        not changeset.valid? ->
          {:error, %{changeset | action: :update}}

        conflicting_fields(incident, current, changeset.changes) != [] ->
          {:error, {:conflict, current}}

        true ->
          {:ok, do_update_incident(current, changeset.changes, team_ids, actor)}
      end
    end)
    |> case do
      {:ok, _} = ok -> broadcast(ok, actor)
      error -> error
    end
  end

  @doc """
  Fields among `changes` (made to the incident or team `seen`) that somebody else has
  set to something different in the meantime.
  """
  def conflicting_fields(seen, current, changes) do
    for {field, value} <- changes,
        field != :status,
        Map.fetch!(current, field) not in [Map.fetch!(seen, field), value],
        do: field
  end

  defp do_update_incident(current, changes, team_ids, actor) do
    {new_status, changes} = Map.pop(changes, :status)
    changeset = Ecto.Changeset.change(current, changes)
    updated = Repo.update!(changeset)

    if updated.priority != current.priority do
      journal(
        "incident_priority",
        Map.merge(incident_params(updated), %{
          "from" => current.priority,
          "to" => updated.priority
        }),
        actor,
        incident_id: updated.id
      )
    end

    details =
      for {field, value} <- Map.delete(changeset.changes, :priority), into: %{} do
        {to_string(field), [Map.fetch!(current, field), value]}
      end

    if details != %{} do
      journal(
        "incident_updated",
        Map.put(incident_params(updated), "changes", details),
        actor,
        incident_id: updated.id
      )
    end

    updated = if new_status, do: do_incident_status(updated, new_status, actor), else: updated

    cond do
      is_nil(team_ids) -> :ok
      updated.status != "done" -> sync_teams(updated, team_ids, actor)
      team_ids -- Enum.map(current.teams, & &1.id) != [] -> Repo.rollback(:incident_closed)
      true -> :ok
    end

    get_incident!(updated.id)
  end

  def set_incident_status(%Incident{} = incident, status, actor) when is_binary(status) do
    if status in Incident.statuses() do
      Repo.transact(fn -> {:ok, do_incident_status(incident, status, actor)} end)
      |> broadcast(actor)
    else
      {:error, :invalid_status}
    end
  end

  def delete_incident(%Incident{} = incident, actor) do
    Repo.transact(fn ->
      for team <- Repo.all(from t in Team, where: t.incident_id == ^incident.id) do
        do_team_state(team, %{incident_id: nil, status: "available"}, actor)
      end

      journal("incident_deleted", incident_params(incident), actor, incident_id: incident.id)
      Repo.delete(incident)
    end)
    |> case do
      {:ok, _} = ok -> broadcast(ok, actor)
      error -> error
    end
  end

  defp do_incident_status(%Incident{status: status} = incident, status, _actor), do: incident

  defp do_incident_status(%Incident{} = incident, new_status, actor) do
    closed_at = if new_status == "done", do: DateTime.utc_now(:second)

    updated =
      incident
      |> Ecto.Changeset.change(status: new_status, closed_at: closed_at)
      |> Repo.update!()

    journal(
      "incident_status",
      Map.merge(incident_params(updated), %{"from" => incident.status, "to" => new_status}),
      actor,
      incident_id: updated.id
    )

    if new_status == "done" do
      for team <- Repo.all(from t in Team, where: t.incident_id == ^updated.id) do
        do_team_state(team, %{incident_id: nil, status: "available"}, actor)
      end
    end

    updated
  end

  defp sync_teams(_incident, nil, _actor), do: :ok

  defp sync_teams(%Incident{} = incident, team_ids, actor) do
    wanted = MapSet.new(team_ids)
    current = Repo.all(from t in Team, where: t.incident_id == ^incident.id)
    current_ids = MapSet.new(current, & &1.id)

    for team <- current, not MapSet.member?(wanted, team.id) do
      do_team_state(team, %{incident_id: nil}, actor)
    end

    for team <- Repo.all(from t in Team, where: t.id in ^MapSet.to_list(wanted)),
        not MapSet.member?(current_ids, team.id) do
      do_team_state(team, %{incident_id: incident.id}, actor)
    end

    :ok
  end

  ## Teams

  def change_team(%Team{} = team, attrs \\ %{}), do: Team.changeset(team, attrs)

  def create_team(attrs, actor) do
    Repo.transact(fn ->
      position = (Repo.one(from t in Team, select: max(t.position)) || 0) + 1

      with {:ok, team} <- %Team{position: position} |> Team.changeset(attrs) |> Repo.insert() do
        journal("team_created", %{"name" => team.name}, actor, team_id: team.id)
        {:ok, team}
      end
    end)
    |> case do
      {:ok, _} = ok -> broadcast(ok, actor)
      error -> error
    end
  end

  @doc """
  Updates master data and, if `state` contains `:status` and/or
  `:incident_id`, the team's status and assignment.

  `team` is the state the user has been looking at; changes by others since then are
  treated as in `update_incident/4`. Two people sending a team to different incidents
  is such a conflict.
  """
  def update_team(%Team{} = team, attrs, state, actor) do
    Repo.transact(fn ->
      changeset = Team.changeset(team, attrs)
      current = get_team(team.id) || Repo.rollback(:not_found)
      changes = Map.merge(changeset.changes, state)

      cond do
        not changeset.valid? ->
          {:error, %{changeset | action: :update}}

        conflicting_fields(team, current, changes) != [] ->
          {:error, {:conflict, current}}

        true ->
          updated = current |> Ecto.Changeset.change(changeset.changes) |> Repo.update!()
          {:ok, if(state == %{}, do: updated, else: do_team_state(updated, state, actor))}
      end
    end)
    |> case do
      {:ok, _} = ok -> broadcast(ok, actor)
      error -> error
    end
  end

  def set_team_status(%Team{} = team, status, actor) do
    if status in Team.statuses() do
      Repo.transact(fn -> {:ok, do_team_state(team, %{status: status}, actor)} end)
      |> broadcast(actor)
    else
      {:error, :invalid_status}
    end
  end

  @doc "Assigns a team to an incident id, or releases it with `nil`."
  def assign_team(%Team{} = team, incident_id, actor) do
    Repo.transact(fn -> {:ok, do_team_state(team, %{incident_id: incident_id}, actor)} end)
    |> broadcast(actor)
  end

  def delete_team(%Team{} = team, actor) do
    Repo.transact(fn ->
      # Released first, so that its incident does not stay "assigned" with nobody on it.
      team = Repo.get(Team, team.id) || Repo.rollback(:not_found)
      team = if team.incident_id, do: do_team_state(team, %{incident_id: nil}, actor), else: team

      journal("team_deleted", %{"name" => team.name}, actor, team_id: team.id)
      Repo.delete(team)
    end)
    |> case do
      {:ok, _} = ok -> broadcast(ok, actor)
      error -> error
    end
  end

  # Applies status/assignment changes to a team, including all the rules
  # in the moduledoc, and journals what happened. Must run inside a transaction.
  defp do_team_state(%Team{} = before, desired, actor) do
    desired = normalize_team_state(before, desired)

    incident =
      case Map.get(desired, :incident_id) do
        nil -> nil
        id -> Repo.get(Incident, id) || Repo.rollback(:incident_not_found)
      end

    if incident && incident.status == "done" && incident.id != before.incident_id,
      do: Repo.rollback(:incident_closed)

    team =
      case before |> Team.status_changeset(desired) |> Repo.update() do
        {:ok, team} -> team
        {:error, changeset} -> Repo.rollback(changeset)
      end

    if team.incident_id != before.incident_id do
      if before.incident_id, do: released_from(before.incident_id, team, actor)

      if incident do
        journal(
          "team_assigned",
          Map.put(incident_params(incident), "name", team.name),
          actor,
          incident_id: incident.id,
          team_id: team.id
        )

        if incident.status == "open", do: do_incident_status(incident, "assigned", actor)
      end
    end

    if team.status != before.status do
      journal(
        "team_status",
        %{"name" => team.name, "from" => before.status, "to" => team.status},
        actor,
        team_id: team.id,
        incident_id: team.incident_id
      )
    end

    if team.status == "on_site" && team.incident_id do
      current = Repo.get!(Incident, team.incident_id)

      if current.status in ["open", "assigned"] do
        do_incident_status(current, "in_progress", actor)
      end
    end

    team
  end

  defp released_from(incident_id, team, actor) do
    case Repo.get(Incident, incident_id) do
      nil ->
        :ok

      incident ->
        journal(
          "team_released",
          Map.put(incident_params(incident), "name", team.name),
          actor,
          incident_id: incident.id,
          team_id: team.id
        )

        remaining =
          Repo.one(from t in Team, where: t.incident_id == ^incident.id, select: count(t.id))

        if remaining == 0 and incident.status == "assigned" do
          do_incident_status(incident, "open", actor)
        end
    end
  end

  defp normalize_team_state(before, desired) do
    has_status? = Map.has_key?(desired, :status)
    has_incident? = Map.has_key?(desired, :incident_id)

    desired =
      if has_status? and not has_incident? and desired.status in ["available", "unavailable"] do
        Map.put(desired, :incident_id, nil)
      else
        desired
      end

    new_incident = Map.get(desired, :incident_id, before.incident_id)

    cond do
      has_status? ->
        desired

      new_incident != nil and new_incident != before.incident_id and
          before.status in ["available", "unavailable", "break"] ->
        Map.put(desired, :status, "alerted")

      new_incident == nil and before.incident_id != nil ->
        Map.put(desired, :status, "available")

      true ->
        desired
    end
  end

  ## Journal

  def change_note(attrs \\ %{}), do: JournalEntry.note_changeset(%JournalEntry{}, attrs)

  def add_note(attrs, actor) do
    %JournalEntry{event: "note", author: actor || ""}
    |> JournalEntry.note_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, _} = ok -> broadcast(ok, actor)
      error -> error
    end
  end

  @doc """
  Deletes all incidents and the journal, frees all teams and checks out
  everybody. Teams, stations and the personnel list stay.

  The state before is archived first (see `EmergencyResponse.Backup`). If that
  fails, nothing is deleted and `{:error, {:archive, reason}}` is returned.
  """
  def reset_event(actor) do
    case Backup.archive() do
      {:ok, _path} -> do_reset_event(actor)
      {:error, reason} -> {:error, {:archive, reason}}
    end
  end

  defp do_reset_event(actor) do
    Repo.transact(fn ->
      Repo.update_all(Team, set: [incident_id: nil, leader_id: nil, status: "available"])
      Repo.update_all(Member, set: [present_station_id: nil, checked_in_at: nil, team_id: nil])
      Repo.delete_all(TeamFeedback)
      Repo.delete_all(Message)
      Repo.delete_all(StationReport)
      # Approved phones stay connected for the next event.
      Repo.delete_all(from p in Phone, where: is_nil(p.approved_at))
      Repo.delete_all(JournalEntry)
      Repo.delete_all(Incident)
      journal("event_reset", %{}, actor)
      {:ok, :reset}
    end)
    |> broadcast(actor)
  end

  ## Stations

  def list_stations, do: Station |> order_by([s], asc: s.position, asc: s.name) |> Repo.all()

  def get_station(id) when is_integer(id), do: Repo.get(Station, id)
  def get_station(_), do: nil

  @doc "Finds the firehouse belonging to a scanned QR code."
  def get_station_by_join_token(token) when is_binary(token),
    do: Repo.get_by(Station, join_token: token)

  def get_station_by_join_token(_), do: nil

  @doc "Gives the firehouse a new self check-in link. The old QR code stops working."
  def renew_join_token(%Station{} = station, actor) do
    station
    |> Ecto.Changeset.change(join_token: Station.generate_join_token())
    |> Repo.update()
    |> broadcast(actor)
  end

  def change_station(%Station{} = station, attrs \\ %{}), do: Station.changeset(station, attrs)

  def create_station(attrs, actor) do
    position = (Repo.one(from s in Station, select: max(s.position)) || 0) + 1

    %Station{position: position}
    |> Station.changeset(attrs)
    |> Repo.insert()
    |> broadcast(actor)
  end

  def update_station(%Station{} = station, attrs, actor) do
    station |> Station.changeset(attrs) |> Repo.update() |> broadcast(actor)
  end

  def delete_station(%Station{} = station, actor) do
    station |> Repo.delete() |> broadcast(actor)
  end

  ## Incident types

  @doc "All incident types including hidden ones, in display order."
  def list_incident_types, do: IncidentTypes.all()

  def get_incident_type(id) when is_integer(id), do: Repo.get(IncidentType, id)
  def get_incident_type(_), do: nil

  def change_incident_type(%IncidentType{} = type, attrs \\ %{}),
    do: IncidentType.changeset(type, attrs)

  def save_incident_type(%IncidentType{} = type, attrs, actor) do
    with {:ok, _} = ok <- type |> IncidentType.changeset(attrs) |> Repo.insert_or_update() do
      IncidentTypes.refresh()
      broadcast(ok, actor)
    end
  end

  ## Reports between command posts

  @doc """
  True if the station has its own command post, i.e. its numbers reach this
  installation as reports. Without a configured home station none is remote.
  """
  def remote_station?(%Station{id: id}, %Settings{home_station_id: home}),
    do: home != nil and id != home

  @doc """
  Whether messages can reach the team's crew on their phones: not if it belongs to
  the other command post, unless somebody of the crew is checked in here.
  Expects the station and crew to be loaded.
  """
  def reachable?(%Team{} = team, %Settings{home_station_id: home} = settings) do
    is_nil(team.station) or not remote_station?(team.station, settings) or
      Enum.any?(team.crew, &(&1.present_station_id == home))
  end

  @doc "The latest received report per station: `%{station_id => report}`."
  def latest_reports do
    StationReport
    |> order_by([r], asc: r.reported_at, asc: r.id)
    |> Repo.all()
    |> Map.new(&{&1.station_id, &1})
  end

  def list_reports(%Station{id: id}, limit \\ 10) do
    StationReport
    |> where([r], r.station_id == ^id)
    |> order_by([r], desc: r.reported_at, desc: r.id)
    |> limit(^limit)
    |> Repo.all()
  end

  def change_report(attrs \\ %{}), do: StationReport.changeset(%StationReport{}, attrs)

  # At the other firehouses the reported number counts, not our check-in list.
  defp reported_present do
    home = get_settings().home_station_id

    for {station_id, report} <- latest_reports(),
        home != nil and station_id != home,
        into: %{},
        do: {station_id, report.present}
  end

  @doc """
  Records a report received from another command post and updates that
  station's units. `units` is a list of maps with `:team_id` (nil creates a new
  group), `:name`, `:status` and `:members`. Units of other stations are ignored.
  """
  def record_report(%Station{} = station, attrs, units, actor) do
    Repo.transact(fn ->
      with {:ok, report} <-
             %StationReport{station_id: station.id}
             |> StationReport.changeset(attrs)
             |> Repo.insert() do
        journal(
          "station_report",
          %{
            "station" => station.name,
            "present" => report.present,
            "free" => report.free,
            "available" => Enum.count(units, &(&1.status == "available")),
            "reporter" => report.reporter,
            "channel" => report.channel,
            "note" => report.note
          },
          actor
        )

        Enum.each(units, &apply_reported_unit(&1, station, actor))
        {:ok, report}
      end
    end)
    |> broadcast(actor)
  end

  defp apply_reported_unit(%{team_id: nil} = unit, station, actor) do
    position = (Repo.one(from t in Team, select: max(t.position)) || 0) + 1

    attrs = %{
      "name" => unit.name,
      "kind" => "group",
      "station_id" => station.id,
      "members" => unit.members
    }

    case %Team{position: position} |> Team.changeset(attrs) |> Repo.insert() do
      {:ok, team} ->
        journal("team_created", %{"name" => team.name}, actor, team_id: team.id)
        apply_reported_status(team, unit.status, actor)

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp apply_reported_unit(%{team_id: id} = unit, station, actor) do
    case Repo.get_by(Team, id: id, station_id: station.id) do
      nil ->
        :ok

      team ->
        case team |> Team.changeset(%{"members" => unit.members}) |> Repo.update() do
          {:ok, team} -> apply_reported_status(team, unit.status, actor)
          {:error, changeset} -> Repo.rollback(changeset)
        end
    end
  end

  defp apply_reported_status(%Team{status: status}, status, _actor), do: :ok

  defp apply_reported_status(team, status, actor),
    do: do_team_state(team, %{status: status}, actor)

  @doc "Notes in the journal that our own situation report was passed on."
  def log_report_sent(%Station{} = station, %{present: present, free: free}, actor) do
    Repo.transact(fn ->
      {:ok,
       journal(
         "report_sent",
         %{"station" => station.name, "present" => present, "free" => free},
         actor
       )}
    end)
    |> broadcast(actor)
  end

  ## Personnel (AdF) and presence

  @doc "All members (active first), with their station and team preloaded."
  def list_members do
    Member
    |> order_by([m], desc: m.active, asc: m.name)
    |> preload([:team, :present_station, :home_station])
    |> Repo.all()
  end

  def get_member(id) when is_integer(id),
    do: Member |> preload([:present_station, team: [:incident, :leader]]) |> Repo.get(id)

  def get_member(_), do: nil

  ## Feedback from crews

  @doc """
  Feedback a checked-in member sends for their team from their phone:
  `"en_route"`/`"on_site"` set the team's status, `"message"`, `"finished"` and
  `"support"` stay on the board until acknowledged.

  "Finished" also releases the team, and closes the incident when no other team
  is assigned to it any more. If the settings leave closing to the command post,
  the last team stays assigned until it does so.
  """
  def crew_feedback(%Member{id: id}, kind, note \\ "") do
    # Read fresh: the command post may just have moved this person.
    member = get_member(id)
    team = member && member.present_station_id && member.team

    cond do
      is_nil(team) or team == false ->
        {:error, :no_team}

      kind != "message" and is_nil(team.incident_id) ->
        {:error, :no_incident}

      kind in ["en_route", "on_site"] ->
        set_team_status(team, kind, self_actor(member))

      true ->
        insert_feedback(team, kind, note, self_actor(member))
    end
  end

  defp insert_feedback(team, kind, note, actor) do
    Repo.transact(fn ->
      with {:ok, feedback} <-
             %TeamFeedback{team_id: team.id, incident_id: team.incident_id, author: actor}
             |> TeamFeedback.changeset(%{"kind" => kind, "note" => note})
             |> Repo.insert() do
        journal(
          "team_feedback",
          %{"name" => team.name, "kind" => kind, "note" => feedback.note},
          actor,
          team_id: team.id,
          incident_id: team.incident_id
        )

        if kind == "finished", do: finish_job(team, actor)

        {:ok, feedback}
      end
    end)
    |> case do
      {:ok, feedback} = ok ->
        broadcast(ok, actor, %{feedback: %{team: team.name, kind: kind, note: feedback.note}})

      error ->
        error
    end
  end

  defp finish_job(%Team{incident_id: incident_id} = team, actor) do
    others? =
      Repo.exists?(from t in Team, where: t.incident_id == ^incident_id and t.id != ^team.id)

    cond do
      others? ->
        do_team_state(team, %{incident_id: nil, status: "available"}, actor)

      get_settings().crew_closes_incidents ->
        # Closing the incident releases the team as well.
        Incident |> Repo.get!(incident_id) |> do_incident_status("done", actor)

      true ->
        :ok
    end
  end

  @doc "The command post has seen the feedback; the crew sees that on the phone."
  def acknowledge_feedback(id, actor) when is_integer(id) do
    case Repo.get(TeamFeedback, id) do
      nil ->
        {:error, :not_found}

      feedback ->
        feedback
        |> Ecto.Changeset.change(acknowledged_at: DateTime.utc_now(:second))
        |> Repo.update()
        |> broadcast(actor)
    end
  end

  def acknowledge_feedback(_, _), do: {:error, :not_found}

  @doc "The team's latest feedback including acknowledged ones, for the crew's phone."
  def recent_feedback(team_id, limit \\ 5) do
    TeamFeedback
    |> where([f], f.team_id == ^team_id)
    |> order_by([f], desc: f.id)
    |> limit(^limit)
    |> Repo.all()
  end

  ## Messages from the command post

  def change_message(attrs \\ %{}), do: Message.changeset(%Message{}, attrs)

  @doc """
  Sends a message to a `%Team{}`'s crew, to a single `%Member{}` or, with `nil`,
  an announcement to everybody.
  """
  def send_message(target, attrs, actor) do
    {team, member} =
      case target do
        %Team{} = team -> {team, nil}
        %Member{} = member -> {nil, member}
        nil -> {nil, nil}
      end

    to = if member, do: Member.display_name(member), else: team && team.name

    Repo.transact(fn ->
      with {:ok, message} <-
             %Message{
               team_id: team && team.id,
               member_id: member && member.id,
               author: actor || ""
             }
             |> Message.changeset(attrs)
             |> Repo.insert() do
        params = %{"text" => message.text, "team" => to}

        journal("message_sent", params, actor,
          team_id: team && team.id,
          incident_id: team && team.incident_id
        )

        {:ok, message}
      end
    end)
    |> case do
      {:ok, message} = ok ->
        broadcast(ok, actor, %{message: Map.take(message, [:team_id, :member_id])})

      error ->
        error
    end
  end

  @doc "Announcements that have not been ended, latest first."
  def active_announcements do
    Message
    |> where([m], is_nil(m.team_id) and is_nil(m.member_id) and is_nil(m.ended_at))
    |> order_by([m], desc: m.id)
    |> preload(:receipts)
    |> Repo.all()
  end

  def end_announcement(id, actor) when is_integer(id) do
    Repo.transact(fn ->
      case Repo.get(Message, id) do
        %Message{team_id: nil, member_id: nil, ended_at: nil} = message ->
          journal("announcement_ended", %{"text" => message.text}, actor)
          message |> Ecto.Changeset.change(ended_at: DateTime.utc_now(:second)) |> Repo.update()

        _ ->
          {:error, :not_found}
      end
    end)
    |> broadcast(actor)
  end

  def end_announcement(_, _), do: {:error, :not_found}

  @doc """
  A checked-in member has understood a message to them or their team, or an announcement.
  For a team's message the first confirmation counts for the crew and is journaled.
  """
  def confirm_message(%Member{id: id}, message_id) when is_integer(message_id) do
    member = get_member(id)
    message = Message |> preload(:receipts) |> Repo.get(message_id)

    cond do
      is_nil(member) or is_nil(member.present_station_id) or is_nil(message) ->
        {:error, :not_found}

      message.team_id != nil and message.team_id != member.team_id ->
        {:error, :not_found}

      message.member_id not in [nil, member.id] ->
        {:error, :not_found}

      Enum.any?(message.receipts, &(&1.member_id == member.id)) ->
        {:ok, message}

      true ->
        insert_receipt(message, member)
    end
  end

  def confirm_message(_, _), do: {:error, :not_found}

  defp insert_receipt(message, member) do
    actor = self_actor(member)

    Repo.transact(fn ->
      Repo.insert!(
        %MessageReceipt{
          message_id: message.id,
          member_id: member.id,
          name: Member.display_name(member)
        },
        on_conflict: :nothing,
        conflict_target: [:message_id, :member_id]
      )

      cond do
        message.member_id ->
          params = %{"team" => Member.display_name(member), "text" => message.text}
          journal("message_confirmed", params, actor)

        message.team_id && message.receipts == [] ->
          journal(
            "message_confirmed",
            %{"team" => member.team.name, "text" => message.text},
            actor,
            team_id: member.team_id,
            incident_id: member.team.incident_id
          )

        true ->
          :ok
      end

      {:ok, message}
    end)
    |> broadcast(actor)
  end

  @doc "Messages to a single member, latest first."
  def member_messages(member_id, limit \\ 50) do
    Message
    |> where([m], m.member_id == ^member_id)
    |> order_by([m], desc: m.id)
    |> limit(^limit)
    |> preload(:receipts)
    |> Repo.all()
  end

  @doc "Ids of members with a message they have not confirmed yet (repeated per message)."
  def unconfirmed_member_ids do
    Repo.all(
      from m in Message,
        left_join: r in assoc(m, :receipts),
        where: not is_nil(m.member_id) and is_nil(r.id),
        select: m.member_id
    )
  end

  @doc "Members checked in at this command post, whose phones messages can reach."
  def reachable_members(%Settings{home_station_id: home}) do
    Enum.filter(list_members(), fn m ->
      m.present_station_id != nil and (home == nil or m.present_station_id == home)
    end)
  end

  @doc "Messages to a team and its feedback, latest first."
  def team_thread(team_id, limit \\ 50) do
    messages =
      Message
      |> where([m], m.team_id == ^team_id)
      |> order_by([m], desc: m.id)
      |> limit(^limit)
      |> preload(:receipts)
      |> Repo.all()

    (messages ++ recent_feedback(team_id, limit))
    |> Enum.sort_by(&DateTime.to_unix(&1.inserted_at), :desc)
    |> Enum.take(limit)
  end

  ## Members

  def change_member(%Member{} = member, attrs \\ %{}), do: Member.changeset(member, attrs)

  def create_member(attrs, actor) do
    %Member{} |> Member.changeset(attrs) |> Repo.insert() |> broadcast(actor)
  end

  def update_member(%Member{} = member, attrs, actor) do
    member |> Member.changeset(attrs) |> Repo.update() |> broadcast(actor)
  end

  def delete_member(%Member{} = member, actor) do
    member |> Repo.delete() |> broadcast(actor)
  end

  @ranks ~w(Sdt Gfr Kpl Four Wm Fw Adj Lt Oblt Hptm Maj Of)

  @doc """
  Adds many members at once, one per line. A line is either
  `Rank Name` (the rank is recognised if it is a known Swiss fire service
  rank, e.g. "Kpl Muster Hans") or tab/semicolon separated
  `Name; Rank; Function; Phone` (e.g. pasted from Excel).
  Returns `{:ok, count}`.
  """
  def import_members(text, home_station_id, actor) when is_binary(text) do
    rows =
      text
      |> String.split(["\r\n", "\n"])
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&parse_member_line/1)
      |> Enum.map(&Map.put(&1, "home_station_id", home_station_id))

    Repo.transact(fn ->
      count =
        Enum.count(rows, fn attrs ->
          match?({:ok, _}, %Member{} |> Member.changeset(attrs) |> Repo.insert())
        end)

      {:ok, count}
    end)
    |> broadcast(actor)
  end

  defp parse_member_line(line) do
    if String.contains?(line, [";", "\t"]) do
      [name | rest] = line |> String.split([";", "\t"]) |> Enum.map(&String.trim/1)
      [rank, function, phone] = (rest ++ ["", "", ""]) |> Enum.take(3)
      %{"name" => name, "rank" => rank, "function" => function, "phone" => phone}
    else
      case String.split(line, " ", parts: 2) do
        [rank, name] ->
          if known_rank(rank),
            do: %{"rank" => known_rank(rank), "name" => name},
            else: %{"name" => line}

        _ ->
          %{"name" => line}
      end
    end
  end

  defp known_rank(word) do
    word = String.trim_trailing(word, ".")
    Enum.find(@ranks, &(String.downcase(&1) == String.downcase(word)))
  end

  @doc "Checks a member in at a station (moving them if present elsewhere)."
  def check_in(%Member{} = member, station_id, actor) do
    Repo.transact(fn -> {:ok, do_check_in(member, station_id, actor)} end) |> broadcast(actor)
  end

  @doc """
  Self check-in of somebody who did not find their name: adds them to the
  personnel list and registers their phone (see `register_phone/2`). If the name
  is already on the list, that person is used, so no duplicates appear.
  """
  def self_register(%Station{} = station, attrs) do
    attrs = Map.take(attrs, ["name", "rank"])
    changeset = Member.changeset(%Member{home_station_id: station.id}, attrs)
    name = Ecto.Changeset.get_field(changeset, :name)

    Repo.transact(fn ->
      case find_member_by_name(name) do
        %Member{} = member ->
          with :ok <- room_for_phone(), do: {:ok, do_register_phone(member, station)}

        nil ->
          with :ok <- room_for_phone(), {:ok, member} <- Repo.insert(changeset) do
            journal(
              "member_self_registered",
              %{"name" => Member.display_name(member)},
              self_actor(member)
            )

            {:ok, do_register_phone(member, station)}
          end
      end
    end)
    |> broadcast(name)
  end

  ## Personal phones

  @doc """
  A phone was used to choose this member's name. It has to be approved before it
  can do anything for them. The member is checked in right away, unless another
  phone is already connected to the name. Only a limited number of phones can wait
  for approval: `{:error, :too_many_phones}`.
  """
  def register_phone(%Member{} = member, %Station{} = station) do
    Repo.transact(fn ->
      with :ok <- room_for_phone(), do: {:ok, do_register_phone(member, station)}
    end)
    |> broadcast(self_actor(member))
  end

  # Somebody with a photo of the QR code could otherwise fill the board.
  defp room_for_phone do
    if count_pending_phones() < @max_pending_phones, do: :ok, else: {:error, :too_many_phones}
  end

  defp do_register_phone(member, station) do
    phone = Repo.insert!(%Phone{member_id: member.id, code: Phone.generate_code()})

    if phone_state(phone) == :pending,
      do: do_check_in(member, station.id, self_actor(member))

    phone
  end

  def get_phone(id) when is_integer(id), do: Repo.get(Phone, id)
  def get_phone(_), do: nil

  @doc "All phones with their member, longest waiting first."
  def list_phones, do: Phone |> order_by([p], asc: p.id) |> preload(:member) |> Repo.all()

  def count_pending_phones,
    do: Repo.one(from p in Phone, where: is_nil(p.approved_at), select: count(p.id))

  @doc """
  `:approved`, `:pending`, or `:taken` while another phone is connected to the
  same name.
  """
  def phone_state(%Phone{approved_at: nil, member_id: member_id}) do
    taken? =
      Repo.exists?(
        from p in Phone, where: p.member_id == ^member_id and not is_nil(p.approved_at)
      )

    if taken?, do: :taken, else: :pending
  end

  def phone_state(%Phone{}), do: :approved

  @doc "Connects the phone to its member, instead of any other phone."
  def approve_phone(id, actor) do
    Repo.transact(fn ->
      case get_phone(id) do
        nil ->
          {:error, :not_found}

        %Phone{approved_at: nil} = phone ->
          Repo.delete_all(
            from p in Phone, where: p.member_id == ^phone.member_id and p.id != ^phone.id
          )

          phone = Repo.preload(phone, :member)
          journal("phone_approved", %{"name" => Member.display_name(phone.member)}, actor)
          phone |> Ecto.Changeset.change(approved_at: DateTime.utc_now(:second)) |> Repo.update()

        phone ->
          {:ok, phone}
      end
    end)
    |> broadcast(actor)
  end

  @doc "Turns down a waiting phone or disconnects an approved one."
  def remove_phone(id, actor) do
    Repo.transact(fn ->
      case get_phone(id) do
        nil ->
          {:error, :not_found}

        phone ->
          phone = Repo.preload(phone, :member)
          journal("phone_removed", %{"name" => Member.display_name(phone.member)}, actor)
          Repo.delete(phone)
      end
    end)
    |> broadcast(actor)
  end

  @doc "Journal author for something a person did on their own phone."
  def self_actor(%Member{} = member), do: "#{Member.display_name(member)} (QR)"

  # Compared in Elixir because SQLite's lower() ignores umlauts.
  defp find_member_by_name(name) when name in [nil, ""], do: nil

  defp find_member_by_name(name) do
    Member |> Repo.all() |> Enum.find(&(normalize_name(&1.name) == normalize_name(name)))
  end

  defp normalize_name(name), do: name |> String.downcase() |> String.split() |> Enum.sort()

  @doc "Checks a member out of the event. They leave their crew."
  def check_out(%Member{} = member, actor) do
    Repo.transact(fn ->
      member = Repo.preload(member, [:team, :present_station], force: true)

      if member.present_station_id do
        if member.team,
          do:
            journal(
              "member_unplaced",
              %{"name" => Member.display_name(member), "team" => member.team.name},
              actor,
              team_id: member.team_id
            )

        journal(
          "member_checked_out",
          %{
            "name" => Member.display_name(member),
            "station" => station_name(member.present_station)
          },
          actor
        )
      end

      clear_leader(member)

      member
      |> Ecto.Changeset.change(present_station_id: nil, checked_in_at: nil, team_id: nil)
      |> Repo.update()
    end)
    |> broadcast(actor)
  end

  @doc "Places a member in a team's crew (nil: out of any crew). Checks them in if needed."
  def place_member(%Member{} = member, team_id, actor) do
    Repo.transact(fn -> {:ok, do_place(member, team_id, actor)} end) |> broadcast(actor)
  end

  @doc """
  Sets the complete crew of a team. With the option `:leader_id` also its
  leader, who has to be one of the crew (otherwise the team has none).
  """
  def set_crew(%Team{} = team, member_ids, actor, opts \\ []) do
    Repo.transact(fn ->
      wanted = MapSet.new(member_ids)

      for member <- Repo.all(from m in Member, where: m.team_id == ^team.id),
          not MapSet.member?(wanted, member.id) do
        do_place(member, nil, actor)
      end

      for member <- Repo.all(from m in Member, where: m.id in ^member_ids),
          member.team_id != team.id do
        do_place(member, team.id, actor)
      end

      if Keyword.has_key?(opts, :leader_id), do: set_leader(team.id, opts[:leader_id], actor)

      {:ok, get_team!(team.id)}
    end)
    |> broadcast(actor)
  end

  defp set_leader(team_id, leader_id, actor) do
    team = get_team!(team_id)
    leader = Enum.find(team.crew, &(&1.id == leader_id))

    if team.leader_id != (leader && leader.id) do
      team |> Ecto.Changeset.change(leader_id: leader && leader.id) |> Repo.update!()

      if leader do
        journal(
          "team_leader",
          %{"name" => Member.display_name(leader), "team" => team.name},
          actor,
          team_id: team.id
        )
      end
    end
  end

  # Somebody who leaves a crew no longer leads it.
  defp clear_leader(%Member{id: id}),
    do: Repo.update_all(from(t in Team, where: t.leader_id == ^id), set: [leader_id: nil])

  defp do_check_in(%Member{} = member, station_id, actor) do
    station = Repo.get(Station, station_id) || Repo.rollback(:station_not_found)

    if member.present_station_id == station.id do
      member
    else
      journal(
        "member_checked_in",
        %{"name" => Member.display_name(member), "station" => station_name(station)},
        actor
      )

      member
      |> Ecto.Changeset.change(
        present_station_id: station.id,
        checked_in_at: member.checked_in_at || DateTime.utc_now(:second)
      )
      |> Repo.update!()
    end
  end

  defp do_place(%Member{} = member, team_id, actor) do
    member = Repo.preload(member, [:team], force: true)
    team = team_id && (Repo.get(Team, team_id) || Repo.rollback(:team_not_found))

    member =
      cond do
        team == nil or member.present_station_id != nil ->
          member

        team.station_id != nil ->
          do_check_in(member, team.station_id, actor)

        station = Repo.one(from s in Station, order_by: [s.position], limit: 1) ->
          do_check_in(member, station.id, actor)

        true ->
          member
      end

    if member.team_id == team_id do
      member
    else
      if member.team,
        do:
          journal(
            "member_unplaced",
            %{"name" => Member.display_name(member), "team" => member.team.name},
            actor,
            team_id: member.team_id
          )

      if team,
        do:
          journal(
            "member_placed",
            %{"name" => Member.display_name(member), "team" => team.name},
            actor,
            team_id: team.id
          )

      clear_leader(member)
      member |> Ecto.Changeset.change(team_id: team_id) |> Repo.update!()
    end
  end

  defp station_name(nil), do: ""
  defp station_name(%Station{name: name}), do: name

  defp journal(event, params, actor, opts \\ []) do
    Repo.insert!(%JournalEntry{
      event: event,
      params: params,
      author: actor || "",
      incident_id: opts[:incident_id],
      team_id: opts[:team_id]
    })
  end

  defp incident_params(%Incident{} = incident) do
    %{
      "number" => incident.number,
      "title" => incident.title,
      "type" => incident.type,
      "priority" => incident.priority
    }
  end
end
