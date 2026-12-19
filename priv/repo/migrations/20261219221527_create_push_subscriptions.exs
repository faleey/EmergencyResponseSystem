defmodule EmergencyResponse.Repo.Migrations.CreatePushSubscriptions do
  use Ecto.Migration

  def change do
    # Where to send notifications for an approved phone (EmergencyResponse.Push). They go
    # with the phone when it is disconnected.
    create table(:push_subscriptions) do
      add :phone_id, references(:phones, on_delete: :delete_all), null: false
      add :endpoint, :text, null: false
      add :p256dh, :string, null: false
      add :auth, :string, null: false
      add :locale, :string, null: false
      add :path, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:push_subscriptions, [:phone_id])
  end
end
