defmodule EmergencyResponse.Accounts.DeviceLink do
  @moduledoc """
  Access for a device without a personal login. Only a hash of its token is kept;
  deleting it locks the device out. Of the `kind`:

  - `"display"`: a link that opens the board's big screen and printout, for a screen in
    the command post;
  - `"standby"`: the key a laptop in the command post fetches the board's copy with
    (`EmergencyResponse.Standby`), to take over if the server cannot be reached.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "device_links" do
    field :name, :string
    field :token_hash, :string, redact: true
    field :kind, :string, default: "display"
    field :last_used_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @kinds ~w(display standby)
  def kinds, do: @kinds

  def changeset(link, attrs) do
    link
    |> cast(attrs, [:name])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 80)
    |> validate_inclusion(:kind, @kinds)
  end
end
