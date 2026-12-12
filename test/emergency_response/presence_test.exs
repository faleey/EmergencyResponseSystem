defmodule EmergencyResponse.PresenceTest do
  use EmergencyResponse.DataCase, async: false

  alias EmergencyResponse.Operations

  setup do
    {:ok, north} = Operations.create_station(%{"name" => "Musterdorf", "short" => "MD"}, "t")
    {:ok, su} = Operations.create_station(%{"name" => "Beispielwil", "short" => "BW"}, "t")

    {:ok, tlf} =
      Operations.create_team(%{"name" => "1 TLF", "station_id" => north.id, "members" => 0}, "t")

    {:ok, 2} =
      Operations.import_members(
        "Kpl Muster Hans\nBeispiel Anna; Gfr; Maschinist; 079",
        north.id,
        "t"
      )

    [anna, hans] = Operations.list_members()
    %{north: north, su: su, tlf: tlf, hans: hans, anna: anna}
  end

  test "import recognises ranks and columns", %{hans: hans, anna: anna, north: north} do
    assert {hans.rank, hans.name, hans.home_station_id} == {"Kpl", "Muster Hans", north.id}

    assert {anna.rank, anna.name, anna.function, anna.phone} ==
             {"Gfr", "Beispiel Anna", "Maschinist", "079"}
  end

  test "check in, move and check out are journaled", %{hans: hans, north: north, su: su} do
    {:ok, hans} = Operations.check_in(hans, north.id, "t")
    assert hans.present_station_id == north.id
    first_check_in = hans.checked_in_at

    {:ok, hans} = Operations.check_in(hans, su.id, "t")
    assert hans.present_station_id == su.id
    assert hans.checked_in_at == first_check_in

    {:ok, hans} = Operations.check_out(hans, "t")
    assert hans.present_station_id == nil

    events = Operations.all_journal() |> Enum.map(& &1.event)
    assert Enum.count(events, &(&1 == "member_checked_in")) == 2
    assert "member_checked_out" in events
  end

  test "placing an absent member checks them in at the team's firehouse", %{
    hans: hans,
    tlf: tlf,
    north: north
  } do
    {:ok, hans} = Operations.place_member(hans, tlf.id, "t")
    assert {hans.team_id, hans.present_station_id} == {tlf.id, north.id}
  end

  test "set_crew sets the complete crew and strength follows it", %{
    hans: hans,
    anna: anna,
    tlf: tlf
  } do
    {:ok, team} = Operations.set_crew(tlf, [hans.id, anna.id], "t")
    assert length(team.crew) == 2
    assert EmergencyResponse.Operations.Team.strength(team) == 2

    {:ok, team} = Operations.set_crew(team, [anna.id], "t")
    assert Enum.map(team.crew, & &1.id) == [anna.id]
    # Hans stays checked in, just not in the crew.
    assert Operations.get_member(hans.id).present_station_id
  end

  test "the leader has to be in the crew and is journaled", %{hans: hans, anna: anna, tlf: tlf} do
    {:ok, team} = Operations.set_crew(tlf, [hans.id], "t", leader_id: anna.id)
    assert team.leader == nil

    {:ok, team} = Operations.set_crew(tlf, [hans.id, anna.id], "t", leader_id: hans.id)
    assert team.leader.id == hans.id
    assert Enum.any?(Operations.all_journal(), &(&1.event == "team_leader"))
  end

  test "whoever leaves the crew no longer leads it", %{hans: hans, anna: anna, tlf: tlf} do
    lead = fn ->
      {:ok, team} = Operations.set_crew(tlf, [hans.id, anna.id], "t", leader_id: hans.id)
      assert team.leader_id == hans.id
      Operations.get_member(hans.id)
    end

    {:ok, _} = Operations.place_member(lead.(), nil, "t")
    assert Operations.get_team!(tlf.id).leader_id == nil

    {:ok, _} = Operations.check_out(lead.(), "t")
    assert Operations.get_team!(tlf.id).leader_id == nil

    # Others leaving does not matter.
    lead.()
    {:ok, _} = Operations.place_member(Operations.get_member(anna.id), nil, "t")
    assert Operations.get_team!(tlf.id).leader_id == hans.id

    {:ok, _} = Operations.delete_member(Operations.get_member(hans.id), "t")
    assert Operations.get_team!(tlf.id).leader_id == nil

    {:ok, _} = Operations.set_crew(tlf, [anna.id], "t", leader_id: anna.id)
    {:ok, :reset} = Operations.reset_event("t")
    assert Operations.get_team!(tlf.id).leader_id == nil
  end

  test "check out leaves the crew", %{hans: hans, tlf: tlf} do
    {:ok, hans} = Operations.place_member(hans, tlf.id, "t")
    {:ok, hans} = Operations.check_out(hans, "t")
    assert hans.team_id == nil
  end

  test "reset checks everybody out but keeps the list", %{hans: hans, north: north} do
    {:ok, _} = Operations.check_in(hans, north.id, "t")
    {:ok, :reset} = Operations.reset_event("t")

    assert length(Operations.list_members()) == 2
    assert Operations.stats().present == 0
  end
end
