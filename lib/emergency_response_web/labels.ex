defmodule EmergencyResponseWeb.Labels do
  @moduledoc """
  Translated labels, colours and formatting for statuses, incident types
  and journal entries. Everything shown to users that depends on an enum
  value goes through here, so translations live in one place.
  """
  use Gettext, backend: EmergencyResponseWeb.Gettext

  alias EmergencyResponse.Operations.{Incident, IncidentTypes, JournalEntry}

  ## Teams

  def team_status("available"), do: gettext("Available")
  def team_status("alerted"), do: gettext("Alerted")
  def team_status("en_route"), do: gettext("En route")
  def team_status("on_site"), do: gettext("On site")
  def team_status("break"), do: gettext("Break")
  def team_status("unavailable"), do: gettext("Out of service")
  def team_status(other), do: other

  @doc "Tailwind classes for a team status pill / button (kept literal for Tailwind's scanner)."
  def team_status_classes("available"), do: "bg-emerald-600 text-white"
  def team_status_classes("alerted"), do: "bg-amber-500 text-black"
  def team_status_classes("en_route"), do: "bg-sky-600 text-white"
  def team_status_classes("on_site"), do: "bg-violet-600 text-white"
  def team_status_classes("break"), do: "bg-teal-700 text-white"
  def team_status_classes(_), do: "bg-zinc-500 text-white"

  def team_status_border("available"), do: "border-l-emerald-600"
  def team_status_border("alerted"), do: "border-l-amber-500"
  def team_status_border("en_route"), do: "border-l-sky-600"
  def team_status_border("on_site"), do: "border-l-violet-600"
  def team_status_border("break"), do: "border-l-teal-700"
  def team_status_border(_), do: "border-l-zinc-500"

  def team_status_dot("available"), do: "bg-emerald-500"
  def team_status_dot("alerted"), do: "bg-amber-500"
  def team_status_dot("en_route"), do: "bg-sky-500"
  def team_status_dot("on_site"), do: "bg-violet-500"
  def team_status_dot("break"), do: "bg-teal-600"
  def team_status_dot(_), do: "bg-zinc-400"

  @doc "Hex colour for units on the big screen's map."
  def team_status_color("available"), do: "#059669"
  def team_status_color("alerted"), do: "#b45309"
  def team_status_color("en_route"), do: "#0284c7"
  def team_status_color("on_site"), do: "#7c3aed"
  def team_status_color("break"), do: "#0f766e"
  def team_status_color(_), do: "#71717a"

  def report_channel("phone"), do: gettext("by phone")
  def report_channel("mail"), do: gettext("by mail")
  def report_channel(other), do: other

  def feedback_kind("message"), do: gettext("Message")
  def feedback_kind("finished"), do: gettext("Job finished")
  def feedback_kind("support"), do: gettext("Support needed")
  def feedback_kind(other), do: other

  @doc "E.g. \"Support needed: second pump\"."
  def feedback_text(kind, note) when note in [nil, ""], do: feedback_kind(kind)
  def feedback_text(kind, note), do: "#{feedback_kind(kind)}: #{note}"

  @doc "Name of a team's field, as in the dialog."
  def team_field("name"), do: gettext("Name")
  def team_field("kind"), do: gettext("Kind")
  def team_field("station_id"), do: gettext("Firehouse")
  def team_field("callsign"), do: gettext("Call sign")
  def team_field("members"), do: gettext("Crew size (if no crew list)")
  def team_field("phone"), do: gettext("Phone / radio")
  def team_field("position"), do: gettext("Sort order")
  def team_field("note"), do: gettext("Note")
  def team_field("incident_id"), do: gettext("Incident")
  def team_field(other), do: other

  def team_kind("vehicle"), do: gettext("Vehicle")
  def team_kind("group"), do: gettext("Group")
  def team_kind(other), do: other

  def team_kind_icon("group"), do: "hero-user-group"
  def team_kind_icon(_), do: "hero-truck"

  ## Incidents

  def incident_status("open"), do: gettext("Open")
  def incident_status("assigned"), do: gettext("Assigned")
  def incident_status("in_progress"), do: gettext("In progress")
  def incident_status("done"), do: gettext("Done")
  def incident_status(other), do: other

  @doc "Without colour, as on incidents colour stands for the priority."
  def incident_status_classes("open"), do: "ring-1 ring-inset ring-current"
  def incident_status_classes("in_progress"), do: "bg-base-content text-base-100"
  def incident_status_classes(_), do: "bg-base-300"

  @doc "Name of an incident type: as set in the settings, else the translated default."
  def incident_type(key) do
    case IncidentTypes.get(key) do
      %{name: name} when name != "" -> name
      _ -> builtin_type(key)
    end
  end

  def type_icon(key) do
    case IncidentTypes.get(key) do
      %{icon: icon} when icon != "" -> icon
      _ -> "❗"
    end
  end

  defp builtin_type("recon"), do: gettext("Recon")
  defp builtin_type("water_building"), do: gettext("Water in building")
  defp builtin_type("flooding"), do: gettext("Flooding")
  defp builtin_type("storm"), do: gettext("Storm damage")
  defp builtin_type("tree"), do: gettext("Fallen tree")
  defp builtin_type("landslide"), do: gettext("Landslide / debris flow")
  defp builtin_type("roof"), do: gettext("Roof / hail damage")
  defp builtin_type("road"), do: gettext("Road blocked")
  defp builtin_type("protection"), do: gettext("Protection (sandbags)")
  defp builtin_type("rescue"), do: gettext("Person rescue")
  defp builtin_type("other"), do: gettext("Other")
  defp builtin_type(other), do: other

  def priority(1), do: gettext("High")
  def priority(2), do: gettext("Medium")
  def priority(3), do: gettext("Low")
  def priority(0), do: gettext("Unknown")
  def priority(other), do: to_string(other)

  def priority_border(1), do: "border-l-red-600"
  def priority_border(0), do: "border-l-fuchsia-700"
  def priority_border(2), do: "border-l-amber-500"
  def priority_border(_), do: "border-l-sky-600"

  def priority_classes(1), do: "bg-red-600 text-white"
  def priority_classes(0), do: "bg-fuchsia-700 text-white"
  def priority_classes(2), do: "bg-amber-500 text-black"
  def priority_classes(_), do: "bg-sky-600 text-white"

  @doc "Hex colour for map markers."
  def priority_color(1), do: "#dc2626"
  def priority_color(0), do: "#a21caf"
  def priority_color(2), do: "#f59e0b"
  def priority_color(_), do: "#0284c7"

  @doc "Title of an incident, falling back to its type when no title was entered."
  def incident_label(%Incident{title: title, type: type}), do: label(title, type)
  def incident_label(%{"title" => title, "type" => type}), do: label(title, type)

  defp label(title, type) when title in [nil, ""], do: incident_type(type)
  defp label(title, _type), do: title

  @doc "Next sensible status steps offered as quick buttons on an incident card."
  def incident_next_steps("open"), do: ["in_progress", "done"]
  def incident_next_steps("assigned"), do: ["in_progress", "done"]
  def incident_next_steps("in_progress"), do: ["done"]
  def incident_next_steps("done"), do: ["open"]
  def incident_next_steps(_), do: []

  def incident_step_label("open"), do: gettext("Reopen")
  def incident_step_label("in_progress"), do: gettext("Start work")
  def incident_step_label("done"), do: gettext("Close")
  def incident_step_label(other), do: incident_status(other)

  @doc "Name of an incident's field, as in the dialog."
  def incident_field("title"), do: gettext("Short description")
  def incident_field("type"), do: gettext("Type")
  def incident_field("priority"), do: gettext("Priority")
  def incident_field("address"), do: gettext("Address / location")
  def incident_field("contact"), do: gettext("Contact on site")
  def incident_field("description"), do: gettext("Details")
  def incident_field(field) when field in ["lat", "lon"], do: gettext("Location on the map")
  def incident_field(other), do: other

  def incident_value(_field, value) when value in [nil, ""], do: "–"
  def incident_value("type", value), do: incident_type(value)
  def incident_value("priority", value), do: priority(value)
  def incident_value(_field, value), do: to_string(value)

  ## Journal

  # Longer texts are shortened on the screen, but not in the export.
  @max_value 120

  @doc "Role of a login."
  def role("admin"), do: gettext("Board admin")
  def role("command_post"), do: gettext("Command post")
  def role(other), do: to_string(other)

  @doc "With `full: true` nothing is shortened."
  def journal_text(entry, opts \\ [])

  def journal_text(%JournalEntry{event: "note", note: note}, _opts), do: note

  def journal_text(%JournalEntry{event: "incident_updated", params: %{"changes" => c} = p}, opts) do
    max = if opts[:full], do: :infinity, else: @max_value
    "##{p["number"]} #{incident_label(p)}: #{changes_text(c, max)}"
  end

  # One line per kind of journal entry.
  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  def journal_text(%JournalEntry{event: event, params: p}, _opts) do
    case event do
      "incident_created" ->
        gettext("Incident #%{number} reported: %{title}",
          number: p["number"],
          title: incident_label(p)
        )

      "incident_status" ->
        gettext("#%{number} %{title}: %{from} → %{to}",
          number: p["number"],
          title: incident_label(p),
          from: incident_status(p["from"]),
          to: incident_status(p["to"])
        )

      "incident_priority" ->
        gettext("#%{number} %{title}: priority %{from} → %{to}",
          number: p["number"],
          title: incident_label(p),
          from: priority(p["from"]),
          to: priority(p["to"])
        )

      "incident_updated" ->
        gettext("#%{number} %{title}: details updated",
          number: p["number"],
          title: incident_label(p)
        )

      "incident_deleted" ->
        gettext("#%{number} %{title} deleted", number: p["number"], title: incident_label(p))

      "team_created" ->
        gettext("Team %{name} added", name: p["name"])

      "team_deleted" ->
        gettext("Team %{name} removed", name: p["name"])

      "team_status" ->
        gettext("%{name}: %{from} → %{to}",
          name: p["name"],
          from: team_status(p["from"]),
          to: team_status(p["to"])
        )

      "team_assigned" ->
        gettext("%{name} assigned to #%{number} %{title}",
          name: p["name"],
          number: p["number"],
          title: incident_label(p)
        )

      "team_released" ->
        gettext("%{name} released from #%{number}", name: p["name"], number: p["number"])

      "team_feedback" ->
        "#{p["name"]} – #{feedback_text(p["kind"], p["note"])}"

      # Reports between command posts no longer exist, but older journals contain them.
      "station_report" ->
        text =
          gettext(
            "Report from %{station} (%{channel}): %{present} AdF present, %{free} free, %{available} units available",
            station: p["station"],
            channel: report_channel(p["channel"]),
            present: p["present"],
            free: p["free"],
            available: p["available"]
          )

        [text, p["reporter"], p["note"]] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" – ")

      "report_sent" ->
        gettext("Situation report %{station} passed on: %{present} AdF present, %{free} free",
          station: p["station"],
          present: p["present"],
          free: p["free"]
        )

      "member_self_registered" ->
        gettext("%{name} added themselves to the AdF list", name: p["name"])

      "phone_approved" ->
        gettext("Phone of %{name} approved", name: p["name"])

      "phone_removed" ->
        gettext("Phone of %{name} turned down or disconnected", name: p["name"])

      "member_checked_in" ->
        gettext("%{name} reported in at %{station}", name: p["name"], station: p["station"])

      "member_checked_out" ->
        gettext("%{name} checked out (%{station})", name: p["name"], station: p["station"])

      "member_placed" ->
        gettext("%{name} joins crew %{team}", name: p["name"], team: p["team"])

      "member_unplaced" ->
        gettext("%{name} leaves crew %{team}", name: p["name"], team: p["team"])

      "team_leader" ->
        gettext("%{name} leads %{team}", name: p["name"], team: p["team"])

      "message_sent" ->
        if p["team"],
          do: gettext("Command post to %{team}: %{text}", team: p["team"], text: p["text"]),
          else: gettext("Announcement to everybody: %{text}", text: p["text"])

      "message_confirmed" ->
        gettext("%{team} has understood: %{text}", team: p["team"], text: p["text"])

      "announcement_ended" ->
        gettext("Announcement ended: %{text}", text: p["text"])

      "event_reset" ->
        gettext("Board reset – new journal started")

      "account_created" ->
        gettext("Login for %{name} created (%{role})", name: p["name"], role: role(p["role"]))

      "account_changed" ->
        gettext("Login of %{name} changed (%{role})", name: p["name"], role: role(p["role"]))

      "account_password_reset" ->
        gettext("New password for %{name}", name: p["name"])

      "account_deactivated" ->
        gettext("Login of %{name} deactivated", name: p["name"])

      "account_activated" ->
        gettext("Login of %{name} activated again", name: p["name"])

      "account_deleted" ->
        gettext("Login of %{name} deleted", name: p["name"])

      "device_link_created" ->
        gettext("Device link %{name} created", name: p["name"])

      "device_link_deleted" ->
        gettext("Device link %{name} withdrawn", name: p["name"])

      "standby_key_created" ->
        gettext("Standby key %{name} created", name: p["name"])

      "standby_key_deleted" ->
        gettext("Standby key %{name} withdrawn", name: p["name"])

      "standby_taken_over" ->
        gettext("Took over the server's state of %{time}", time: p["time"])

      other ->
        other
    end
  end

  defp changes_text(changes, max) do
    texts =
      for field <- ~w(title type address contact description), [from, to] <- [changes[field]] do
        from = field |> incident_value(from) |> shorten(max)
        to = field |> incident_value(to) |> shorten(max)
        "#{incident_field(field)}: #{from} → #{to}"
      end

    moved? = Map.has_key?(changes, "lat") or Map.has_key?(changes, "lon")
    Enum.join(texts ++ if(moved?, do: [gettext("location on the map changed")], else: []), "; ")
  end

  defp shorten(text, :infinity), do: text

  defp shorten(text, max),
    do: if(String.length(text) > max, do: String.slice(text, 0, max) <> "…", else: text)

  ## Time

  @doc "Formats a UTC datetime as HH:MM in the viewer's timezone (offset in minutes)."
  def clock(nil, _offset), do: ""

  def clock(%DateTime{} = dt, offset) do
    dt |> DateTime.add(offset || 0, :minute) |> Calendar.strftime("%H:%M")
  end

  @doc "The day of a UTC datetime in the viewer's timezone (offset in minutes)."
  def local_date(%DateTime{} = dt, offset) do
    dt |> DateTime.add(offset || 0, :minute) |> DateTime.to_date()
  end

  @doc ~S(A number of minutes, e.g. "45 min" or "2 h 05".)
  def duration(minutes) when minutes < 60, do: "#{minutes} min"

  def duration(minutes),
    do:
      "#{div(minutes, 60)} h #{minutes |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"

  def date_time(%DateTime{} = dt, offset) do
    dt |> DateTime.add(offset || 0, :minute) |> Calendar.strftime("%d.%m.%Y %H:%M")
  end

  @doc ~S(Elapsed time since `dt`, e.g. "12 min" or "2 h 05".)
  def age(%DateTime{} = dt, now \\ DateTime.utc_now()) do
    minutes = max(div(DateTime.diff(now, dt, :second), 60), 0)

    cond do
      minutes < 1 ->
        gettext("just now")

      minutes < 60 ->
        "#{minutes} min"

      true ->
        "#{div(minutes, 60)} h #{minutes |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
    end
  end
end
