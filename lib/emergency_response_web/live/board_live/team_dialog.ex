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

  attr :live_action, :atom, required: true
  attr :form, :any, required: true
  attr :editing, :any, required: true
  attr :stations, :list, required: true
  attr :active_incidents, :list, required: true
  attr :conflicts, :list, required: true, doc: "fields somebody else has changed as well"

  def team_modal(assigns) do
    ~H"""
    <.modal
      id="team-modal"
      title={if @live_action == :new_team, do: gettext("New team"), else: @editing.name}
    >
      <.form for={@form} id="team-form" phx-change="validate_team" phx-submit="save_team">
        <input
          :if={@editing.id}
          type="hidden"
          id="team-base"
          name="team[base]"
          value={base(@editing)}
        />
        <div class="grid grid-cols-2 gap-x-3">
          <.input
            field={@form[:kind]}
            type="select"
            label={gettext("Kind")}
            options={for k <- Team.kinds(), do: {Labels.team_kind(k), k}}
          />
          <.input
            field={@form[:station_id]}
            type="select"
            label={gettext("Firehouse")}
            prompt={gettext("– none –")}
            options={for st <- @stations, do: {st.name, st.id}}
          />
          <.input
            field={@form[:name]}
            type="text"
            label={gettext("Name")}
            placeholder={gettext("e.g. Group 1, TLF, Pikett")}
            autocomplete="off"
            phx-mounted={JS.focus()}
          />
          <.input field={@form[:callsign]} type="text" label={gettext("Call sign")} />
          <.input
            field={@form[:members]}
            type="number"
            label={gettext("Crew size (if no crew list)")}
            min="0"
          />
          <.input field={@form[:phone]} type="tel" label={gettext("Phone / radio")} />
          <.input field={@form[:position]} type="number" label={gettext("Sort order")} />
        </div>
        <.input field={@form[:note]} type="text" label={gettext("Note")} />

        <div :if={@live_action == :edit_team} class="grid grid-cols-2 gap-x-3">
          <.input
            field={@form[:status]}
            type="select"
            label={gettext("Status")}
            options={for s <- Team.statuses(), do: {Labels.team_status(s), s}}
          />
          <.input
            field={@form[:incident_id]}
            type="select"
            label={gettext("Incident")}
            prompt={gettext("– none –")}
            options={
              for i <- @active_incidents, do: {"##{i.number} #{Labels.incident_label(i)}", i.id}
            }
          />
        </div>

        <div class="mt-2 flex flex-wrap items-center gap-2 border-t border-base-300 pt-4">
          <.conflicts items={conflict_items(@conflicts, @editing)} />
          <button
            type="submit"
            id="save-team"
            phx-disable-with={gettext("Saving…")}
            class="rounded-lg bg-red-600 px-5 py-2 font-semibold text-white shadow-sm transition hover:bg-red-700 active:scale-95"
          >
            {gettext("Save")}
          </button>
          <.link patch={~p"/"} class="rounded-lg px-4 py-2 font-medium transition hover:bg-base-200">
            {gettext("Cancel")}
          </.link>
          <.link
            :if={@live_action == :edit_team}
            patch={~p"/teams/#{@editing.id}/crew"}
            class="rounded-lg px-4 py-2 font-medium transition hover:bg-base-200"
          >
            <.icon name="hero-users-micro" class="size-4" /> {gettext("Crew")}
          </.link>
          <button
            :if={@live_action == :edit_team}
            type="button"
            id="delete-team"
            phx-click="delete_team"
            data-confirm={gettext("Remove this team?")}
            class="ml-auto rounded-lg px-3 py-2 text-sm font-medium text-red-600 transition hover:bg-red-600/10"
          >
            <.icon name="hero-trash-micro" class="size-4" /> {gettext("Remove")}
          </button>
        </div>
      </.form>
    </.modal>
    """
  end

  attr :editing, :any, required: true
  attr :crew_candidates, :list, required: true
  attr :crew_ids, :list, required: true
  attr :leader_id, :integer, required: true

  def crew_modal(assigns) do
    ~H"""
    <.modal
      id="crew-modal"
      title={gettext("Crew %{team}", team: @editing.name)}
    >
      <p class="mb-3 text-sm opacity-70">
        {gettext(
          "Tap to add or remove. People who are not checked in yet are checked in at the unit's firehouse."
        )}
      </p>
      <div :if={@crew_candidates == []} class="rounded-lg bg-base-200 p-4 text-sm">
        {gettext("No AdF registered yet.")}
        <.link navigate={~p"/people"} class="font-semibold underline">{gettext("Manage AdF")}</.link>
      </div>
      <div id="crew-candidates" class="grid gap-1.5 sm:grid-cols-2">
        <button
          :for={m <- @crew_candidates}
          type="button"
          id={"crew-member-#{m.id}"}
          phx-click="toggle_crew"
          phx-value-id={m.id}
          class={[
            "flex items-center gap-2 rounded-lg border px-2.5 py-2 text-left text-sm transition active:scale-[0.98]",
            if(m.id in @crew_ids,
              do: "border-red-600 bg-red-600/10",
              else: "border-base-300 hover:border-base-content/30"
            )
          ]}
        >
          <.icon
            name={if m.id in @crew_ids, do: "hero-check-circle-solid", else: "hero-plus-circle"}
            class={[
              "size-5 shrink-0",
              if(m.id in @crew_ids, do: "text-red-600", else: "opacity-30")
            ]}
          />
          <span class="min-w-0 flex-1">
            <span class="block truncate font-medium">{Member.display_name(m)}</span>
            <span class="block truncate text-xs opacity-60">
              <%= cond do %>
                <% m.team_id && m.team_id != @editing.id -> %>
                  {gettext("in crew %{team}", team: m.team.name)}
                <% m.present_station -> %>
                  {gettext("present in %{station}", station: m.present_station.name)}
                <% true -> %>
                  {gettext("not checked in")}
              <% end %>
              <span :if={m.function != ""}>· {m.function}</span>
            </span>
          </span>
        </button>
      </div>
      <form
        id="crew-leader-form"
        phx-change="choose_leader"
        phx-auto-recover="recover_crew"
        class="mt-4"
      >
        <input type="hidden" id="crew-base" name="crew[base]" value={crew_base(@editing)} />
        <input
          type="hidden"
          id="crew-selected"
          name="crew[selected]"
          value={Jason.encode!(@crew_ids)}
        />
        <.input
          :if={@crew_ids != []}
          type="select"
          id="crew-leader"
          name="leader_id"
          label={gettext("Leader")}
          prompt={gettext("– none –")}
          value={@leader_id}
          options={for m <- @crew_candidates, m.id in @crew_ids, do: {Member.display_name(m), m.id}}
        />
      </form>
      <div class="mt-4 flex items-center gap-2 border-t border-base-300 pt-4">
        <button
          type="button"
          id="save-crew"
          phx-click="save_crew"
          class="rounded-lg bg-red-600 px-5 py-2 font-semibold text-white shadow-sm transition hover:bg-red-700 active:scale-95"
        >
          {gettext("Save")} ({length(@crew_ids)})
        </button>
        <.link patch={~p"/"} class="rounded-lg px-4 py-2 font-medium transition hover:bg-base-200">
          {gettext("Cancel")}
        </.link>
      </div>
    </.modal>
    """
  end
end
