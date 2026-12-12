defmodule EmergencyResponseWeb.BoardLive.IncidentDialog do
  @moduledoc """
  Dialog for creating and editing an incident, including the address search.
  """
  use EmergencyResponseWeb, :html

  import Phoenix.LiveView
  import EmergencyResponseWeb.BoardComponents
  import EmergencyResponseWeb.BoardLive.Helpers

  alias EmergencyResponse.{Geocoder, Operations}
  alias EmergencyResponse.Operations.Incident
  alias EmergencyResponseWeb.Labels

  ## Opening and live updates

  def open(socket, :new_incident, _params) do
    incident = %Incident{type: default_type(socket.assigns.incident_types)}

    assign(socket,
      page_title: gettext("New incident"),
      editing: incident,
      form: to_form(Operations.change_incident(incident)),
      initial_team_ids: [],
      selected_team_ids: [],
      incident_journal: [],
      geo_results: [],
      geo_status: nil
    )
  end

  def open(socket, :edit_incident, %{"id" => id}) do
    case id |> parse_int() |> Operations.get_incident() do
      nil ->
        gone(socket, gettext("This incident no longer exists."))

      incident ->
        team_ids = Enum.map(incident.teams, & &1.id)

        assign(socket,
          page_title: "##{incident.number} #{Labels.incident_label(incident)}",
          editing: incident,
          form: to_form(Operations.change_incident(incident)),
          initial_team_ids: team_ids,
          selected_team_ids: team_ids,
          incident_journal: Operations.list_journal(incident_id: incident.id, limit: 50),
          geo_results: [],
          geo_status: nil
        )
    end
  end

  def refresh(%{assigns: %{live_action: :edit_incident, editing: %Incident{id: id}}} = socket) do
    assign(socket, incident_journal: Operations.list_journal(incident_id: id, limit: 50))
  end

  def refresh(socket), do: socket

  ## Events

  def handle_event("validate_incident", %{"incident" => params}, socket) do
    changeset =
      socket.assigns.editing
      |> Operations.change_incident(params)
      |> Map.put(:action, :validate)

    {:noreply,
     assign(socket, form: to_form(changeset), selected_team_ids: parse_ids(params["team_ids"]))}
  end

  def handle_event("save_incident", %{"incident" => params}, socket) do
    %{editing: incident, actor: actor, initial_team_ids: initial} = socket.assigns
    team_ids = parse_ids(params["team_ids"])

    result =
      try do
        case incident do
          %Incident{id: nil} ->
            Operations.create_incident(params, team_ids, actor)

          %Incident{} ->
            # Only touch assignments if this user changed them, so a parallel
            # assignment by someone else is not undone by saving a stale form.
            team_ids = if Enum.sort(team_ids) == Enum.sort(initial), do: nil, else: team_ids
            Operations.update_incident(incident, params, team_ids, actor)
        end
      rescue
        Ecto.StaleEntryError -> {:error, :gone}
      end

    case result do
      {:ok, saved} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Incident #%{number} saved", number: saved.number))
         |> push_patch(to: ~p"/")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}

      {:error, :gone} ->
        {:noreply, gone(socket, gettext("This incident no longer exists."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  def handle_event("delete_incident", _params, socket) do
    case Operations.get_incident(socket.assigns.editing.id) do
      nil ->
        {:noreply, gone(socket, gettext("This incident no longer exists."))}

      incident ->
        {:ok, _} = Operations.delete_incident(incident, socket.assigns.actor)

        {:noreply,
         socket
         |> put_flash(:info, gettext("Incident #%{number} deleted", number: incident.number))
         |> push_patch(to: ~p"/")}
    end
  end

  def handle_event("geocode", _params, socket) do
    query = to_string(socket.assigns.form[:address].value || "")
    provider = socket.assigns.settings.geocoder

    {:noreply,
     socket
     |> assign(geo_status: :loading, geo_results: [])
     |> start_async(:geocode, fn -> Geocoder.search(query, provider) end)}
  end

  def handle_event("pick_location", %{"idx" => idx}, socket) do
    case Enum.at(socket.assigns.geo_results, parse_int(idx) || -1) do
      nil ->
        {:noreply, socket}

      %{label: label, lat: lat, lon: lon} ->
        {:noreply,
         socket
         |> put_incident_params(%{"address" => label, "lat" => lat, "lon" => lon})
         |> assign(geo_results: [], geo_status: nil)
         |> push_event("picker:set", %{lat: lat, lon: lon})}
    end
  end

  def handle_event("clear_location", _params, socket) do
    {:noreply,
     socket
     |> put_incident_params(%{"lat" => nil, "lon" => nil})
     |> push_event("picker:clear", %{})}
  end

  def handle_async(:geocode, {:ok, {:ok, results}}, socket) do
    {:noreply, assign(socket, geo_results: results, geo_status: if(results == [], do: :empty))}
  end

  def handle_async(:geocode, _failed, socket) do
    {:noreply, assign(socket, geo_results: [], geo_status: :error)}
  end

  ## Helpers

  # "Other" unless it is hidden.
  defp default_type(types) do
    active = Enum.filter(types, & &1.active)
    type = Enum.find(active, &(&1.key == "other")) || List.first(active)
    if type, do: type.key, else: "other"
  end

  # Hidden types can no longer be chosen, but an incident keeps the one it has.
  defp type_options(types, current) do
    for t <- types, t.active or t.key == current do
      {"#{Labels.type_icon(t.key)} #{Labels.incident_type(t.key)}", t.key}
    end
  end

  defp put_incident_params(socket, changes) do
    params =
      (socket.assigns.form.params || %{})
      |> Map.merge(changes)
      |> Map.put_new("team_ids", Enum.map(socket.assigns.selected_team_ids, &to_string/1))

    assign(socket, form: to_form(Operations.change_incident(socket.assigns.editing, params)))
  end

  ## Template

  attr :live_action, :atom, required: true
  attr :form, :any, required: true
  attr :editing, :any, required: true
  attr :incident_types, :list, required: true
  attr :settings, :map, required: true
  attr :geo_status, :atom, required: true
  attr :geo_results, :list, required: true
  attr :map_config, :map, required: true
  attr :teams, :list, required: true
  attr :selected_team_ids, :list, required: true
  attr :incident_journal, :list, required: true
  attr :tz_offset, :integer, required: true

  def incident_modal(assigns) do
    ~H"""
    <.modal
      id="incident-modal"
      title={
        if @live_action == :new_incident,
          do: gettext("New incident"),
          else: "##{@editing.number} · #{Labels.incident_label(@editing)}"
      }
      wide
    >
      <.form
        for={@form}
        id="incident-form"
        phx-change="validate_incident"
        phx-submit="save_incident"
        class="grid gap-x-6 md:grid-cols-2"
      >
        <div>
          <div class="grid grid-cols-2 gap-x-3">
            <.input
              field={@form[:type]}
              type="select"
              label={gettext("Type")}
              options={type_options(@incident_types, @editing.type)}
            />
            <.input
              field={@form[:priority]}
              type="select"
              label={gettext("Priority")}
              options={for p <- Incident.priorities(), do: {Labels.priority(p), p}}
            />
          </div>
          <.input
            field={@form[:title]}
            type="text"
            label={gettext("Short description")}
            placeholder={gettext("e.g. cellar flooded 30 cm, oil tank")}
            autocomplete="off"
          />
          <div class="fieldset mb-2">
            <label for={@form[:address].id} class="label mb-1">{gettext("Address / location")}</label>
            <div class="flex gap-2">
              <input
                type="text"
                name={@form[:address].name}
                id={@form[:address].id}
                value={@form[:address].value}
                autocomplete="off"
                data-enter-click={if @settings.geocoder != "none", do: "geocode-button"}
                class="input w-full"
              />
              <button
                :if={@settings.geocoder != "none"}
                type="button"
                id="geocode-button"
                phx-click="geocode"
                class="btn shrink-0"
                title={gettext("Search address")}
              >
                <.icon
                  name={
                    if @geo_status == :loading, do: "hero-arrow-path", else: "hero-magnifying-glass"
                  }
                  class={["size-4", @geo_status == :loading && "animate-spin"]}
                />
              </button>
            </div>
            <ul
              :if={@geo_results != []}
              id="geo-results"
              class="mt-1 max-h-48 overflow-y-auto rounded-lg border border-base-300 bg-base-100 text-sm shadow-lg"
            >
              <li :for={{result, idx} <- Enum.with_index(@geo_results)}>
                <button
                  type="button"
                  phx-click="pick_location"
                  phx-value-idx={idx}
                  class="flex w-full items-center gap-2 px-3 py-2 text-left hover:bg-base-200"
                >
                  <.icon name="hero-map-pin-micro" class="size-4 shrink-0 opacity-50" />
                  {result.label}
                </button>
              </li>
            </ul>
            <p :if={@geo_status == :empty} class="mt-1 text-xs opacity-70">
              {gettext("No results.")}
            </p>
            <p :if={@geo_status == :error} class="mt-1 text-xs text-red-600">
              {gettext("Address search not reachable (no internet?). Click the map instead.")}
            </p>
          </div>

          <.input field={@form[:lat]} type="hidden" />
          <.input field={@form[:lon]} type="hidden" />

          <div :if={@settings.map_enabled} class="mb-3">
            <div
              id="location-picker"
              phx-hook="LocationPicker"
              phx-update="ignore"
              data-config={Jason.encode!(@map_config)}
              data-lat={@form[:lat].value}
              data-lon={@form[:lon].value}
              data-lat-input={@form[:lat].id}
              data-lon-input={@form[:lon].id}
              class="h-52 overflow-hidden rounded-xl border border-base-300"
            >
            </div>
            <div class="mt-1 flex items-center justify-between text-xs opacity-70">
              <span>{gettext("Click the map to set or move the location.")}</span>
              <button
                :if={@form[:lat].value not in [nil, ""]}
                type="button"
                id="clear-location"
                phx-click="clear_location"
                class="hover:underline"
              >
                {gettext("Remove location")}
              </button>
            </div>
          </div>
        </div>

        <div>
          <div class="grid grid-cols-2 gap-x-3">
            <.input
              field={@form[:status]}
              type="select"
              label={gettext("Status")}
              options={for s <- Incident.statuses(), do: {Labels.incident_status(s), s}}
            />
            <.input
              field={@form[:contact]}
              type="text"
              label={gettext("Contact on site")}
              placeholder={gettext("Name, phone")}
            />
          </div>
          <.input
            field={@form[:description]}
            type="textarea"
            label={gettext("Details")}
            rows="3"
          />

          <fieldset class="mb-3">
            <legend class="label mb-1.5 text-sm">{gettext("Assigned teams")}</legend>
            <input type="hidden" name="incident[team_ids][]" value="" />
            <div :if={@teams == []} class="text-sm opacity-60">{gettext("No teams yet.")}</div>
            <div class="grid gap-1.5 sm:grid-cols-2">
              <label
                :for={team <- @teams}
                class={[
                  "flex cursor-pointer items-center gap-2 rounded-lg border px-2.5 py-2 text-sm transition",
                  if(team.id in @selected_team_ids,
                    do: "border-red-600 bg-red-600/5",
                    else: "border-base-300 hover:border-base-content/30"
                  )
                ]}
              >
                <input
                  type="checkbox"
                  name="incident[team_ids][]"
                  value={team.id}
                  checked={team.id in @selected_team_ids}
                  class="checkbox checkbox-sm"
                />
                <span class={["size-2 shrink-0 rounded-full", Labels.team_status_dot(team.status)]}></span>
                <span class="min-w-0 flex-1 truncate font-medium">{team.name}</span>
                <span
                  :if={team.incident && team.incident_id != @editing.id}
                  class="shrink-0 text-xs opacity-60"
                >
                  #{team.incident.number}
                </span>
              </label>
            </div>
          </fieldset>
        </div>

        <div class="flex flex-wrap items-center gap-2 border-t border-base-300 pt-4 md:col-span-2">
          <button
            type="submit"
            id="save-incident"
            phx-disable-with={gettext("Saving…")}
            class="rounded-lg bg-red-600 px-5 py-2 font-semibold text-white shadow-sm transition hover:bg-red-700 active:scale-95"
          >
            {gettext("Save")}
          </button>
          <.link patch={~p"/"} class="rounded-lg px-4 py-2 font-medium transition hover:bg-base-200">
            {gettext("Cancel")}
          </.link>
          <button
            :if={@live_action == :edit_incident}
            type="button"
            id="delete-incident"
            phx-click="delete_incident"
            data-confirm={
              gettext("Delete this incident? Closing it is usually better – it keeps it in the list.")
            }
            class="ml-auto rounded-lg px-3 py-2 text-sm font-medium text-red-600 transition hover:bg-red-600/10"
          >
            <.icon name="hero-trash-micro" class="size-4" /> {gettext("Delete")}
          </button>
        </div>
      </.form>

      <div :if={@live_action == :edit_incident} class="mt-5 border-t border-base-300 pt-4">
        <h3 class="mb-2 text-sm font-bold">{gettext("History")}</h3>
        <ol id="incident-journal" class="space-y-1 text-sm">
          <li :for={entry <- @incident_journal} class="flex gap-3">
            <span class="font-mono text-xs tabular-nums opacity-60">
              {Labels.clock(entry.inserted_at, @tz_offset)}
            </span>
            <span class={entry.event != "note" && "opacity-75"}>{Labels.journal_text(entry)}</span>
            <span :if={entry.author != ""} class="ml-auto shrink-0 text-xs opacity-50">
              {entry.author}
            </span>
          </li>
        </ol>
      </div>
    </.modal>
    """
  end
end
