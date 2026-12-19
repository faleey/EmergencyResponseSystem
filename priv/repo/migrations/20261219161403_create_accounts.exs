defmodule EmergencyResponse.Repo.Migrations.CreateAccounts do
  use Ecto.Migration

  # Personal logins of a board on the internet, and the links of its big screens and
  # printouts (see EmergencyResponse.Accounts). Unused on a laptop with one board.
  def change do
    create table(:accounts) do
      add :username, :string, null: false
      add :name, :string, null: false
      add :role, :string, null: false
      add :password_hash, :string, null: false
      # Part of every login of the account: a new one logs all its devices out.
      add :session_token, :string, null: false
      add :active, :boolean, null: false, default: true
      add :last_login_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:accounts, [:username])

    create table(:device_links) do
      add :name, :string, null: false
      add :token_hash, :string, null: false
      add :last_used_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:device_links, [:token_hash])
  end
end
