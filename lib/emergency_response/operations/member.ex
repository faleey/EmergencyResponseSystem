defmodule EmergencyResponse.Operations.Member do
  @moduledoc """
  A firefighter (AdF). Master data plus the presence for the current event:
  the station they checked in at and the team crew they are placed in.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "members" do
    field :name, :string
    field :rank, :string, default: ""
    field :function, :string, default: ""
    field :phone, :string, default: ""
    field :active, :boolean, default: true
    field :checked_in_at, :utc_datetime

    belongs_to :home_station, EmergencyResponse.Operations.Station
    belongs_to :present_station, EmergencyResponse.Operations.Station
    belongs_to :team, EmergencyResponse.Operations.Team

    timestamps(type: :utc_datetime)
  end

  @doc "Master data. Presence is changed through the context only."
  def changeset(member, attrs) do
    member
    |> cast(attrs, [:name, :rank, :function, :phone, :active, :home_station_id])
    |> update_change(:name, &trim/1)
    |> update_change(:rank, &trim/1)
    |> update_change(:function, &trim/1)
    |> update_change(:phone, &trim/1)
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_length(:rank, max: 20)
    |> validate_length(:function, max: 80)
    |> validate_length(:phone, max: 40)
  end

  @doc "Rank and name as shown on the board, e.g. \"Kpl Muster Hans\"."
  def display_name(%__MODULE__{rank: "", name: name}), do: name
  def display_name(%__MODULE__{rank: rank, name: name}), do: "#{rank} #{name}"

  defp trim(nil), do: ""
  defp trim(value), do: String.trim(value)
end
