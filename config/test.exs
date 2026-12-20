import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :emergency_response, EmergencyResponse.Repo,
  database: Path.expand("../emergency_response_test.db", __DIR__),
  pool_size: 5,
  pool: Ecto.Adapters.SQL.Sandbox

# Every test has its own data.
config :emergency_response, :cache_incident_types, false

# Object storage is answered by EmergencyResponse.FakeS3 in the tests that switch it on.
config :emergency_response, EmergencyResponse.Offsite,
  req_options: [plug: {Req.Test, EmergencyResponse.Offsite}, retry: false]

config :emergency_response, EmergencyResponse.Standby,
  req_options: [plug: {Req.Test, EmergencyResponse.Standby}]

# Map tiles for the time without internet come from a map service of the test.
config :emergency_response, EmergencyResponse.OfflineMap,
  dir: Path.expand("../tmp/test_tiles", __DIR__),
  req_options: [plug: {Req.Test, EmergencyResponse.OfflineMap}, retry: false]

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :emergency_response, EmergencyResponseWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "imcOE4oNsQbYTkjX8b56ioyNBlssacUsNNgNG6zo+I30Ut+pvlUohACVOHpWkzxX",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

config :emergency_response, EmergencyResponse.Alerts,
  req_options: [plug: {Req.Test, EmergencyResponse.Alerts}, retry: false],
  # The tests check when they want to (Alerts.check_now/0).
  check_seconds: 3600

# Notifications are sent while the write returns, to a push service of the test.
config :emergency_response, EmergencyResponse.Push,
  inline: true,
  req_options: [plug: {Req.Test, EmergencyResponse.Push}]

# Passwords are hashed with far fewer rounds than on a server.
config :emergency_response, password_iterations: 1_000
