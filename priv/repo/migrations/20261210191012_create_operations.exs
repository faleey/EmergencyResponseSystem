defmodule EmergencyResponse.Repo.Migrations.CreateOperations do
  use Ecto.Migration

  def change do
    create table(:incidents) do
      add :number, :integer, null: false
      add :title, :string, null: false, default: ""
      add :type, :string, null: false, default: "other"
      add :priority, :integer, null: false, default: 2
      add :status, :string, null: false, default: "open"
      add :address, :string, null: false, default: ""
      add :lat, :float
      add :lon, :float
      add :contact, :string, null: false, default: ""
      add :description, :text, null: false, default: ""
      add :closed_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:incidents, [:number])
    create index(:incidents, [:status])

    create table(:teams) do
      add :name, :string, null: false
      add :callsign, :string, null: false, default: ""
      add :leader, :string, null: false, default: ""
      add :members, :integer, null: false, default: 0
      add :phone, :string, null: false, default: ""
      add :status, :string, null: false, default: "available"
      add :note, :string, null: false, default: ""
      add :position, :integer, null: false, default: 0
      add :incident_id, references(:incidents, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:teams, [:incident_id])

    # Journal entries deliberately do not reference incidents/teams with a
    # foreign key: the journal is the permanent record and must survive deletes.
    create table(:journal_entries) do
      add :event, :string, null: false
      add :params, :map, null: false, default: %{}
      add :note, :text, null: false, default: ""
      add :author, :string, null: false, default: ""
      add :incident_id, :integer
      add :team_id, :integer

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:journal_entries, [:incident_id])

    create table(:settings) do
      add :event_name, :string, null: false, default: ""
      add :map_enabled, :boolean, null: false, default: true
      add :map_base, :string, null: false, default: "swisstopo_color"
      add :map_custom_url, :string, null: false, default: ""
      add :map_custom_attribution, :string, null: false, default: ""
      add :map_overlay_url, :string, null: false, default: ""
      add :map_overlay_opacity, :float, null: false, default: 0.6
      add :map_lat, :float, null: false, default: 46.8
      add :map_lon, :float, null: false, default: 8.23
      add :map_zoom, :integer, null: false, default: 8
      add :geocoder, :string, null: false, default: "geoadmin"

      timestamps(type: :utc_datetime)
    end
  end
end
