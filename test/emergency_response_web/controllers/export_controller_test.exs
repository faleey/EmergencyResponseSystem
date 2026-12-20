defmodule EmergencyResponseWeb.ExportControllerTest do
  use EmergencyResponseWeb.ConnCase, async: false

  alias EmergencyResponse.Operations

  setup %{conn: conn} do
    %{conn: init_test_session(conn, %{"locale" => "de"})}
  end

  defp lines(conn, path) do
    conn |> get(path) |> response(200) |> String.split("\r\n", trim: true)
  end

  test "text that a spreadsheet would run as a formula is exported as text", %{conn: conn} do
    {:ok, _} =
      Operations.add_note(%{"note" => ~s|=HYPERLINK("http://example.com";"Lage")|}, "+41")

    {:ok, _} = Operations.add_note(%{"note" => "@SUM(A1)"}, "EL")
    {:ok, _} = Operations.add_note(%{"note" => "Keller leer"}, "EL")

    [_headers, link, sum, plain] = lines(conn, ~p"/export/journal.csv")

    assert link =~ ~s(;'+41;)
    assert link =~ ~s|;"'=HYPERLINK(""http://example.com"";""Lage"")"|
    assert String.ends_with?(sum, ";'@SUM(A1)")
    assert String.ends_with?(plain, ";Keller leer")
  end

  test "numbers stay numbers, also negative coordinates", %{conn: conn} do
    {:ok, _} =
      Operations.create_incident(
        %{"type" => "water_building", "title" => "-Keller", "lat" => -33.5, "lon" => -70.25},
        [],
        "EL"
      )

    [_headers, incident] = lines(conn, ~p"/export/incidents.csv")

    assert incident =~ ";'-Keller;"
    assert incident =~ ";-33.5;-70.25;"
  end
end
