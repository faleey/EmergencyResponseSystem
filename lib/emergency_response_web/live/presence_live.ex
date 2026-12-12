defmodule EmergencyResponseWeb.PresenceLive do
  @moduledoc """
  Check-in for a firehouse (meant for a tablet at each firehouse) and the
  personnel (AdF) list. AdF tap their name when they arrive; the person in
  charge places them in a vehicle or group crew.
  """
  use EmergencyResponseWeb, :live_view

  import EmergencyResponseWeb.BoardComponents, only: [modal: 1]

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.{Member, Station}
  alias EmergencyResponseWeb.{JoinLink, Labels}

  @impl true
  def mount(_params, _session, socket) do
    connect_params = if connected?(socket), do: get_connect_params(socket) || %{}, else: %{}
    if connected?(socket), do: Operations.subscribe()

    socket =
      socket
      |> assign(
        actor: connect_params |> Map.get("user_name", "") |> to_string() |> String.trim(),
        tz_offset: tz_offset(connect_params),
        search: "",
        station: nil,
        join_url: nil,
        editing: nil,
        member_form: nil,
        import_form: to_form(%{"text" => "", "home_station_id" => ""}, as: :import)
      )
      |> load()

    {:ok, socket}
  end

  @impl true
  def handle_params(params, uri, socket) do
    {:noreply, socket |> assign(uri: uri) |> apply_action(socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    %{stations: stations, settings: settings} = socket.assigns

    case Enum.find(stations, &(&1.id == settings.home_station_id)) || List.first(stations) do
      nil -> push_navigate(socket, to: ~p"/settings")
      station -> push_patch(socket, to: ~p"/presence/#{station.id}")
    end
  end

  defp apply_action(socket, action, %{"station_id" => id}) when action in [:station, :qr] do
    home_id = socket.assigns.settings.home_station_id

    case Enum.find(socket.assigns.stations, &(to_string(&1.id) == id)) do
      nil ->
        push_patch(socket, to: ~p"/presence")

      # Phones in another firehouse's network cannot reach this computer.
      station when action == :qr and station.id != home_id and home_id != nil ->
        push_patch(socket, to: ~p"/presence/#{station.id}")

      station ->
        assign(socket,
          station: station,
          join_url:
            JoinLink.url(socket.assigns.uri, JoinLink.token(station), socket.assigns.locale),
          page_title: gettext("Check-in %{station}", station: station.name)
        )
    end
  end

  defp apply_action(socket, :people, _params) do
    assign(socket, station: nil, page_title: gettext("AdF"))
  end

  @impl true
  def handle_info({Operations, {:changed, _meta}}, socket) do
    {:noreply, socket |> load() |> refresh_station()}
  end

  # Keeps name and QR code current when they change on another device.
  defp refresh_station(%{assigns: %{station: %Station{id: id}}} = socket) do
    case Enum.find(socket.assigns.stations, &(&1.id == id)) do
      nil ->
        push_navigate(socket, to: ~p"/presence")

      station ->
        assign(socket,
          station: station,
          join_url:
            JoinLink.url(socket.assigns.uri, JoinLink.token(station), socket.assigns.locale)
        )
    end
  end

  defp refresh_station(socket), do: socket

  ## Check-in

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, assign(socket, search: String.trim(q))}
  end

  def handle_event("check_in", %{"id" => id}, socket) do
    with_member(socket, id, &Operations.check_in(&1, socket.assigns.station.id, actor(socket)))
  end

  def handle_event("check_out", %{"id" => id}, socket) do
    with_member(socket, id, &Operations.check_out(&1, actor(socket)))
  end

  def handle_event("place", %{"member_id" => id, "team_id" => team_id}, socket) do
    team_id = if team_id == "", do: nil, else: String.to_integer(team_id)
    with_member(socket, id, &Operations.place_member(&1, team_id, actor(socket)))
  end

  def handle_event("approve_phone", %{"id" => id}, socket) do
    # Already decided on another device or withdrawn: nothing left to do.
    _ = Operations.approve_phone(String.to_integer(id), actor(socket))
    {:noreply, socket}
  end

  def handle_event("remove_phone", %{"id" => id}, socket) do
    _ = Operations.remove_phone(String.to_integer(id), actor(socket))
    {:noreply, socket}
  end

  def handle_event("renew_qr", _params, socket) do
    case Operations.renew_join_token(socket.assigns.station, actor(socket)) do
      {:ok, _} -> {:noreply, put_flash(socket, :info, gettext("New QR code created."))}
      {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  ## Personnel management

  def handle_event(
        "import",
        %{"import" => %{"text" => text, "home_station_id" => station_id}},
        socket
      ) do
    station_id = if station_id == "", do: nil, else: String.to_integer(station_id)

    case Operations.import_members(text, station_id, actor(socket)) do
      {:ok, count} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("%{count} AdF added", count: count))
         |> assign(
           import_form:
             to_form(%{"text" => "", "home_station_id" => to_string(station_id || "")},
               as: :import
             )
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  def handle_event("edit_member", %{"id" => id}, socket) do
    case Operations.get_member(String.to_integer(id)) do
      nil ->
        {:noreply, socket}

      member ->
        {:noreply,
         assign(socket, editing: member, member_form: to_form(Operations.change_member(member)))}
    end
  end

  def handle_event("close_member", _params, socket) do
    {:noreply, assign(socket, editing: nil, member_form: nil)}
  end

  def handle_event("validate_member", %{"member" => params}, socket) do
    changeset =
      socket.assigns.editing
      |> Operations.change_member(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, member_form: to_form(changeset))}
  end

  def handle_event("save_member", %{"member" => params}, socket) do
    case Operations.update_member(socket.assigns.editing, params, actor(socket)) do
      {:ok, _} -> {:noreply, assign(socket, editing: nil, member_form: nil)}
      {:error, changeset} -> {:noreply, assign(socket, member_form: to_form(changeset))}
    end
  end

  def handle_event("delete_member", _params, socket) do
    {:ok, _} = Operations.delete_member(socket.assigns.editing, actor(socket))
    {:noreply, assign(socket, editing: nil, member_form: nil)}
  end

  ## Helpers

  defp load(socket) do
    members = Operations.list_members()
    {pending, approved} = Enum.split_with(Operations.list_phones(), &is_nil(&1.approved_at))

    assign(socket,
      pending_phones: pending,
      # One per person
      phones: Map.new(approved, &{&1.member_id, &1}),
      settings: Operations.get_settings(),
      stations: Operations.list_stations(),
      members: members,
      teams: Operations.list_teams(),
      stats: Operations.stats()
    )
  end

  defp with_member(socket, id, fun) do
    case id |> String.to_integer() |> Operations.get_member() do
      nil ->
        {:noreply, socket}

      member ->
        case fun.(member) do
          {:ok, _} -> {:noreply, socket}
          {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Could not save."))}
        end
    end
  end

  # Tablets at a firehouse often have no personal name set.
  defp actor(%{assigns: %{actor: "", station: %Station{name: name}}}), do: "Check-in #{name}"
  defp actor(%{assigns: %{actor: actor}}), do: actor

  defp tz_offset(%{"tz_offset" => offset}) when is_integer(offset) and offset in -840..840,
    do: offset

  defp tz_offset(_), do: 0

  defp matches?(_member, ""), do: true

  defp matches?(%Member{} = m, q) do
    q = String.downcase(q)

    Enum.any?([m.name, m.rank, m.function], &String.contains?(String.downcase(&1), q))
  end

  # Template helpers
  defp remote?(assigns), do: Operations.remote_station?(assigns.station, assigns.settings)

  defp present_here(assigns),
    do: Enum.filter(assigns.members, &(&1.present_station_id == assigns.station.id))

  defp present_elsewhere(assigns) do
    Enum.filter(assigns.members, fn m ->
      m.present_station_id && m.present_station_id != assigns.station.id &&
        matches?(m, assigns.search)
    end)
  end

  defp absent(assigns) do
    assigns.members
    |> Enum.filter(
      &(&1.active and is_nil(&1.present_station_id) and matches?(&1, assigns.search))
    )
    # People of this firehouse first.
    |> Enum.sort_by(&{&1.home_station_id != assigns.station.id, &1.name})
  end

  # Teams of this firehouse first.
  defp team_options(assigns) do
    assigns.teams
    |> Enum.sort_by(&{&1.station_id != assigns.station.id, &1.position, &1.name})
    |> Enum.map(&{"#{&1.name}#{station_suffix(&1, assigns.station)}", &1.id})
  end

  defp station_suffix(%{station: %Station{id: id}}, %Station{id: id}), do: ""
  defp station_suffix(%{station: %Station{short: short}}, _) when short != "", do: " (#{short})"
  defp station_suffix(%{station: %Station{name: name}}, _), do: " (#{name})"
  defp station_suffix(_, _), do: ""
end
