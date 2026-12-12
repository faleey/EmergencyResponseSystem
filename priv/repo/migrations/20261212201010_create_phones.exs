defmodule EmergencyResponse.Repo.Migrations.CreatePhones do
  use Ecto.Migration

  def change do
    create table(:phones) do
      add :member_id, references(:members, on_delete: :delete_all), null: false
      add :code, :string, null: false
      add :approved_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:phones, [:member_id])

    # One connected phone per person, any number waiting.
    create unique_index(:phones, [:member_id],
             where: "approved_at IS NOT NULL",
             name: :phones_one_approved_per_member
           )
  end
end
