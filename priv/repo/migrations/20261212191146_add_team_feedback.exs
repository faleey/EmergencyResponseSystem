defmodule EmergencyResponse.Repo.Migrations.AddTeamFeedback do
  use Ecto.Migration

  def change do
    alter table(:settings) do
      add :cp_phone, :string, null: false, default: ""
    end

    # What crews send from their phone. Stays on the board until the
    # command post acknowledges it; the journal keeps the permanent record.
    create table(:team_feedbacks) do
      add :team_id, references(:teams, on_delete: :delete_all), null: false
      add :incident_id, references(:incidents, on_delete: :nilify_all)
      add :kind, :string, null: false
      add :note, :text, null: false, default: ""
      add :author, :string, null: false, default: ""
      add :acknowledged_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:team_feedbacks, [:team_id])
  end
end
