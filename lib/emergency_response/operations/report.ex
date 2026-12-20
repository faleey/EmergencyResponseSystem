defmodule EmergencyResponse.Operations.Report do
  @moduledoc """
  The event in figures, for the report after it: every incident with its times, the
  units that worked on it and for how long, and what was reported about it.

  An incident only knows the units that are on it now, and none once it is closed. Who
  was on it, from when to when, is in the journal (`team_assigned`, `team_released`),
  from which this is put together. So it has to be made before "Reset board", which
  deletes incidents and journal.
  """
  alias EmergencyResponse.{Operations, Repo}
  alias EmergencyResponse.Operations.JournalEntry

  @doc """
  The report as of `now`:

    * `settings`, `from` and `to` (first and last journal entry, nil without any)
    * `incidents`: by number, each `%{incident:, deployments:, on_site_at:, minutes:,
      reports:}`. A deployment is `%{unit:, from:, to:, minutes:}`; `to` is nil while
      the unit is on it, and its minutes then count up to `now`. `minutes` of the
      incident is from the report to its closing, nil while it is open. `reports` are
      the journal's notes and the crews' feedback about it.
    * `deleted`: journal entries of incidents that were deleted
    * `totals`: `%{incidents:, done:, by_type: [{type, count}], units:, unit_minutes:,
      people:}`, the latter being the people who checked in
  """
  def build(now \\ DateTime.utc_now(:second)) do
    {:ok, report} =
      Repo.transact(
        fn ->
          {:ok,
           report(
             Operations.get_settings(),
             Operations.list_incidents(:all),
             Operations.all_journal(),
             now
           )}
        end,
        mode: :deferred
      )

    report
  end

  defp report(settings, incidents, journal, now) do
    deployments = deployments(journal, now)
    on_site = first_on_site(journal)
    reports = Enum.filter(journal, &(&1.incident_id && &1.event in ["note", "team_feedback"]))
    reports = Enum.group_by(reports, & &1.incident_id)

    rows =
      for incident <- Enum.sort_by(incidents, & &1.number) do
        %{
          incident: incident,
          deployments: Map.get(deployments, incident.id, []),
          on_site_at: on_site[incident.id],
          minutes: incident.closed_at && minutes(incident.inserted_at, incident.closed_at),
          reports: Map.get(reports, incident.id, [])
        }
      end

    all = deployments |> Map.values() |> List.flatten()

    %{
      settings: settings,
      from: journal |> List.first() |> inserted_at(),
      to: journal |> List.last() |> inserted_at(),
      now: now,
      incidents: rows,
      deleted: Enum.filter(journal, &(&1.event == "incident_deleted")),
      totals: %{
        incidents: length(incidents),
        done: Enum.count(incidents, &(&1.status == "done")),
        by_type:
          incidents
          |> Enum.frequencies_by(& &1.type)
          |> Enum.sort_by(fn {type, count} -> {-count, type} end),
        units: all |> Enum.uniq_by(& &1.unit) |> length(),
        unit_minutes: all |> Enum.map(& &1.minutes) |> Enum.sum(),
        people: people(journal)
      }
    }
  end

  defp inserted_at(nil), do: nil
  defp inserted_at(%JournalEntry{inserted_at: at}), do: at

  # Per incident, in the order the units were assigned. A unit that came back to an
  # incident has a line for each time.
  defp deployments(journal, now) do
    journal
    |> Enum.filter(&(&1.incident_id && &1.event in ["team_assigned", "team_released"]))
    |> Enum.reduce(%{}, fn entry, by_incident ->
      unit = entry.params["name"] || "?"
      # The unit by its number; its name may have been changed in between.
      key = entry.team_id || unit
      list = Map.get(by_incident, entry.incident_id, [])

      list =
        case entry.event do
          "team_assigned" ->
            list ++ [%{key: key, unit: unit, from: entry.inserted_at, to: nil}]

          "team_released" ->
            close(list, key, entry.inserted_at)
        end

      Map.put(by_incident, entry.incident_id, list)
    end)
    |> Map.new(fn {incident_id, list} ->
      {incident_id,
       for d <- list do
         %{unit: d.unit, from: d.from, to: d.to, minutes: minutes(d.from, d.to || now)}
       end}
    end)
  end

  # Ends the unit's open deployment; a release without one (older journals) is ignored.
  defp close(list, key, at) do
    case Enum.find_index(list, &(&1.key == key and is_nil(&1.to))) do
      nil -> list
      index -> List.update_at(list, index, &%{&1 | to: at})
    end
  end

  defp first_on_site(journal) do
    journal
    |> Enum.filter(&(&1.incident_id && &1.event == "team_status" && &1.params["to"] == "on_site"))
    |> Enum.reduce(%{}, &Map.put_new(&2, &1.incident_id, &1.inserted_at))
  end

  defp people(journal) do
    journal
    |> Enum.filter(&(&1.event in ["member_checked_in", "member_self_registered"]))
    |> Enum.map(& &1.params["name"])
    |> Enum.uniq()
    |> length()
  end

  defp minutes(from, to), do: max(div(DateTime.diff(to, from, :second), 60), 0)
end
