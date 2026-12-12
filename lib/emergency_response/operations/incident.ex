defmodule EmergencyResponse.Operations.Incident do
  @moduledoc "A single damage site / job (Schadenplatz), e.g. a flooded cellar."
  use Ecto.Schema
  import Ecto.Changeset

  alias EmergencyResponse.Operations.IncidentTypes

  @statuses ~w(open assigned in_progress done)
  # High, medium, low and 0: unknown, e.g. until somebody has had a look.
  @priorities [1, 2, 3, 0]

  def statuses, do: @statuses
  def priorities, do: @priorities

  schema "incidents" do
    field :number, :integer
    field :title, :string, default: ""
    field :type, :string, default: "other"
    field :priority, :integer, default: 0
    field :status, :string, default: "open"
    field :address, :string, default: ""
    field :lat, :float
    field :lon, :float
    field :contact, :string, default: ""
    field :description, :string, default: ""
    field :closed_at, :utc_datetime

    has_many :teams, EmergencyResponse.Operations.Team

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(incident, attrs) do
    incident
    |> cast(attrs, [
      :title,
      :type,
      :priority,
      :status,
      :address,
      :lat,
      :lon,
      :contact,
      :description
    ])
    |> update_change(:title, &trim/1)
    |> update_change(:address, &trim/1)
    |> update_change(:contact, &trim/1)
    |> update_change(:description, &trim/1)
    |> validate_required([:type, :priority, :status])
    |> validate_change(:type, &validate_type/2)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:priority, @priorities)
    |> validate_length(:title, max: 200)
    |> validate_length(:address, max: 300)
    |> validate_length(:contact, max: 200)
    |> validate_length(:description, max: 5000)
    |> validate_number(:lat, greater_than_or_equal_to: -90, less_than_or_equal_to: 90)
    |> validate_number(:lon, greater_than_or_equal_to: -180, less_than_or_equal_to: 180)
  end

  defp validate_type(:type, key),
    do: if(IncidentTypes.get(key), do: [], else: [type: "is invalid"])

  defp trim(nil), do: ""
  defp trim(value), do: String.trim(value)
end
