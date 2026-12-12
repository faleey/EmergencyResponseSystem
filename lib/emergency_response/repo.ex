defmodule EmergencyResponse.Repo do
  use Ecto.Repo,
    otp_app: :emergency_response,
    adapter: Ecto.Adapters.SQLite3
end
