defmodule EmergencyResponse.Repo.Migrations.AddCommandPostAndStationReports do
  use Ecto.Migration

  def change do
    alter table(:settings) do
      # Firehouse this installation (command post) is located in.
      add :home_station_id, references(:stations, on_delete: :nilify_all)
      add :report_email, :string, null: false, default: ""
    end

    # Situation reports received by phone or mail from the other command post.
    create table(:station_reports) do
      add :station_id, references(:stations, on_delete: :delete_all), null: false
      add :present, :integer, null: false, default: 0
      add :free, :integer, null: false, default: 0
      add :reporter, :string, null: false, default: ""
      add :channel, :string, null: false, default: "phone"
      add :note, :text, null: false, default: ""
      add :text, :text, null: false, default: ""
      add :reported_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:station_reports, [:station_id])
  end
end
