defmodule EmergencyResponseWeb.ReportLive do
  @moduledoc """
  Reports between two command posts that are not connected with each other.

  `:send` shows this command post's situation report to read out or mail.
  `:receive` records the report of the other one: paste the mail to fill the
  form, or fill it in by hand while on the phone.
  """
  use EmergencyResponseWeb, :live_view

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.{Station, StationReport, Team}
  alias EmergencyResponseWeb.{Labels, SituationReport}

  @impl true
  def mount(_params, _session, socket) do
    connect_params = if connected?(socket), do: get_connect_params(socket) || %{}, else: %{}
    if connected?(socket), do: Operations.subscribe()

    {:ok,
     socket
     |> assign(
       actor: connect_params |> Map.get("user_name", "") |> to_string() |> String.trim(),
       tz_offset: tz_offset(connect_params),
       note: "",
       station: nil,
       form: nil,
       rows: [],
       mail_text: "",
       warnings: [],
       reports: []
     )
     |> load()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :send, _params) do
    socket |> assign(page_title: gettext("Send report")) |> build_text()
  end

  defp apply_action(socket, :receive, params) do
    remote = socket.assigns.remote_stations
    station = Enum.find(remote, &(to_string(&1.id) == params["station"])) || List.first(remote)
    socket |> assign(page_title: gettext("Record report")) |> open_form(station)
  end

  @impl true
  def handle_info({Operations, {:changed, _meta}}, socket) do
    socket = load(socket)

    # The receive form is left alone: somebody may be typing in it.
    if socket.assigns.live_action == :send,
      do: {:noreply, build_text(socket)},
      else: {:noreply, load_reports(socket)}
  end

  ## Send

  @impl true
  def handle_event("note", %{"note" => note}, socket) do
    {:noreply, socket |> assign(note: note) |> build_text()}
  end

  def handle_event("log_sent", _params, %{assigns: %{home: %Station{} = home}} = socket) do
    case Operations.log_report_sent(home, socket.assigns.numbers, socket.assigns.actor) do
      {:ok, _} -> {:noreply, put_flash(socket, :info, gettext("Noted in the journal."))}
      {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  ## Receive

  def handle_event("read_mail", %{"text" => text}, socket) do
    with {:ok, parsed} <- SituationReport.parse(text),
         %Station{} = station <- find_station(socket, parsed.station) do
      {:noreply, socket |> open_form(station) |> assign(mail_text: text) |> fill_from(parsed)}
    else
      :error ->
        {:noreply,
         socket
         |> assign(mail_text: text)
         |> put_flash(:error, gettext("No situation report found in this text."))}

      nil ->
        {:noreply,
         socket
         |> assign(mail_text: text)
         |> put_flash(:error, gettext("This report is not from another firehouse on your list."))}
    end
  end

  def handle_event("validate", params, socket) do
    {:noreply, keep_input(socket, params)}
  end

  def handle_event("add_unit", _params, socket) do
    row = %{team_id: nil, name: "", status: "available", members: 0, incident: nil, crew?: false}
    {:noreply, update(socket, :rows, &(&1 ++ [row]))}
  end

  def handle_event("save", params, socket) do
    socket = keep_input(socket, params)
    %{station: station, actor: actor, rows: rows, mail_text: text} = socket.assigns

    attrs =
      params
      |> Map.get("station_report", %{})
      |> Map.merge(%{
        "text" => text,
        "reported_at" => socket.assigns.reported_at || DateTime.utc_now(:second)
      })

    units = Enum.reject(rows, &(is_nil(&1.team_id) and &1.name == ""))

    case Operations.record_report(station, attrs, units, actor) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Report from %{station} recorded", station: station.name))
         |> push_navigate(to: ~p"/")}

      {:error, %Ecto.Changeset{data: %StationReport{}} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  ## Helpers

  defp load(socket) do
    settings = Operations.get_settings()
    stations = Operations.list_stations()

    assign(socket,
      settings: settings,
      home: Enum.find(stations, &(&1.id == settings.home_station_id)),
      remote_stations: Enum.filter(stations, &Operations.remote_station?(&1, settings))
    )
  end

  defp build_text(%{assigns: %{home: nil}} = socket), do: assign(socket, text: nil, numbers: nil)

  defp build_text(socket) do
    %{home: home, settings: settings, tz_offset: tz} = socket.assigns
    here = Enum.filter(Operations.list_members(), &(&1.present_station_id == home.id))
    numbers = %{present: length(here), free: Enum.count(here, &is_nil(&1.team_id))}

    text =
      SituationReport.build(
        Map.merge(numbers, %{
          station: home,
          event_name: settings.event_name,
          at: Labels.date_time(DateTime.utc_now(), tz),
          reporter: socket.assigns.actor,
          teams: Enum.filter(Operations.list_teams(), &(&1.station_id == home.id)),
          incidents: Operations.list_incidents(:active),
          note: socket.assigns.note
        })
      )

    assign(socket, text: text, numbers: numbers)
  end

  defp open_form(socket, nil), do: assign(socket, station: nil)

  defp open_form(socket, station) do
    latest = Map.get(Operations.latest_reports(), station.id)

    attrs = %{
      "present" => (latest && latest.present) || 0,
      "free" => (latest && latest.free) || 0,
      "reporter" => (latest && latest.reporter) || "",
      "channel" => "phone"
    }

    rows =
      for t <- Operations.list_teams(), t.station_id == station.id do
        %{
          team_id: t.id,
          name: t.name,
          status: t.status,
          members: Team.strength(t),
          incident: t.incident,
          crew?: t.crew != []
        }
      end

    socket
    |> assign(
      station: station,
      rows: rows,
      reported_at: nil,
      mail_text: "",
      warnings: [],
      form: to_form(Operations.change_report(attrs))
    )
    |> load_reports()
  end

  defp load_reports(%{assigns: %{station: %Station{} = station}} = socket),
    do: assign(socket, reports: Operations.list_reports(station))

  defp load_reports(socket), do: socket

  defp fill_from(socket, parsed) do
    reported_at = parsed.at && to_utc(parsed.at, socket.assigns.tz_offset)
    by_name = Map.new(parsed.units, &{key(&1.name), &1})
    known = MapSet.new(socket.assigns.rows, &key(&1.name))

    rows =
      for row <- socket.assigns.rows do
        case Map.get(by_name, key(row.name)) do
          nil ->
            row

          # We sent this unit to an incident and the report does not know yet:
          # do not pull it off the incident.
          %{status: status} = unit
          when row.incident != nil and status in ["available", "unavailable"] ->
            %{row | members: unit.members}

          unit ->
            %{row | status: unit.status, members: unit.members}
        end
      end

    new_rows =
      for unit <- parsed.units, not MapSet.member?(known, key(unit.name)) do
        %{
          team_id: nil,
          name: unit.name,
          status: unit.status,
          members: unit.members,
          incident: nil,
          crew?: false
        }
      end

    attrs = %{
      "present" => parsed.present,
      "free" => parsed.free,
      "reporter" => parsed.reporter,
      "note" => parsed.note,
      "channel" => "mail"
    }

    assign(socket,
      rows: rows ++ new_rows,
      reported_at: reported_at,
      warnings:
        warnings(socket.assigns.rows, by_name, reported_at, List.first(socket.assigns.reports)),
      form: to_form(Operations.change_report(attrs))
    )
  end

  defp warnings(rows, by_name, reported_at, latest) do
    kept =
      for row <- rows,
          row.incident != nil,
          unit = Map.get(by_name, key(row.name)),
          unit.status in ["available", "unavailable"] do
        gettext(
          "%{team} is on incident #%{number} here but reported as \"%{status}\". It stays on the incident.",
          team: row.name,
          number: row.incident.number,
          status: Labels.team_status(unit.status)
        )
      end

    missing = for row <- rows, not Map.has_key?(by_name, key(row.name)), do: row.name

    [
      reported_at && latest && DateTime.compare(reported_at, latest.reported_at) != :gt &&
        gettext("This report is not newer than the last one recorded."),
      missing != [] &&
        gettext("Not in the report, left unchanged: %{teams}", teams: Enum.join(missing, ", "))
      | kept
    ]
    |> Enum.filter(&is_binary/1)
  end

  # Takes over what is typed in the form, so adding a row does not lose it.
  defp keep_input(socket, params) do
    units = Map.get(params, "units", %{})

    rows =
      socket.assigns.rows
      |> Enum.with_index()
      |> Enum.map(fn {row, idx} ->
        input = Map.get(units, to_string(idx), %{})
        status = input["status"]

        %{
          row
          | name: if(row.team_id, do: row.name, else: String.trim(input["name"] || row.name)),
            status: if(status in Team.statuses(), do: status, else: row.status),
            members: count(input["members"], row.members)
        }
      end)

    changeset =
      params
      |> Map.get("station_report", %{})
      |> Map.put("reported_at", DateTime.utc_now())
      |> Operations.change_report()
      |> Map.put(:action, :validate)

    assign(socket, rows: rows, form: to_form(changeset))
  end

  defp count(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n in 0..999 -> n
      _ -> default
    end
  end

  defp count(_, default), do: default

  defp find_station(socket, name),
    do: Enum.find(socket.assigns.remote_stations, &(key(&1.name) == key(name)))

  defp key(name), do: name |> String.downcase() |> String.split() |> Enum.join(" ")

  defp to_utc(naive, offset),
    do: naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.add(-offset, :minute)

  defp mailto(settings, station, text) do
    encode = fn value -> URI.encode(value, &URI.char_unreserved?/1) end
    body = String.replace(text, "\n", "\r\n")

    "mailto:#{settings.report_email}?subject=#{encode.("Lagemeldung #{station.name}")}&body=#{encode.(body)}"
  end

  defp tz_offset(%{"tz_offset" => o}) when is_integer(o) and o in -840..840, do: o
  defp tz_offset(_), do: 0
end
