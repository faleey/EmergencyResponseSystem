# Firehouses and vehicles to start with.
# Run with: mix run priv/repo/seeds.exs – nothing is created if data exists.
#
# To start with your own, put a list like `example` into priv/repo/seeds.local.exs
# (ignored by Git). Everything can also be changed on the board afterwards.
alias EmergencyResponse.{Operations, Repo}
alias EmergencyResponse.Operations.{Station, Team}

# Vehicles are {call sign, name}.
example = [
  %{name: "Magazin 1", short: "M1", vehicles: [{"1", "TLF"}, {"2", "MZF"}]},
  %{name: "Magazin 2", short: "M2", vehicles: [{"3", "PTF"}]}
]

local = Path.join(__DIR__, "seeds.local.exs")
stations = if File.exists?(local), do: local |> Code.eval_file() |> elem(0), else: example

if Repo.aggregate(Station, :count) == 0 do
  teams? = Repo.aggregate(Team, :count) > 0

  for %{name: name, short: short, vehicles: vehicles} <- stations do
    {:ok, station} = Operations.create_station(%{"name" => name, "short" => short}, "Setup")

    for {callsign, vehicle} <- vehicles, not teams? do
      {:ok, _} =
        Operations.create_team(
          %{
            "name" => "#{callsign} #{vehicle}",
            "callsign" => callsign,
            "kind" => "vehicle",
            "station_id" => station.id,
            "position" => String.to_integer(callsign)
          },
          "Setup"
        )
    end
  end
end
