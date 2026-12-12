defmodule EmergencyResponse.Operations.Station do
  @moduledoc "A firehouse (Magazin / Standort) where AdF report in and units are based."
  use Ecto.Schema
  import Ecto.Changeset

  schema "stations" do
    field :name, :string
    field :short, :string, default: ""
    field :address, :string, default: ""
    field :lat, :float
    field :lon, :float
    field :position, :integer, default: 0
    # Secret part of the self check-in link (QR code).
    field :join_token, :string, autogenerate: {__MODULE__, :generate_join_token, []}

    has_many :teams, EmergencyResponse.Operations.Team

    timestamps(type: :utc_datetime)
  end

  def generate_join_token, do: 10 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)

  @doc false
  def changeset(station, attrs) do
    station
    |> cast(attrs, [:name, :short, :address, :lat, :lon, :position])
    |> update_change(:name, &trim/1)
    |> update_change(:short, &trim/1)
    |> update_change(:address, &trim/1)
    |> update_change(:position, &(&1 || 0))
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 60)
    |> validate_length(:short, max: 10)
    |> validate_length(:address, max: 200)
    |> validate_number(:lat, greater_than_or_equal_to: -90, less_than_or_equal_to: 90)
    |> validate_number(:lon, greater_than_or_equal_to: -180, less_than_or_equal_to: 180)
  end

  defp trim(nil), do: ""
  defp trim(value), do: String.trim(value)
end
