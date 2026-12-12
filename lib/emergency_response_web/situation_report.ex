defmodule EmergencyResponseWeb.SituationReport do
  @moduledoc """
  The situation report one command post passes to the other by phone or mail.

  `build/1` writes it as plain text that can be read out; `parse/1` reads the
  same text back from a mail (also when forwarded or quoted). The text is always
  German, whatever language the sender's board uses, so both ends understand it.
  """

  alias EmergencyResponse.Operations.Team
  alias EmergencyResponseWeb.Labels

  @title "LAGEMELDUNG"

  @doc """
  Expects `:station`, `:event_name`, `:at` (text), `:reporter`, `:present`,
  `:free`, `:teams`, `:incidents` and `:note`.
  """
  def build(r) do
    Gettext.with_locale(EmergencyResponseWeb.Gettext, "de", fn ->
      [
        "#{@title} #{r.station.name}",
        r.event_name != "" && "Ereignis: #{r.event_name}",
        "Stand: #{r.at}",
        r.reporter != "" && "Gemeldet von: #{r.reporter}",
        "",
        "AdF anwesend: #{r.present}",
        "AdF frei: #{r.free}",
        "",
        "EINHEITEN",
        if(r.teams == [], do: "keine", else: Enum.map(r.teams, &unit_line/1)),
        "",
        "OFFENE EINSÄTZE",
        if(r.incidents == [], do: "keine", else: Enum.map(r.incidents, &incident_line/1)),
        r.note != "" && ["", "Bemerkung: #{one_line(r.note)}"]
      ]
      |> List.flatten()
      |> Enum.filter(&is_binary/1)
      |> Enum.join("\n")
    end)
  end

  defp unit_line(team) do
    "- #{team.name}: #{Labels.team_status(team.status)}, #{Team.strength(team)} AdF"
  end

  defp incident_line(i) do
    place = if i.address == "", do: "", else: ", #{i.address}"
    teams = if i.teams == [], do: "", else: " (#{Enum.map_join(i.teams, ", ", & &1.name)})"

    "##{i.number} #{Labels.incident_label(i)}#{place} – #{Labels.incident_status(i.status)}#{teams}"
  end

  defp one_line(text), do: text |> String.split() |> Enum.join(" ")

  @doc """
  Returns `{:ok, map}` with `:station` (name), `:at` (NaiveDateTime or nil),
  `:reporter`, `:present`, `:free`, `:note` and `:units`
  (`%{name:, status:, members:}`), or `:error` if this is not a situation report.
  """
  def parse(text) when is_binary(text) do
    lines =
      text
      |> String.replace(" ", " ")
      |> String.split(~r/\R/u)
      # Quote marks of replied or forwarded mails.
      |> Enum.map(&(&1 |> String.replace(~r/^[>\s]+/u, "") |> String.trim()))

    case Enum.drop_while(lines, &(not String.starts_with?(&1, @title <> " "))) do
      [] ->
        :error

      [title | rest] ->
        {:ok,
         %{
           station: title |> String.replace_prefix(@title, "") |> String.trim(),
           at: rest |> value("Stand") |> parse_time(),
           reporter: value(rest, "Gemeldet von"),
           present: rest |> value("AdF anwesend") |> parse_count(),
           free: rest |> value("AdF frei") |> parse_count(),
           note: value(rest, "Bemerkung"),
           units: Enum.flat_map(rest, &parse_unit/1)
         }}
    end
  end

  defp value(lines, key) do
    Enum.find_value(lines, "", fn line ->
      if String.starts_with?(line, key <> ":"),
        do: line |> String.replace_prefix(key <> ":", "") |> String.trim()
    end)
  end

  defp parse_count(value) do
    case Integer.parse(value) do
      {n, _} when n >= 0 -> n
      _ -> 0
    end
  end

  defp parse_time(value) do
    with [_, d, m, y, h, min] <- Regex.run(~r/^(\d\d)\.(\d\d)\.(\d{4}) (\d\d):(\d\d)/, value),
         {:ok, time} <- NaiveDateTime.from_iso8601("#{y}-#{m}-#{d}T#{h}:#{min}:00") do
      time
    else
      _ -> nil
    end
  end

  defp parse_unit(line) do
    with [_, name, label, count] <-
           Regex.run(~r/^[-–•*]\s*(.+):\s*([^:,]+),\s*(\d+)\s*AdF$/u, line),
         status when status != nil <- status_from_label(label) do
      [%{name: String.trim(name), status: status, members: String.to_integer(count)}]
    else
      _ -> []
    end
  end

  defp status_from_label(label) do
    Gettext.with_locale(EmergencyResponseWeb.Gettext, "de", fn ->
      Enum.find(Team.statuses(), &(Labels.team_status(&1) == String.trim(label)))
    end)
  end
end
