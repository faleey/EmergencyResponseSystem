defmodule EmergencyResponseWeb.BoardLive.TeamDialog do
  @moduledoc """
  Dialogs for a unit: master data, status and assignment, and its crew.
  """
  use EmergencyResponseWeb, :html

  import Phoenix.LiveView
  import EmergencyResponseWeb.BoardComponents
  import EmergencyResponseWeb.BoardLive.Helpers

  alias EmergencyResponse.{Operations, Personnel}
  alias EmergencyResponse.Operations.{Member, Team}
  alias EmergencyResponseWeb.Labels

  @fields ~w(name kind station_id callsign members phone note position status incident_id)a

  ## Opening and live updates

  def open(socket, :new_team, params) do
    team = %Team{
      station_id: parse_int(params["station"]),
      kind: if(params["kind"] in Team.kinds(), do: params["kind"], else: "vehicle")
    }

    assign(socket,
      page_title: gettext("New team"),
      editing: team,
      conflicts: [],
      form: to_form(Operations.change_team(team))
    )
  end

  def open(socket, :edit_team, %{"id" => id}) do
    case id |> parse_int() |> Operations.get_team() do
      nil ->
        gone(socket, gettext("This team no longer exists."))

      team ->
        assign(socket,
          page_title: team.name,
          editing: team,
          conflicts: [],
          form: to_form(Operations.change_team(team))
        )
    end
  end

  def open(socket, :crew, %{"id" => id}) do
    case id |> parse_int() |> Operations.get_team() do
      nil ->
        gone(socket, gettext("This team no longer exists."))

      team ->
        assign(socket,
          page_title: gettext("Crew %{team}", team: team.name),
          editing: team,
          form: nil,
          crew_ids: crew_ids(team),
          leader_id: team.leader_id,
          crew_candidates: crew_candidates(team, Personnel.list_members())
        )
    end
  end

  def refresh(%{assigns: %{live_action: :edit_team, editing: %Team{id: id}}} = socket) do
    case Operations.get_team(id) do
      nil -> socket
      current -> rebase(socket, current)
    end
  end

  # Others may be working on the same crew: their changes are kept, this user's added.
  def refresh(%{assigns: %{live_action: :crew, editing: %Team{id: id}}} = socket) do
    case Operations.get_team(id) do
      nil ->
        socket

      team ->
        %{editing: seen, crew_ids: selected, leader_id: leader_id} = socket.assigns

        socket
        |> assign(
          editing: team,
          crew_candidates: crew_candidates(team, Personnel.list_members())
        )
        |> merge_crew({crew_ids(seen), seen.leader_id}, {selected, leader_id})
    end
  end

  def refresh(socket), do: socket

  ## Team form

  def handle_event("validate_team", %{"team" => params}, socket) do
    {_conflict?, socket} = receive_form(socket, params)
    {:noreply, update(socket, :form, &to_form(%{&1.source | action: :validate}))}
  end

  def handle_event("save_team", %{"team" => params}, socket) do
    case receive_form(socket, params) do
      # Shown for the first time: saving needs another, informed click.
      {true, socket} -> {:noreply, socket}
      {false, socket} -> save(socket)
    end
  end

  def handle_event("use_theirs", %{"field" => field}, socket) do
    %{editing: team, form: form} = socket.assigns
    params = Map.delete(form.params || %{}, field)

    {:noreply,
     socket
     |> assign(form: to_form(Operations.change_team(team, params)))
     |> update(:conflicts, &Enum.reject(&1, fn f -> to_string(f) == field end))}
  end

  def handle_event("delete_team", _params, socket) do
    case Operations.get_team(socket.assigns.editing.id) do
      nil ->
        {:noreply, gone(socket, gettext("This team no longer exists."))}

      team ->
        {:ok, _} = Operations.delete_team(team, socket.assigns.actor)

        {:noreply,
         socket
         |> put_flash(:info, gettext("Team %{name} removed", name: team.name))
         |> push_patch(to: ~p"/")}
    end
  end

  ## Crew

  def handle_event("toggle_crew", %{"id" => id}, socket) do
    id = parse_int(id)
    ids = socket.assigns.crew_ids

    ids = if id in ids, do: List.delete(ids, id), else: [id | ids]
    leader_id = if socket.assigns.leader_id in ids, do: socket.assigns.leader_id

    {:noreply, assign(socket, crew_ids: ids, leader_id: leader_id)}
  end

  def handle_event("choose_leader", %{"leader_id" => id}, socket) do
    id = parse_int(id)
    {:noreply, assign(socket, leader_id: if(id in socket.assigns.crew_ids, do: id))}
  end

  # The selection is kept here and not in the browser, so after a lost connection the
  # dialog starts with the saved crew. The browser then sends what it had shown.
  def handle_event(
        "recover_crew",
        %{"crew" => %{"base" => base, "selected" => ids}} = params,
        socket
      ) do
    with {:ok, %{"crew_ids" => seen_ids, "leader_id" => seen_leader_id}} <- Jason.decode(base),
         {:ok, selected} <- Jason.decode(ids) do
      known = MapSet.new(socket.assigns.crew_candidates, & &1.id)
      selected = selected |> parse_ids() |> Enum.filter(&(&1 in known))
      leader_id = parse_int(params["leader_id"])

      {:noreply, merge_crew(socket, {parse_ids(seen_ids), seen_leader_id}, {selected, leader_id})}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("save_crew", _params, socket) do
    %{editing: team, crew_ids: ids, leader_id: leader_id, actor: actor} = socket.assigns

    case Personnel.set_crew(team, ids, actor, leader_id: leader_id) do
      {:ok, team} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext("Crew of %{team}: %{count} AdF", team: team.name, count: length(team.crew))
         )
         |> push_patch(to: ~p"/")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  ## Helpers

  defp crew_ids(%Team{crew: crew}), do: Enum.map(crew, & &1.id)

  # Applies what this user has changed, from the crew and leader they have `seen` to the
  # `chosen` ones, to the crew as it is now.
  defp merge_crew(socket, {seen_ids, seen_leader_id}, {selected, leader_id}) do
    team = socket.assigns.editing
    crew_ids = merge_ids(crew_ids(team), seen_ids, selected)
    leader_id = if leader_id == seen_leader_id, do: team.leader_id, else: leader_id
    assign(socket, crew_ids: crew_ids, leader_id: if(leader_id in crew_ids, do: leader_id))
  end

  defp crew_base(team),
    do: Jason.encode!(%{crew_ids: crew_ids(team), leader_id: team.leader_id})

  # Takes over what the browser has sent. Returns whether it collides with changes the
  # form did not know about yet.
  defp receive_form(socket, params) do
    current = socket.assigns.editing

    case decode_base(params["base"], current, @fields) do
      nil ->
        {false, assign(socket, form: to_form(Operations.change_team(current, params)))}

      {seen, _values} ->
        conflict? = Operations.conflicting_fields(seen, current, changes(seen, params)) != []
        form = to_form(Operations.change_team(seen, params))
        {conflict?, socket |> assign(editing: seen, form: form) |> rebase(current)}
    end
  end

  defp changes(seen, params),
    do: Map.merge(Operations.change_team(seen, params).changes, changed_team_state(seen, params))

  defp save(socket) do
    %{editing: team, actor: actor} = socket.assigns
    params = socket.assigns.form.params

    result =
      case team do
        %Team{id: nil} ->
          Operations.create_team(params, actor)

        %Team{} ->
          Operations.update_team(team, params, changed_team_state(team, params), actor)
      end

    case result do
      {:ok, saved} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Team %{name} saved", name: saved.name))
         |> push_patch(to: ~p"/")}

      {:error, %Ecto.Changeset{data: %Team{}} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}

      {:error, {:conflict, current}} ->
        {:noreply, rebase(socket, current)}

      {:error, :not_found} ->
        {:noreply, gone(socket, gettext("This team no longer exists."))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  # Somebody else has changed the team while the dialog is open, see IncidentDialog.
  defp rebase(socket, %Team{} = current) do
    %{editing: seen, form: form} = socket.assigns
    params = form.params || %{}

    changes = changes(seen, params)
    new_conflicts = Operations.conflicting_fields(seen, current, changes)

    assign(socket,
      editing: current,
      form: to_form(Operations.change_team(current, own_params(params, changes))),
      conflicts: Enum.uniq(socket.assigns.conflicts ++ new_conflicts)
    )
  end

  defp base(team), do: encode_base(team, @fields)

  defp conflict_items(conflicts, team) do
    for field <- conflicts,
        do: {to_string(field), Labels.team_field(to_string(field)), their_value(team, field)}
  end

  defp their_value(%Team{incident: nil}, :incident_id), do: "–"

  defp their_value(%Team{incident: incident}, :incident_id),
    do: "##{incident.number} #{Labels.incident_label(incident)}"

  defp their_value(%Team{station: station}, :station_id),
    do: if(station, do: station.name, else: "–")

  defp their_value(%Team{kind: kind}, :kind), do: Labels.team_kind(kind)

  defp their_value(team, field) do
    case Map.fetch!(team, field) do
      "" -> "–"
      value -> to_string(value)
    end
  end

  # Members for the crew dialog: this crew first, then present at the
  # team's station, present elsewhere, and finally not present.
  defp crew_candidates(%Team{} = team, members) do
    members
    |> Enum.filter(&(&1.active or &1.team_id == team.id))
    |> Enum.sort_by(fn m ->
      rank =
        cond do
          m.team_id == team.id -> 0
          m.present_station_id && m.present_station_id == team.station_id -> 1
          m.present_station_id && is_nil(m.team_id) -> 2
          m.present_station_id -> 3
          true -> 4
        end

      {rank, m.name}
    end)
  end

  # Status and assignment are only sent to the context when this user
  # actually changed them in the form.
  defp changed_team_state(%Team{} = team, params) do
    status = params["status"]
    incident_id = parse_int(params["incident_id"])

    %{}
    |> then(
      &if(status in Team.statuses() and status != team.status,
        do: Map.put(&1, :status, status),
        else: &1
      )
    )
    |> then(
      &if(Map.has_key?(params, "incident_id") and incident_id != team.incident_id,
        do: Map.put(&1, :incident_id, incident_id),
        else: &1
      )
    )
  end

  ## Templates

  # The markup is in team_dialog/*.html.heex.
  embed_templates "team_dialog/*"

  attr :live_action, :atom, required: true
  attr :form, :any, required: true
  attr :editing, :any, required: true
  attr :stations, :list, required: true
  attr :active_incidents, :list, required: true
  attr :conflicts, :list, required: true, doc: "fields somebody else has changed as well"

  def team_modal(assigns)

  attr :editing, :any, required: true
  attr :crew_candidates, :list, required: true
  attr :crew_ids, :list, required: true
  attr :leader_id, :integer, required: true

  def crew_modal(assigns)
end
