defmodule EmergencyResponse.Repo.Migrations.CreateIncidentTypes do
  use Ecto.Migration

  # {key, icon, position}; the names come from the translations unless changed.
  @builtin [
    {"water_building", "💧", 1},
    {"flooding", "🌊", 2},
    {"storm", "🌪️", 3},
    {"tree", "🌳", 4},
    {"landslide", "⛰️", 5},
    {"roof", "🏠", 6},
    {"road", "🚧", 7},
    {"protection", "🧱", 8},
    {"rescue", "🛟", 9},
    {"recon", "🔍", 10},
    {"other", "❗", 99}
  ]

  def change do
    create table(:incident_types) do
      add :key, :string, null: false
      add :name, :string, null: false, default: ""
      add :icon, :string, null: false, default: ""
      add :position, :integer, null: false, default: 50
      add :active, :boolean, null: false, default: true

      timestamps(type: :utc_datetime)
    end

    create unique_index(:incident_types, [:key])

    for {key, icon, position} <- @builtin do
      execute(
        """
        INSERT INTO incident_types (key, icon, position, inserted_at, updated_at)
        VALUES ('#{key}', '#{icon}', #{position}, '2026-12-12T00:00:00', '2026-12-12T00:00:00')
        """,
        ""
      )
    end
  end
end
