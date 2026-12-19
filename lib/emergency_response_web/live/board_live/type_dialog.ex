defmodule EmergencyResponseWeb.BoardLive.TypeDialog do
  @moduledoc "Dialog for an incident type, opened from the settings."
  use EmergencyResponseWeb, :html

  import Phoenix.LiveView
  import EmergencyResponseWeb.BoardComponents
  import EmergencyResponseWeb.BoardLive.Helpers

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.IncidentType
  alias EmergencyResponseWeb.Labels

  ## Opening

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

  def refresh(socket), do: socket

  ## Events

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

  ## Template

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
          <.button type="submit" id="save-type">
            {gettext("Save")}
          </.button>
          <.button patch={~p"/settings"} variant="quiet">
            {gettext("Cancel")}
          </.button>
        </div>
      </.form>
    </.modal>
    """
  end
end
