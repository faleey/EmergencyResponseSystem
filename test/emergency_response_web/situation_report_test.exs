defmodule EmergencyResponseWeb.SituationReportTest do
  use ExUnit.Case, async: true

  alias EmergencyResponse.Operations.{Incident, Station, Team}
  alias EmergencyResponseWeb.SituationReport

  defp text do
    SituationReport.build(%{
      station: %Station{name: "Beispielwil"},
      event_name: "Unwetter",
      at: "12.12.2026 20:15",
      reporter: "Oblt Muster",
      present: 14,
      free: 6,
      teams: [
        %Team{name: "4 PTF", status: "available", members: 4, crew: []},
        %Team{name: "Gruppe: Sand, Nord", status: "on_site", members: 5, crew: []}
      ],
      incidents: [
        %Incident{
          number: 1,
          title: "Keller",
          address: "Dorfstr. 1",
          teams: [%Team{name: "4 PTF"}]
        }
      ],
      note: "Strasse\nnach Musterdorf gesperrt"
    })
  end

  defp assert_complete({:ok, parsed}) do
    assert %{station: "Beispielwil", reporter: "Oblt Muster", present: 14, free: 6} = parsed
    assert parsed.at == ~N[2026-12-12 20:15:00]
    assert parsed.note == "Strasse nach Musterdorf gesperrt"

    assert parsed.units == [
             %{name: "4 PTF", status: "available", members: 4},
             %{name: "Gruppe: Sand, Nord", status: "on_site", members: 5}
           ]
  end

  test "is readable and can be read back" do
    assert text() =~ "- 4 PTF: Verfügbar, 4 AdF"
    assert text() =~ "#1 Keller, Dorfstr. 1 – Offen (4 PTF)"
    assert_complete(SituationReport.parse(text()))
  end

  test "survives quoting, Windows line ends and text around it" do
    quoted = text() |> String.split("\n") |> Enum.map_join("\r\n", &("> " <> &1))
    assert_complete(SituationReport.parse("Hallo\r\n\r\n" <> quoted <> "\r\n\r\nGruss"))
  end

  test "is the same whatever language the sender uses" do
    Gettext.put_locale(EmergencyResponseWeb.Gettext, "en")
    assert_complete(SituationReport.parse(text()))
  end

  test "rejects other text" do
    assert SituationReport.parse("Guten Tag") == :error
  end
end
