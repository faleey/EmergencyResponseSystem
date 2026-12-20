defmodule EmergencyResponse.ReportTest do
  use EmergencyResponse.DataCase, async: false

  alias EmergencyResponse.{Messaging, Operations, Personnel}
  alias EmergencyResponse.Operations.{Incident, JournalEntry, Report}

  @start ~U[2026-07-01 18:00:00Z]

  # The journal says when things happened: moves an entry to `minutes` after the start.
  defp at(minutes, fun) do
    last = Repo.one(from j in JournalEntry, select: max(j.id)) || 0
    result = fun.()
    time = DateTime.add(@start, minutes, :minute)

    Repo.update_all(from(j in JournalEntry, where: j.id > ^last), set: [inserted_at: time])
    result
  end

  defp reported(incident, minutes) do
    time = DateTime.add(@start, minutes, :minute)
    Repo.update_all(from(i in Incident, where: i.id == ^incident.id), set: [inserted_at: time])
  end

  defp closed(incident, minutes) do
    time = DateTime.add(@start, minutes, :minute)
    Repo.update_all(from(i in Incident, where: i.id == ^incident.id), set: [closed_at: time])
  end

  defp team(name) do
    {:ok, team} = Operations.create_team(%{"name" => name}, "t")
    team
  end

  defp incident(attrs) do
    {:ok, incident} = Operations.create_incident(attrs, [], "EL")
    incident
  end

  defp row(report, incident), do: Enum.find(report.incidents, &(&1.incident.id == incident.id))

  test "an empty board has an empty report" do
    report = Report.build()

    assert report.incidents == []
    assert report.deleted == []

    assert %{incidents: 0, done: 0, units: 0, unit_minutes: 0, people: 0, by_type: []} =
             report.totals
  end

  test "an incident has the units that worked on it, also after it is closed" do
    tlf = at(0, fn -> team("TLF") end)
    mzf = at(0, fn -> team("MZF") end)
    cellar = at(0, fn -> incident(%{"type" => "water_building", "title" => "Keller"}) end)
    reported(cellar, 0)

    {:ok, tlf} = at(5, fn -> Operations.assign_team(tlf, cellar.id, "EL") end)
    {:ok, mzf} = at(10, fn -> Operations.assign_team(mzf, cellar.id, "EL") end)
    {:ok, _} = at(20, fn -> Operations.set_team_status(tlf, "on_site", "EL") end)
    {:ok, _} = at(25, fn -> Operations.set_team_status(mzf, "on_site", "EL") end)
    {:ok, _} = at(40, fn -> Operations.assign_team(mzf, nil, "EL") end)

    {:ok, _} =
      at(65, fn ->
        Operations.set_incident_status(Operations.get_incident(cellar.id), "done", "EL")
      end)

    closed(cellar, 65)

    report = Report.build(DateTime.add(@start, 120, :minute))
    row = row(report, cellar)

    assert row.incident.teams == []
    assert row.minutes == 65
    assert row.on_site_at == DateTime.add(@start, 20, :minute)

    assert [
             %{unit: "TLF", minutes: 60, to: %DateTime{}},
             %{unit: "MZF", minutes: 30, to: %DateTime{}}
           ] = row.deployments

    assert %{incidents: 1, done: 1, units: 2, unit_minutes: 90} = report.totals
    assert report.from == @start
    assert report.to == DateTime.add(@start, 65, :minute)
  end

  test "a unit still on an incident counts up to now, and one that came back twice" do
    tlf = team("TLF")
    tree = at(0, fn -> incident(%{"type" => "tree", "title" => "Baum"}) end)

    {:ok, tlf} = at(0, fn -> Operations.assign_team(tlf, tree.id, "EL") end)
    {:ok, tlf} = at(10, fn -> Operations.assign_team(tlf, nil, "EL") end)
    {:ok, _} = at(30, fn -> Operations.assign_team(tlf, tree.id, "EL") end)

    row = Report.build(DateTime.add(@start, 45, :minute)) |> row(tree)

    assert row.minutes == nil
    assert [%{unit: "TLF", minutes: 10}, %{unit: "TLF", minutes: 15, to: nil}] = row.deployments
  end

  test "a unit keeps the name it had, and is one unit after it was renamed" do
    tlf = team("TLF")
    tree = at(0, fn -> incident(%{"type" => "tree"}) end)

    {:ok, tlf} = at(0, fn -> Operations.assign_team(tlf, tree.id, "EL") end)
    {:ok, tlf} = Operations.update_team(tlf, %{"name" => "TLF neu"}, %{}, "EL")
    {:ok, _} = at(20, fn -> Operations.assign_team(tlf, nil, "EL") end)

    assert [%{unit: "TLF", minutes: 20, to: %DateTime{}}] = row(Report.build(), tree).deployments
  end

  test "notes and the crew's feedback about an incident are with it" do
    tlf = team("TLF")
    {:ok, station} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, 1} = Personnel.import_members("Müller Änni", station.id, "t")
    [member] = Personnel.list_members()
    {:ok, _} = Personnel.check_in(member, station.id, "t")
    {:ok, _} = Personnel.place_member(Personnel.get_member(member.id), tlf.id, "t")

    cellar = incident(%{"type" => "water_building", "title" => "Keller"})
    other = incident(%{"type" => "tree"})
    {:ok, _} = Operations.assign_team(tlf, cellar.id, "EL")

    {:ok, _} =
      Operations.add_note(%{"note" => "Besitzer informiert", "incident_id" => cellar.id}, "EL")

    {:ok, _} = Operations.add_note(%{"note" => "Allgemeines"}, "EL")

    {:ok, _} =
      Messaging.crew_feedback(Personnel.get_member(member.id), "support", "Pumpe", cellar.id)

    report = Report.build()

    assert [%{event: "note", note: "Besitzer informiert"}, %{event: "team_feedback"}] =
             row(report, cellar).reports

    assert row(report, other).reports == []
    assert report.totals.people == 1
  end

  test "deleted incidents are listed, and the types counted" do
    for _ <- 1..2, do: incident(%{"type" => "water_building"})
    tree = incident(%{"type" => "tree", "title" => "Baum"})
    gone = incident(%{"type" => "other", "title" => "Irrtum"})
    {:ok, _} = Operations.delete_incident(gone, "EL")

    report = Report.build()

    assert Enum.map(report.incidents, & &1.incident.number) == [1, 2, 3]
    assert [%{params: %{"number" => 4, "title" => "Irrtum"}, author: "EL"}] = report.deleted
    assert report.totals.by_type == [{"water_building", 2}, {"tree", 1}]
    assert row(report, tree).incident.title == "Baum"
  end
end
