defmodule EmergencyResponse.Repo.Migrations.AddCrewClosesIncidentsToSettings do
  use Ecto.Migration

  def change do
    alter table(:settings) do
      # false: the command post closes incidents itself after "job finished".
      add :crew_closes_incidents, :boolean, null: false, default: true
    end
  end
end
