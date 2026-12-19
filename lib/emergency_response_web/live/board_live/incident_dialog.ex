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

  @fields ~w(title type priority status address lat lon contact description)a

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
      conflicts: [],
      more: false,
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
          conflicts: [],
          more: true,
          geo_results: [],
          geo_status: nil
        )
    end
  end

  def refresh(%{assigns: %{live_action: :edit_incident, editing: %Incident{id: id}}} = socket) do
    socket = assign(socket, incident_journal: Operations.list_journal(incident_id: id, limit: 50))

    case Operations.get_incident(id) do
      nil -> socket
      current -> rebase(socket, current)
    end
  end

  def refresh(socket), do: socket

  ## Events

  def handle_event("validate_incident", %{"incident" => params}, socket) do
    {_conflict?, socket} = receive_form(socket, params)
    {:noreply, update(socket, :form, &to_form(%{&1.source | action: :validate}))}
  end

  def handle_event("save_incident", %{"incident" => params}, socket) do
    case receive_form(socket, params) do
      # Shown for the first time: saving needs another, informed click.
      {true, socket} -> {:noreply, socket}
      {false, socket} -> save(socket)
    end
  end

  def handle_event("toggle_more", _params, socket), do: {:noreply, update(socket, :more, &(!&1))}

  def handle_event("use_theirs", %{"field" => field}, socket) do
    fields = if field in ["lat", "lon"], do: ["lat", "lon"], else: [field]
    %{editing: incident, form: form} = socket.assigns
    params = Map.drop(form.params || %{}, fields)

    {:noreply,
     socket
     |> assign(form: to_form(Operations.change_incident(incident, params)))
     |> update(:conflicts, &Enum.reject(&1, fn f -> to_string(f) in fields end))
     |> then(&if("lat" in fields, do: show_location(&1, incident), else: &1))}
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

  # The map is the way out, so it has to be visible.
  def handle_async(:geocode, _failed, socket) do
    {:noreply, assign(socket, geo_results: [], geo_status: :error, more: true)}
  end

  ## Helpers

  # Takes over what the browser has sent. Returns whether it collides with changes the
  # form did not know about yet.
  defp receive_form(socket, params) do
    %{editing: current, initial_team_ids: current_team_ids} = socket.assigns
    team_ids = parse_ids(params["team_ids"])

    {seen, seen_team_ids} =
      case decode_base(params["base"], current, @fields) do
        {seen, base} -> {seen, parse_ids(base["team_ids"])}
        nil -> {current, base_team_ids(params["base"], current_team_ids)}
      end

    changeset = Operations.change_incident(seen, params)
    socket = assign(socket, form: to_form(changeset), selected_team_ids: team_ids)

    if seen == current and Enum.sort(seen_team_ids) == Enum.sort(current_team_ids) do
      {false, socket}
    else
      conflict? = Operations.conflicting_fields(seen, current, changeset.changes) != []
      socket = assign(socket, editing: seen, initial_team_ids: seen_team_ids)
      {conflict?, rebase(socket, current)}
    end
  end

  # The teams can differ although the incident itself has stayed the same.
  defp base_team_ids(text, default) do
    with true <- is_binary(text), {:ok, %{"team_ids" => ids}} <- Jason.decode(text) do
      parse_ids(ids)
    else
      _ -> default
    end
  end

  defp save(socket) do
    %{editing: incident, actor: actor, initial_team_ids: initial, selected_team_ids: team_ids} =
      socket.assigns

    params = socket.assigns.form.params

    result =
      case incident do
        %Incident{id: nil} ->
          Operations.create_incident(params, team_ids, actor)

        %Incident{} ->
          # Only touch assignments if this user changed them, so a parallel
          # assignment by someone else is not undone by saving a stale form.
          changed_ids = if Enum.sort(team_ids) != Enum.sort(initial), do: team_ids
          Operations.update_incident(incident, params, changed_ids, actor)
      end

    case result do
      {:ok, saved} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Incident #%{number} saved", number: saved.number))
         |> push_patch(to: ~p"/")}

      {:error, %Ecto.Changeset{} = changeset} ->
        # The mistake may be in one of the folded fields.
        {:noreply, assign(socket, form: to_form(changeset), more: true)}

      {:error, {:conflict, current}} ->
        {:noreply, rebase(socket, current)}

      {:error, :not_found} ->
        {:noreply, gone(socket, gettext("This incident no longer exists."))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  # Somebody else has changed the incident while the dialog is open. What this user has
  # not touched follows; what they have entered stays. Where both have changed the same
  # field, the dialog shows it, and saving then replaces the other entry knowingly.
  defp rebase(socket, %Incident{} = current) do
    %{editing: seen, form: form, initial_team_ids: initial, selected_team_ids: selected} =
      socket.assigns

    params = form.params || %{}
    changes = Operations.change_incident(seen, params).changes
    mine = own_params(params, changes)
    new_conflicts = Operations.conflicting_fields(seen, current, changes)
    team_ids = Enum.map(current.teams, & &1.id)

    moved? =
      {seen.lat, seen.lon} != {current.lat, current.lon} and
        not (Map.has_key?(changes, :lat) or Map.has_key?(changes, :lon))

    socket
    |> assign(
      editing: current,
      form: to_form(Operations.change_incident(current, mine)),
      conflicts: Enum.uniq(socket.assigns.conflicts ++ new_conflicts),
      initial_team_ids: team_ids,
      selected_team_ids: merge_ids(team_ids, initial, selected)
    )
    |> then(&if(moved?, do: show_location(&1, current), else: &1))
  end

  defp show_location(socket, %Incident{lat: lat, lon: lon}) when lat != nil and lon != nil,
    do: push_event(socket, "picker:set", %{lat: lat, lon: lon})

  defp show_location(socket, _incident), do: push_event(socket, "picker:clear", %{})

  defp base(incident, team_ids), do: encode_base(incident, @fields, %{team_ids: team_ids})

  # Latitude and longitude are one thing to the user.
  defp conflict_items(conflicts, incident) do
    conflicts
    |> Enum.map(&{to_string(&1), Labels.incident_field(to_string(&1)), their_value(incident, &1)})
    |> Enum.uniq_by(fn {_field, label, _value} -> label end)
  end

  defp their_value(_incident, field) when field in [:lat, :lon], do: nil

  defp their_value(incident, field),
    do: Labels.incident_value(to_string(field), Map.fetch!(incident, field))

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

  # The markup is in incident_dialog/*.html.heex.
  embed_templates "incident_dialog/*"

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
  attr :initial_team_ids, :list, required: true
  attr :incident_journal, :list, required: true
  attr :conflicts, :list, required: true, doc: "fields somebody else has changed as well"
  attr :more, :boolean, required: true, doc: "whether map, status and details are shown"
  attr :tz_offset, :integer, required: true

  def incident_modal(assigns)
end
