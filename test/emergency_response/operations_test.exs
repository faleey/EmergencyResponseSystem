defmodule EmergencyResponse.OperationsTest do
  use EmergencyResponse.DataCase, async: false

  alias EmergencyResponse.Operations
  alias EmergencyResponse.Operations.JournalEntry

  defp team!(name \\ "Gruppe 1") do
    {:ok, team} = Operations.create_team(%{"name" => name, "members" => "5"}, "test")
    team
  end

  defp events, do: Operations.all_journal() |> Enum.map(& &1.event)

  describe "incidents and assignment" do
    test "incidents are numbered sequentially" do
      {:ok, a} = Operations.create_incident(%{"type" => "flooding"}, [], "EL")
      {:ok, b} = Operations.create_incident(%{"type" => "tree"}, [], "EL")
      assert {a.number, b.number} == {1, 2}
    end

    test "assigning a team alerts it and marks the incident as assigned" do
      team = team!()
      {:ok, incident} = Operations.create_incident(%{"type" => "water_building"}, [team.id], "EL")

      assert incident.status == "assigned"
      assert Operations.get_team!(team.id).status == "alerted"
      assert "team_assigned" in events()
    end

    test "a team reporting on site puts the incident in progress" do
      team = team!()
      {:ok, incident} = Operations.create_incident(%{"type" => "tree"}, [team.id], "EL")

      {:ok, _} = Operations.set_team_status(Operations.get_team!(team.id), "on_site", "Gruppe 1")

      assert Operations.get_incident!(incident.id).status == "in_progress"
    end

    test "closing an incident releases its teams as available" do
      team = team!()
      {:ok, incident} = Operations.create_incident(%{"type" => "tree"}, [team.id], "EL")

      {:ok, closed} = Operations.set_incident_status(incident, "done", "EL")

      assert closed.closed_at
      team = Operations.get_team!(team.id)
      assert team.status == "available"
      assert team.incident_id == nil
    end

    test "releasing the last team of an assigned incident reopens it" do
      team = team!()
      {:ok, incident} = Operations.create_incident(%{"type" => "tree"}, [team.id], "EL")

      {:ok, _} = Operations.assign_team(Operations.get_team!(team.id), nil, "EL")

      assert Operations.get_incident!(incident.id).status == "open"
      assert Operations.get_team!(team.id).status == "available"
    end

    test "setting a team out of service releases it" do
      team = team!()
      {:ok, _} = Operations.create_incident(%{"type" => "tree"}, [team.id], "EL")

      {:ok, team} = Operations.set_team_status(Operations.get_team!(team.id), "unavailable", "EL")

      assert team.incident_id == nil
    end

    test "update_incident with nil team_ids leaves assignments alone" do
      team = team!()
      {:ok, incident} = Operations.create_incident(%{"type" => "tree"}, [team.id], "EL")

      {:ok, updated} =
        Operations.update_incident(incident, %{"title" => "Baum auf Strasse"}, nil, "EL")

      assert updated.title == "Baum auf Strasse"
      assert [%{id: id}] = updated.teams
      assert id == team.id
    end

    test "invalid input returns a changeset" do
      assert {:error, %Ecto.Changeset{}} =
               Operations.create_incident(%{"type" => "volcano"}, [], "EL")
    end

    test "deleting an incident keeps its journal entries" do
      {:ok, incident} = Operations.create_incident(%{"type" => "tree"}, [], "EL")
      {:ok, _} = Operations.delete_incident(incident, "EL")

      assert Operations.list_journal(incident_id: incident.id) |> Enum.map(& &1.event) ==
               ["incident_deleted", "incident_created"]
    end
  end

  describe "incidents changed by several people" do
    setup do
      {:ok, incident} =
        Operations.create_incident(%{"title" => "Keller", "description" => "nass"}, [], "EL")

      %{incident: incident}
    end

    test "the number of a deleted incident is not used again until the reset", ctx do
      {:ok, _} = Operations.delete_incident(ctx.incident, "EL")
      {:ok, next} = Operations.create_incident(%{"title" => "Baum"}, [], "EL")
      assert next.number == ctx.incident.number + 1

      {:ok, :reset} = Operations.reset_event("EL")
      assert {:ok, %{number: 1}} = Operations.create_incident(%{"title" => "Dach"}, [], "EL")
    end

    test "changes to different fields are both kept", %{incident: seen} do
      {:ok, _} = Operations.update_incident(seen, %{"contact" => "Meier"}, nil, "A")
      {:ok, both} = Operations.update_incident(seen, %{"title" => "Keller Schule"}, nil, "B")
      assert %{contact: "Meier", title: "Keller Schule"} = both
    end

    test "a change to the same field is not overwritten unseen", %{incident: seen} do
      {:ok, _} = Operations.update_incident(seen, %{"description" => "Gas"}, nil, "A")

      assert {:error, {:conflict, current}} =
               Operations.update_incident(seen, %{"description" => "Öl"}, nil, "B")

      assert current.description == "Gas"
      assert Operations.get_incident!(seen.id).description == "Gas"

      assert {:ok, %{description: "Öl"}} =
               Operations.update_incident(current, %{"description" => "Öl"}, nil, "B")
    end

    test "that also applies if the other one has emptied the field", %{incident: seen} do
      {:ok, placed} = Operations.update_incident(seen, %{"lat" => 47.1, "lon" => 8.1}, nil, "A")
      {:ok, _} = Operations.update_incident(placed, %{"lat" => nil, "lon" => nil}, nil, "A")

      assert {:error, {:conflict, _}} =
               Operations.update_incident(placed, %{"lat" => 47.2}, nil, "B")
    end

    test "the journal says what was changed", %{incident: incident} do
      {:ok, _} = Operations.update_incident(incident, %{"description" => "Gas"}, nil, "A")
      [entry | _] = Operations.list_journal()
      assert entry.event == "incident_updated"
      assert entry.params["changes"] == %{"description" => ["nass", "Gas"]}
    end

    test "no teams can be assigned to a closed incident", %{incident: seen} do
      team = team!()
      {:ok, _} = Operations.set_incident_status(seen, "done", "A")

      assert {:error, :incident_closed} = Operations.update_incident(seen, %{}, [team.id], "B")
      assert {:error, :incident_closed} = Operations.assign_team(team, seen.id, "B")
      assert %{status: "available", incident_id: nil} = Operations.get_team!(team.id)
    end

    test "deleting its only team reopens an assigned incident", %{incident: incident} do
      team = team!()
      {:ok, _} = Operations.assign_team(team, incident.id, "EL")
      {:ok, _} = Operations.delete_team(Operations.get_team!(team.id), "EL")

      assert Operations.get_incident!(incident.id).status == "open"
      assert "team_released" in events()
    end
  end

  describe "journal and reset" do
    test "notes are recorded with their author" do
      {:ok, %JournalEntry{} = entry} =
        Operations.add_note(%{"note" => "  Strom aus im Quartier "}, "Front")

      assert entry.note == "Strom aus im Quartier"
      assert entry.author == "Front"
    end

    test "empty notes are rejected" do
      assert {:error, _} = Operations.add_note(%{"note" => "  "}, "Front")
    end

    test "reset clears incidents and journal but keeps teams" do
      team = team!()
      {:ok, _} = Operations.create_incident(%{"type" => "tree"}, [team.id], "EL")

      {:ok, :reset} = Operations.reset_event("EL")

      assert Operations.list_incidents(:all) == []
      assert events() == ["event_reset"]
      assert %{status: "available", incident_id: nil} = Operations.get_team!(team.id)
    end
  end

  test "changes are broadcast" do
    Operations.subscribe()
    team!()
    assert_receive {Operations, {:changed, %{actor: "test"}}}
  end
end
