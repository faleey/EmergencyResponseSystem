defmodule EmergencyResponse.Repo.Migrations.CreateMessages do
  use Ecto.Migration

  def change do
    create table(:messages) do
      # No team: an announcement to everybody.
      add :team_id, references(:teams, on_delete: :delete_all)
      add :text, :text, null: false
      add :author, :string, null: false, default: ""
      add :on_screen, :boolean, null: false, default: false
      add :ended_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:messages, [:team_id])

    create table(:message_receipts) do
      add :message_id, references(:messages, on_delete: :delete_all), null: false
      add :member_id, references(:members, on_delete: :nilify_all)
      add :name, :string, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:message_receipts, [:message_id, :member_id])
  end
end
