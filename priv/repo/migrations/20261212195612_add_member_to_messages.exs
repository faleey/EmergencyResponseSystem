defmodule EmergencyResponse.Repo.Migrations.AddMemberToMessages do
  use Ecto.Migration

  def change do
    alter table(:messages) do
      add :member_id, references(:members, on_delete: :delete_all)
    end

    create index(:messages, [:member_id])
  end
end
