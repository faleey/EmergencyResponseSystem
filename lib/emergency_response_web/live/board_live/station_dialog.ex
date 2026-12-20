defmodule EmergencyResponseWeb.BoardLive.StationDialog do
  @moduledoc "Dialog for a firehouse, opened from the settings."
  use EmergencyResponseWeb, :html

  import Phoenix.LiveView
  import EmergencyResponseWeb.BoardComponents
  import EmergencyResponseWeb.BoardLive.Helpers

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.Station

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

  def refresh(socket), do: socket

  ## Events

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

      {:error, :not_found} ->
        {:noreply, gone(socket, gettext("This firehouse no longer exists."))}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("delete_station", _params, socket) do
    case Operations.delete_station(socket.assigns.editing, socket.assigns.actor) do
      {:ok, _} -> {:noreply, push_patch(socket, to: ~p"/settings")}
      {:error, _} -> {:noreply, gone(socket, gettext("This firehouse no longer exists."))}
    end
  end

  def handle_event("clear_station_location", _params, socket) do
    params = Map.merge(socket.assigns.form.params || %{}, %{"lat" => nil, "lon" => nil})

    {:noreply,
     socket
     |> assign(form: to_form(Operations.change_station(socket.assigns.editing, params)))
     |> push_event("picker:clear", %{})}
  end

  ## Template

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
            role="group"
            aria-label={
              gettext("Map: move it with the arrow keys, Enter sets the location in its middle")
            }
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
              class="ers-tap hover:underline"
            >
              {gettext("Remove location")}
            </button>
          </div>
        </div>
        <div class="flex items-center gap-2 border-t border-base-300 pt-4">
          <.button type="submit" id="save-station">
            {gettext("Save")}
          </.button>
          <.button patch={~p"/settings"} variant="quiet">
            {gettext("Cancel")}
          </.button>
          <.button
            :if={@live_action == :edit_station}
            type="button"
            id="delete-station"
            phx-click="delete_station"
            data-confirm={gettext("Remove this firehouse? Its units are kept without firehouse.")}
            variant="danger"
            class="ml-auto"
          >
            <.icon name="hero-trash-micro" class="size-4" /> {gettext("Remove")}
          </.button>
        </div>
      </.form>
    </.modal>
    """
  end
end
