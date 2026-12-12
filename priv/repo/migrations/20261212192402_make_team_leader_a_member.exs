defmodule EmergencyResponse.Repo.Migrations.MakeTeamLeaderAMember do
  use Ecto.Migration

  # The leader used to be free text; now it is one of the team's crew.
  def change do
    alter table(:teams) do
      remove :leader, :string, null: false, default: ""
      add :leader_id, references(:members, on_delete: :nilify_all)
    end
  end
end
