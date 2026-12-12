defmodule EmergencyResponseWeb.PrintLiveTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations

  setup %{conn: conn} do
    {:ok, team} = Operations.create_team(%{"name" => "1 TLF", "members" => 4}, "t")
    attrs = %{"title" => "Keller", "address" => "Dorfweg 1", "contact" => "079 000 00 00"}
    {:ok, incident} = Operations.create_incident(attrs, [team.id], "t")
    %{conn: init_test_session(conn, %{"locale" => "de"}), team: team, incident: incident}
  end

  test "lists open incidents and units, and leaves out closed incidents", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/print")
    assert has_element?(view, "#print-incident-#{ctx.incident.id}", "Dorfweg 1")
    assert has_element?(view, "#print-incident-#{ctx.incident.id}", "1 TLF")
    assert has_element?(view, "#print-team-#{ctx.team.id}", "4 AdF")
    assert has_element?(view, "#print-incidents .print-blank")

    {:ok, _} = Operations.set_incident_status(ctx.incident, "done", "t")
    refute has_element?(view, "#print-incident-#{ctx.incident.id}")
  end

  test "is linked on the board and protected by the PIN", ctx do
    {:ok, board, _} = live(ctx.conn, ~p"/")
    assert has_element?(board, ~s(#print-link[href="/print"]))

    Application.put_env(:emergency_response, :access_pin, "1234")
    on_exit(fn -> Application.put_env(:emergency_response, :access_pin, "") end)
    assert {:error, {:redirect, %{to: "/login"}}} = live(ctx.conn, ~p"/print")
  end
end
