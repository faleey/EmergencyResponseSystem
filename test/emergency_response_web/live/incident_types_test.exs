defmodule EmergencyResponseWeb.IncidentTypesTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations

  setup %{conn: conn}, do: %{conn: init_test_session(conn, %{"locale" => "de"})}

  defp type(key), do: Enum.find(Operations.list_incident_types(), &(&1.key == key))

  test "a new type can be defined and used", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/types/new")
    view |> form("#type-form", incident_type: %{name: " "}) |> render_submit()
    assert has_element?(view, "#type-form")

    view |> form("#type-form", incident_type: %{name: "Ölwehr", icon: "🛢️"}) |> render_submit()
    assert_patch(view, ~p"/settings")
    %{key: key, id: id} = Enum.find(Operations.list_incident_types(), &(&1.name == "Ölwehr"))
    assert has_element?(view, "#type-#{id}", "Ölwehr")

    {:ok, view, _} = live(conn, ~p"/incidents/new")
    view |> form("#incident-form", incident: %{type: key}) |> render_submit()
    [incident] = Operations.list_incidents()
    assert incident.type == key
    assert has_element?(view, "#incidents-#{incident.id}", "Ölwehr")
  end

  test "built-in types can be renamed and reset to the default name", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/types/#{type("tree").id}")
    view |> form("#type-form", incident_type: %{name: "Baum"}) |> render_submit()
    assert EmergencyResponseWeb.Labels.incident_type("tree") == "Baum"

    {:ok, view, _} = live(conn, ~p"/types/#{type("tree").id}")
    view |> form("#type-form", incident_type: %{name: ""}) |> render_submit()
    assert has_element?(view, "#type-#{type("tree").id}", "Baum umgestürzt")
  end

  test "a hidden type is only offered where it is in use", %{conn: conn} do
    {:ok, incident} = Operations.create_incident(%{"type" => "tree"}, [], "t")
    {:ok, _} = Operations.save_incident_type(type("tree"), %{"active" => "false"}, "t")
    {:ok, _} = Operations.save_incident_type(type("other"), %{"active" => "false"}, "t")

    {:ok, view, _} = live(conn, ~p"/incidents/new")
    refute has_element?(view, ~s(#incident-form option[value="tree"]))
    refute has_element?(view, ~s(#incident-form option[value="other"]))

    {:ok, view, _} = live(conn, ~p"/incidents/#{incident.id}")
    assert has_element?(view, ~s(#incident-form option[value="tree"][selected]))
  end

  test "undefined types are rejected" do
    assert {:error, %Ecto.Changeset{}} = Operations.create_incident(%{"type" => "nope"}, [], "t")
  end

  test "priority unknown is the default and is listed right after high", %{conn: conn} do
    for p <- [3, 2, 1], do: Operations.create_incident(%{"priority" => p}, [], "t")
    {:ok, view, _} = live(conn, ~p"/incidents/new")
    assert has_element?(view, ~s(#incident-form option[value="0"]), "Unbekannt")
    # It is also the default.
    view |> form("#incident-form") |> render_submit()
    assert Enum.map(Operations.list_incidents(), & &1.priority) == [1, 0, 2, 3]
  end
end
