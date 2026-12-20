defmodule EmergencyResponse.Operations do
  @moduledoc """
  Coordination of incidents (Schadenplätze), teams and the operations journal, with the
  firehouses and settings they are based on. People are in `EmergencyResponse.Personnel`,
  messages in `EmergencyResponse.Messaging`.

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

  import EmergencyResponse.Operations.Changes,
    only: [broadcast: 2, broadcast: 3, journal: 3, journal: 4, unless_gone: 1]

  alias EmergencyResponse.{Backup, Push, Repo}

  alias EmergencyResponse.Operations.{
    Changes,
    Incident,
    IncidentType,
    IncidentTypes,
    JournalEntry,
    Member,
    Message,
    Phone,
    Settings,
    Station,
    Team,
    TeamFeedback
  }

  @doc "The current process receives `{EmergencyResponse.Operations, {:changed, meta}}`."
  defdelegate subscribe, to: Changes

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

  @doc """
  Most recent journal entries first. `:before` is the id of an entry: only the ones
  older than it.
  """
  def list_journal(opts \\ []) do
    limit = Keyword.get(opts, :limit, 300)

    JournalEntry
    |> then(fn q ->
      case Keyword.get(opts, :incident_id) do
        nil -> q
        id -> where(q, [j], j.incident_id == ^id)
      end
    end)
    |> then(fn q ->
      case Keyword.get(opts, :before) do
        nil -> q
        id -> where(q, [j], j.id < ^id)
      end
    end)
    |> order_by([j], desc: j.id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc """
  A page of the journal, most recent first, and whether there are older entries than
  these. Options as for `list_journal/1`.
  """
  def journal_page(opts) do
    limit = Keyword.fetch!(opts, :limit)
    entries = list_journal(Keyword.put(opts, :limit, limit + 1))
    {Enum.take(entries, limit), length(entries) > limit}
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

  @doc """
  The settings, or the defaults if nobody has saved any yet. Only reads: it is part of
  the snapshot's read transaction, which SQLite does not let write once somebody else has.
  """
  def get_settings, do: saved_settings() || %Settings{}

  defp saved_settings, do: Repo.one(from s in Settings, order_by: s.id, limit: 1)

  def change_settings(%Settings{} = settings, attrs \\ %{}),
    do: Settings.changeset(settings, attrs)

  def update_settings(%Settings{} = settings, attrs, actor) do
    changeset = Settings.changeset(settings, attrs)

    Repo.transact(fn ->
      if settings.id || not changeset.valid? do
        Repo.update(changeset)
      else
        # Saved for the first time, unless another device has done so since.
        (saved_settings() || Repo.insert!(%Settings{}))
        |> Ecto.Changeset.change(changeset.changes)
        |> Repo.update()
      end
    end)
    |> broadcast(actor, %{settings: true})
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
    |> broadcast(actor)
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
    |> broadcast(actor)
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
    |> broadcast(actor)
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
    |> broadcast(actor)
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
    |> broadcast(actor)
  end

  # Applies status/assignment changes to a team, including all the rules
  # in the moduledoc, and journals what happened. Must run inside a transaction.
  # The rules depend on each other and are kept in one place on purpose.
  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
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
        Push.queue({:job, team.id, incident.id})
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

  ## Reported by crews

  @doc "A crew is en route or on site. Must run inside a transaction."
  def report_status(%Team{} = team, status, actor) when status in ["en_route", "on_site"],
    do: do_team_state(team, %{status: status}, actor)

  @doc """
  A crew has finished its job: the team becomes available, and the incident is closed if
  no other team is assigned to it, unless the settings leave that to the command post.
  Must run inside a transaction.
  """
  def finish_job(%Team{incident_id: incident_id} = team, actor) do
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

  ## Journal

  def change_note(attrs \\ %{}), do: JournalEntry.note_changeset(%JournalEntry{}, attrs)

  def add_note(attrs, actor) do
    %JournalEntry{event: "note", author: actor || ""}
    |> JournalEntry.note_changeset(attrs)
    |> Repo.insert()
    |> broadcast(actor)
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
    changeset = Ecto.Changeset.change(station, join_token: Station.generate_join_token())
    unless_gone(fn -> Repo.update(changeset) end) |> broadcast(actor)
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
    changeset = Station.changeset(station, attrs)
    unless_gone(fn -> Repo.update(changeset) end) |> broadcast(actor)
  end

  def delete_station(%Station{} = station, actor) do
    unless_gone(fn -> Repo.delete(station) end) |> broadcast(actor)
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

  defp incident_params(%Incident{} = incident) do
    %{
      "number" => incident.number,
      "title" => incident.title,
      "type" => incident.type,
      "priority" => incident.priority
    }
  end
end
