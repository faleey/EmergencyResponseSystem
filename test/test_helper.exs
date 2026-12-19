# The load test runs with `mix test --only load`, see test/load/canton_test.exs.
ExUnit.start(exclude: [:load])
Ecto.Adapters.SQL.Sandbox.mode(EmergencyResponse.Repo, :manual)
