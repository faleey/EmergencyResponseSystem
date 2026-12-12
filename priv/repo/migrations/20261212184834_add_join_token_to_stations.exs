defmodule EmergencyResponse.Repo.Migrations.AddJoinTokenToStations do
  use Ecto.Migration

  # Random part of the self check-in link behind each firehouse's QR code.
  def up do
    alter table(:stations) do
      add :join_token, :string
    end

    execute "UPDATE stations SET join_token = lower(hex(randomblob(10)))"
    create unique_index(:stations, [:join_token])
  end

  def down do
    drop index(:stations, [:join_token])

    alter table(:stations) do
      remove :join_token
    end
  end
end
