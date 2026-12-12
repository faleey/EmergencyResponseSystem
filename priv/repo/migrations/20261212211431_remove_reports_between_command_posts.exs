defmodule EmergencyResponse.Repo.Migrations.RemoveReportsBetweenCommandPosts do
  use Ecto.Migration

  # All command posts work on the same board. What was received until the last reset is
  # still summed up in the journal.
  def up do
    drop table(:station_reports)

    alter table(:settings) do
      remove :home_station_id
      remove :report_email
    end
  end

  def down do
    alter table(:settings) do
      add :home_station_id, references(:stations, on_delete: :nilify_all)
      add :report_email, :string, null: false, default: ""
    end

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
