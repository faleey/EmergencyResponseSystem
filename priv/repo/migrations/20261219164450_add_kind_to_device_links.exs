defmodule EmergencyResponse.Repo.Migrations.AddKindToDeviceLinks do
  use Ecto.Migration

  # "display": a big screen or printer; "standby": a laptop fetching the board's copy.
  def change do
    alter table(:device_links) do
      add :kind, :string, null: false, default: "display"
    end
  end
end
