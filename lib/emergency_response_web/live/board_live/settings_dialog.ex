defmodule EmergencyResponseWeb.BoardLive.SettingsDialog do
  @moduledoc """
  Settings dialog with its sub-dialogs for firehouses and incident types, and the
  end of an event.
  """
  use EmergencyResponseWeb, :html

  import Phoenix.LiveView
  import EmergencyResponseWeb.BoardComponents
  import EmergencyResponseWeb.BoardLive.Helpers

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.{IncidentType, Settings, Station}
  alias EmergencyResponseWeb.Labels

  ## Opening

  def open(socket, :new_station, _params) do
    station = %Station{}

    assign(socket,
      page_title: gettext("New firehouse"),
      editing: station,
      form: to_form(Operations.change_station(station))
    )
  end

  def open(socket, :edit_station, %{"id" => id}) do
    case id |> parse_int() |> Operations.get_station() do
      nil ->
        gone(socket, gettext("This firehouse no longer exists."))

      station ->
        assign(socket,
          page_title: station.name,
          editing: station,
          form: to_form(Operations.change_station(station))
        )
    end
  end

  def open(socket, :new_type, _params) do
    type = %IncidentType{}

    assign(socket,
      page_title: gettext("New incident type"),
      editing: type,
      form: to_form(Operations.change_incident_type(type))
    )
  end

  def open(socket, :edit_type, %{"id" => id}) do
    case id |> parse_int() |> Operations.get_incident_type() do
      nil ->
        gone(socket, gettext("This incident type does not exist."))

      type ->
        assign(socket,
          page_title: Labels.incident_type(type.key),
          editing: type,
          form: to_form(Operations.change_incident_type(type))
        )
    end
  end

  def open(socket, :settings, _params) do
    settings = Operations.get_settings()

    assign(socket,
      page_title: gettext("Settings"),
      editing: settings,
      form: to_form(Operations.change_settings(settings))
    )
  end

  def refresh(socket), do: socket

  ## Stations

  def handle_event("validate_station", %{"station" => params}, socket) do
    changeset =
      socket.assigns.editing
      |> Operations.change_station(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, form: to_form(changeset))}
  end

  def handle_event("save_station", %{"station" => params}, socket) do
    %{editing: station, actor: actor} = socket.assigns

    result =
      case station do
        %Station{id: nil} -> Operations.create_station(params, actor)
        %Station{} -> Operations.update_station(station, params, actor)
      end

    case result do
      {:ok, saved} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Firehouse %{name} saved", name: saved.name))
         |> push_patch(to: ~p"/settings")}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("delete_station", _params, socket) do
    {:ok, _} = Operations.delete_station(socket.assigns.editing, socket.assigns.actor)
    {:noreply, push_patch(socket, to: ~p"/settings")}
  end

  def handle_event("clear_station_location", _params, socket) do
    params = Map.merge(socket.assigns.form.params || %{}, %{"lat" => nil, "lon" => nil})

    {:noreply,
     socket
     |> assign(form: to_form(Operations.change_station(socket.assigns.editing, params)))
     |> push_event("picker:clear", %{})}
  end

  ## Incident types

  def handle_event("validate_type", %{"incident_type" => params}, socket) do
    changeset =
      socket.assigns.editing
      |> Operations.change_incident_type(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, form: to_form(changeset))}
  end

  def handle_event("save_type", %{"incident_type" => params}, socket) do
    case Operations.save_incident_type(socket.assigns.editing, params, socket.assigns.actor) do
      {:ok, _} -> {:noreply, push_patch(socket, to: ~p"/settings")}
      {:error, changeset} -> {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  ## Settings

  def handle_event("validate_settings", %{"settings" => params}, socket) do
    changeset =
      socket.assigns.editing
      |> Operations.change_settings(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, form: to_form(changeset))}
  end

  def handle_event("save_settings", %{"settings" => params}, socket) do
    case Operations.update_settings(socket.assigns.editing, params, socket.assigns.actor) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Settings saved"))
         |> push_patch(to: ~p"/")}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("use_map_view", _params, socket) do
    case socket.assigns.map_view do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Move the map first, then try again."))}

      %{lat: lat, lon: lon, zoom: zoom} ->
        params =
          Map.merge(socket.assigns.form.params || %{}, %{
            "map_lat" => lat,
            "map_lon" => lon,
            "map_zoom" => zoom
          })

        changeset = Operations.change_settings(socket.assigns.editing, params)
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("reset_event", _params, socket) do
    case Operations.reset_event(socket.assigns.actor) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Board reset. Teams were kept."))
         |> push_patch(to: ~p"/")}

      {:error, {:archive, reason}} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Nothing was deleted because the archive could not be written: %{reason}",
             reason: reason
           )
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  ## Helpers

  defp settings_bases do
    for base <- Settings.map_bases() do
      label =
        case base do
          "swisstopo_color" -> gettext("swisstopo national map (colour)")
          "swisstopo_grey" -> gettext("swisstopo national map (grey)")
          "swissimage" -> gettext("SWISSIMAGE aerial photo")
          "osm" -> "OpenStreetMap"
          "custom" -> gettext("Custom tile URL")
        end

      {label, base}
    end
  end

  defp settings_geocoders do
    [
      {gettext("geo.admin.ch (Switzerland)"), "geoadmin"},
      {"Nominatim / OpenStreetMap", "nominatim"},
      {gettext("Off"), "none"}
    ]
  end

  ## Templates

  attr :live_action, :atom, required: true
  attr :form, :any, required: true
  attr :editing, :any, required: true
  attr :settings, :map, required: true
  attr :map_config, :map, required: true

  def station_modal(assigns) do
    ~H"""
    <.modal
      id="station-modal"
      title={if @live_action == :new_station, do: gettext("New firehouse"), else: @editing.name}
      on_close="/settings"
    >
      <.form for={@form} id="station-form" phx-change="validate_station" phx-submit="save_station">
        <div class="grid grid-cols-3 gap-x-3">
          <div class="col-span-2">
            <.input field={@form[:name]} type="text" label={gettext("Name")} />
          </div>
          <.input field={@form[:short]} type="text" label={gettext("Short")} placeholder="M1" />
        </div>
        <.input field={@form[:address]} type="text" label={gettext("Address")} />
        <.input field={@form[:position]} type="number" label={gettext("Sort order")} />
        <.input field={@form[:lat]} type="hidden" />
        <.input field={@form[:lon]} type="hidden" />
        <div :if={@settings.map_enabled} class="mb-3">
          <div
            id="station-picker"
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
            <span>{gettext("Click the map to set the location of the firehouse.")}</span>
            <button
              :if={@form[:lat].value not in [nil, ""]}
              type="button"
              phx-click="clear_station_location"
              class="hover:underline"
            >
              {gettext("Remove location")}
            </button>
          </div>
        </div>
        <div class="flex items-center gap-2 border-t border-base-300 pt-4">
          <button
            type="submit"
            id="save-station"
            class="rounded-lg bg-red-600 px-5 py-2 font-semibold text-white shadow-sm transition hover:bg-red-700 active:scale-95"
          >
            {gettext("Save")}
          </button>
          <.link
            patch={~p"/settings"}
            class="rounded-lg px-4 py-2 font-medium transition hover:bg-base-200"
          >
            {gettext("Cancel")}
          </.link>
          <button
            :if={@live_action == :edit_station}
            type="button"
            id="delete-station"
            phx-click="delete_station"
            data-confirm={gettext("Remove this firehouse? Its units are kept without firehouse.")}
            class="ml-auto rounded-lg px-3 py-2 text-sm font-medium text-red-600 transition hover:bg-red-600/10"
          >
            <.icon name="hero-trash-micro" class="size-4" /> {gettext("Remove")}
          </button>
        </div>
      </.form>
    </.modal>
    """
  end

  attr :live_action, :atom, required: true
  attr :form, :any, required: true
  attr :editing, :any, required: true

  def type_modal(assigns) do
    ~H"""
    <.modal
      id="type-modal"
      title={
        if @live_action == :new_type,
          do: gettext("New incident type"),
          else: Labels.incident_type(@editing.key)
      }
      on_close="/settings"
    >
      <.form for={@form} id="type-form" phx-change="validate_type" phx-submit="save_type">
        <div class="grid grid-cols-4 gap-x-3">
          <div class="col-span-3">
            <.input
              field={@form[:name]}
              type="text"
              label={gettext("Name")}
              placeholder={if IncidentType.builtin?(@editing), do: Labels.incident_type(@editing.key)}
              autocomplete="off"
            />
          </div>
          <.input
            field={@form[:icon]}
            type="text"
            label={gettext("Symbol (emoji)")}
            placeholder="❗"
            autocomplete="off"
          />
        </div>
        <p :if={IncidentType.builtin?(@editing)} class="mb-2 text-xs opacity-70">
          {gettext("Leave the name empty to use the translated default name.")}
        </p>
        <.input field={@form[:position]} type="number" label={gettext("Sort order")} />
        <.input
          field={@form[:active]}
          type="checkbox"
          label={gettext("Can be chosen for new incidents")}
        />
        <div class="mt-2 flex items-center gap-2 border-t border-base-300 pt-4">
          <button
            type="submit"
            id="save-type"
            class="rounded-lg bg-red-600 px-5 py-2 font-semibold text-white shadow-sm transition hover:bg-red-700 active:scale-95"
          >
            {gettext("Save")}
          </button>
          <.link
            patch={~p"/settings"}
            class="rounded-lg px-4 py-2 font-medium transition hover:bg-base-200"
          >
            {gettext("Cancel")}
          </.link>
        </div>
      </.form>
    </.modal>
    """
  end

  attr :form, :any, required: true
  attr :incident_types, :list, required: true
  attr :tz_offset, :integer, required: true
  attr :stations, :list, required: true

  attr :backup, :map, required: true
  attr :backup_dir, :string, required: true
  attr :locale, :string, required: true

  def settings_modal(assigns) do
    ~H"""
    <.modal id="settings-modal" title={gettext("Settings")}>
      <.link
        :if={EmergencyResponse.internet?()}
        href={~p"/access"}
        id="access-link"
        class="mb-4 flex items-center gap-2 rounded-lg border border-base-300 px-3 py-2.5 text-sm font-semibold transition hover:border-red-600"
      >
        <.icon name="hero-key" class="size-5" />
        {gettext("Access data: let another device or command post in")}
      </.link>
      <div
        id="device-settings"
        class="mb-4 flex flex-wrap items-center justify-between gap-3 border-b border-base-300 pb-4"
      >
        <span class="text-sm font-bold">{gettext("This device")}</span>
        <div class="flex items-center gap-3">
          <div
            class="flex overflow-hidden rounded-lg border border-base-300 text-sm font-semibold"
            role="group"
            aria-label="Sprache / Language"
          >
            <a
              :for={{locale, name} <- [{"de", "Deutsch"}, {"en", "English"}]}
              href={~p"/settings?locale=#{locale}"}
              id={"locale-#{locale}"}
              aria-current={@locale == locale && "true"}
              class={[
                "ers-tap grid place-items-center px-3 transition",
                if(@locale == locale,
                  do: "bg-base-content text-base-100",
                  else: "hover:bg-base-200"
                )
              ]}
            >
              {name}
            </a>
          </div>
          <Layouts.theme_toggle />
        </div>
      </div>
      <.form
        for={@form}
        id="settings-form"
        phx-change="validate_settings"
        phx-submit="save_settings"
      >
        <.input
          field={@form[:event_name]}
          type="text"
          label={gettext("Event")}
          placeholder={gettext("e.g. Storm 10.12.2026")}
        />

        <.input
          field={@form[:home_station_id]}
          type="select"
          label={gettext("This command post is in")}
          prompt={gettext("– one command post for all firehouses –")}
          options={for st <- @stations, do: {st.name, st.id}}
        />
        <.input
          field={@form[:report_email]}
          type="email"
          label={gettext("Mail address of the other command post (optional)")}
        />
        <.input
          field={@form[:cp_phone]}
          type="tel"
          label={gettext("Phone number of this command post, for SMS and calls from crews")}
          placeholder="+41 79 123 45 67"
        />
        <.input
          field={@form[:crew_closes_incidents]}
          type="checkbox"
          label={gettext("\"Job finished\" on a crew's phone closes the incident")}
        />
        <p class="-mt-1 mb-2 text-xs opacity-70">
          {gettext(
            "Only approved phones can report. Switch this off if only the command post should close incidents."
          )}
        </p>

        <h3 class="mt-4 mb-2 text-sm font-bold">{gettext("Map")}</h3>
        <.input field={@form[:map_enabled]} type="checkbox" label={gettext("Show map")} />
        <.input
          field={@form[:map_base]}
          type="select"
          label={gettext("Base map")}
          options={settings_bases()}
        />
        <div :if={@form[:map_base].value == "custom"}>
          <.input
            field={@form[:map_custom_url]}
            type="text"
            label={gettext("Tile URL (XYZ, Web Mercator)")}
            placeholder="https://wmts.geo.admin.ch/1.0.0/ch.swisstopo.landeskarte-farbe-10/default/current/3857/{z}/{x}/{y}.png"
          />
          <.input field={@form[:map_custom_attribution]} type="text" label={gettext("Attribution")} />
        </div>
        <.input
          field={@form[:map_overlay_url]}
          type="text"
          label={gettext("Overlay tile URL (optional, e.g. hazard map)")}
          placeholder="https://wmts.geo.admin.ch/1.0.0/<layer>/default/current/3857/{z}/{x}/{y}.png"
        />
        <.input
          field={@form[:map_overlay_opacity]}
          type="number"
          label={gettext("Overlay opacity (0–1)")}
          step="0.1"
          min="0"
          max="1"
        />
        <div class="grid grid-cols-3 gap-x-3">
          <.input
            field={@form[:map_lat]}
            type="number"
            step="any"
            label={gettext("Start latitude")}
          />
          <.input
            field={@form[:map_lon]}
            type="number"
            step="any"
            label={gettext("Start longitude")}
          />
          <.input field={@form[:map_zoom]} type="number" min="1" max="20" label={gettext("Zoom")} />
        </div>
        <button
          type="button"
          id="use-map-view"
          phx-click="use_map_view"
          class="mb-3 text-sm font-medium text-sky-700 hover:underline dark:text-sky-400"
        >
          <.icon name="hero-viewfinder-circle-micro" class="size-4" />
          {gettext("Use the current map view as start view")}
        </button>
        <.input
          field={@form[:geocoder]}
          type="select"
          label={gettext("Address search")}
          options={settings_geocoders()}
        />

        <div class="mt-2 flex gap-2 border-t border-base-300 pt-4">
          <button
            type="submit"
            id="save-settings"
            class="rounded-lg bg-red-600 px-5 py-2 font-semibold text-white shadow-sm transition hover:bg-red-700 active:scale-95"
          >
            {gettext("Save")}
          </button>
          <.link patch={~p"/"} class="rounded-lg px-4 py-2 font-medium transition hover:bg-base-200">
            {gettext("Cancel")}
          </.link>
        </div>
      </.form>

      <div class="mt-6 space-y-2 border-t border-base-300 pt-4 text-sm">
        <h3 class="font-bold">{gettext("Firehouses")}</h3>
        <ul class="divide-y divide-base-200 rounded-lg border border-base-300">
          <li :for={station <- @stations} class="flex items-center justify-between gap-2 px-3 py-2">
            <span>
              <span class="font-medium">{station.name}</span>
              <span :if={station.address != ""} class="opacity-60">· {station.address}</span>
              <span :if={is_nil(station.lat)} class="text-xs text-amber-600">
                · {gettext("no map location")}
              </span>
            </span>
            <.link patch={~p"/stations/#{station.id}"} class="ers-btn-ghost">
              <.icon name="hero-pencil-square-micro" class="size-4" />
            </.link>
          </li>
        </ul>
        <div class="flex flex-wrap gap-2">
          <.link patch={~p"/stations/new"} class="ers-btn-outline">
            <.icon name="hero-plus-micro" class="size-4" /> {gettext("Firehouse")}
          </.link>
          <.link navigate={~p"/people"} class="ers-btn-outline">
            <.icon name="hero-users-micro" class="size-4" /> {gettext("Manage AdF")}
          </.link>
        </div>
      </div>

      <div class="mt-6 space-y-2 border-t border-base-300 pt-4 text-sm">
        <h3 class="font-bold">{gettext("Incident types")}</h3>
        <ul
          id="incident-types"
          class="divide-y divide-base-200 rounded-lg border border-base-300"
        >
          <li
            :for={type <- @incident_types}
            id={"type-#{type.id}"}
            class="flex items-center justify-between gap-2 px-3 py-1.5"
          >
            <span class={!type.active && "opacity-50"}>
              {Labels.type_icon(type.key)}
              <span class="font-medium">{Labels.incident_type(type.key)}</span>
              <span :if={!type.active}>· {gettext("hidden")}</span>
            </span>
            <.link
              patch={~p"/types/#{type.id}"}
              id={"edit-type-#{type.id}"}
              class="ers-btn-ghost"
              aria-label={gettext("Edit %{name}", name: Labels.incident_type(type.key))}
            >
              <.icon name="hero-pencil-square-micro" class="size-4" />
            </.link>
          </li>
        </ul>
        <.link patch={~p"/types/new"} id="new-type" class="ers-btn-outline">
          <.icon name="hero-plus-micro" class="size-4" /> {gettext("Incident type")}
        </.link>
      </div>

      <div class="mt-6 space-y-3 border-t border-base-300 pt-4 text-sm">
        <h3 class="font-bold">{gettext("Export")}</h3>
        <div class="flex flex-wrap gap-2">
          <a href={~p"/export/journal.csv?tz=#{@tz_offset}"} class="ers-btn-outline">
            <.icon name="hero-arrow-down-tray-micro" class="size-4" /> {gettext("Journal (CSV)")}
          </a>
          <a href={~p"/export/incidents.csv?tz=#{@tz_offset}"} class="ers-btn-outline">
            <.icon name="hero-arrow-down-tray-micro" class="size-4" /> {gettext("Incidents (CSV)")}
          </a>
        </div>

        <h3 class="pt-2 font-bold">{gettext("Backup")}</h3>
        <p id="backup-status" class={["break-words", !@backup.error && "opacity-70"]}>
          <%= cond do %>
            <% is_nil(@backup_dir) -> %>
              {gettext("Switched off.")}
            <% @backup.error -> %>
              <span class="font-semibold text-red-600">
                {gettext("Failed: %{reason}", reason: @backup.error)}
              </span>
              ({@backup_dir})
            <% @backup.at -> %>
              {gettext("Last backup %{time} in %{dir}",
                time: Labels.date_time(@backup.at, @tz_offset),
                dir: @backup_dir
              )}
            <% true -> %>
              {gettext("The first backup is about to be written to %{dir}.", dir: @backup_dir)}
          <% end %>
        </p>

        <a
          href={~p"/export/backup.db"}
          id="download-backup"
          class="ers-btn-outline"
        >
          <.icon name="hero-arrow-down-tray-micro" class="size-4" /> {gettext("Download copy")}
        </a>
        <p class="opacity-70">
          {gettext(
            "The whole board as a file, to continue with it on another computer. It contains names and phone numbers."
          )}
        </p>

        <h3 class="pt-2 font-bold text-red-600">{gettext("End event")}</h3>
        <p class="opacity-70">
          {gettext(
            "Deletes all incidents and the journal and sets all teams to available. Teams are kept. Export first!"
          )}
          <span :if={@backup_dir}>
            {gettext("The current state is archived in the backup folder beforehand.")}
          </span>
        </p>
        <button
          type="button"
          id="reset-event"
          phx-click="reset_event"
          data-confirm={
            gettext("Really delete all incidents and the whole journal? This cannot be undone.")
          }
          class="rounded-lg border border-red-600 px-3 py-1.5 font-semibold text-red-600 transition hover:bg-red-600 hover:text-white"
        >
          {gettext("Reset board")}
        </button>

        <div :if={EmergencyResponseWeb.Plugs.RequirePin.login_required?()} class="pt-2">
          <.link href={~p"/logout"} method="delete" class="text-sm opacity-70 hover:underline">
            {gettext("Log out this device")}
          </.link>
        </div>
      </div>
    </.modal>
    """
  end
end
