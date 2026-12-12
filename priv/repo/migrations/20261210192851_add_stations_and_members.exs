defmodule EmergencyResponse.Repo.Migrations.AddStationsAndMembers do
  use Ecto.Migration

  def change do
    # Firehouses (Magazine / Standorte).
    create table(:stations) do
      add :name, :string, null: false
      add :short, :string, null: false, default: ""
      add :address, :string, null: false, default: ""
      add :lat, :float
      add :lon, :float
      add :position, :integer, null: false, default: 0

      timestamps(type: :utc_datetime)
    end

    alter table(:teams) do
      # "vehicle" or "group" (e.g. a sandbag crew on foot)
      add :kind, :string, null: false, default: "vehicle"
      add :station_id, references(:stations, on_delete: :nilify_all)
    end

    create index(:teams, [:station_id])

    # Firefighters (AdF). Presence is per event: checked in at a station,
    # optionally placed in a team's crew.
    create table(:members) do
      add :name, :string, null: false
      add :rank, :string, null: false, default: ""
      add :function, :string, null: false, default: ""
      add :phone, :string, null: false, default: ""
      add :active, :boolean, null: false, default: true
      add :home_station_id, references(:stations, on_delete: :nilify_all)
      add :present_station_id, references(:stations, on_delete: :nilify_all)
      add :checked_in_at, :utc_datetime
      add :team_id, references(:teams, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:members, [:present_station_id])
    create index(:members, [:team_id])
  end
end
