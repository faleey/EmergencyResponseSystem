defmodule EmergencyResponse.Repo.Migrations.RemoveCpPhoneFromSettings do
  use Ecto.Migration

  def change do
    alter table(:settings) do
      remove :cp_phone, :string, null: false, default: ""
    end
  end
end
