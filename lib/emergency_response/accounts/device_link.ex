defmodule EmergencyResponse.Accounts.DeviceLink do
  @moduledoc """
  A link that opens a board's big screen and printout without a login, for a screen in
  the command post. Only a hash of its token is kept; deleting it locks the device out.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "device_links" do
    field :name, :string
    field :token_hash, :string, redact: true
    field :last_used_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(link, attrs) do
    link
    |> cast(attrs, [:name])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 80)
  end
end
