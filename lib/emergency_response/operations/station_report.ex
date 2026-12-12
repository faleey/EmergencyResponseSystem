defmodule EmergencyResponse.Operations.StationReport do
  @moduledoc """
  A situation report received by phone or mail from the command post in
  another firehouse, which runs its own, unconnected installation.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @channels ~w(phone mail)

  def channels, do: @channels

  schema "station_reports" do
    field :present, :integer, default: 0
    field :free, :integer, default: 0
    field :reporter, :string, default: ""
    field :channel, :string, default: "phone"
    field :note, :string, default: ""
    # The mail as received, so nothing in it gets lost.
    field :text, :string, default: ""
    field :reported_at, :utc_datetime

    belongs_to :station, EmergencyResponse.Operations.Station

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc false
  def changeset(report, attrs) do
    report
    |> cast(attrs, [:present, :free, :reporter, :channel, :note, :text, :reported_at])
    |> update_change(:present, &(&1 || 0))
    |> update_change(:free, &(&1 || 0))
    |> update_change(:reporter, &trim/1)
    |> update_change(:note, &trim/1)
    |> update_change(:text, &trim/1)
    |> validate_required([:reported_at])
    |> validate_inclusion(:channel, @channels)
    |> validate_number(:present, greater_than_or_equal_to: 0, less_than: 1000)
    |> validate_number(:free, greater_than_or_equal_to: 0, less_than: 1000)
    |> validate_length(:reporter, max: 80)
    |> validate_length(:note, max: 2000)
    |> validate_length(:text, max: 20_000)
  end

  defp trim(nil), do: ""
  defp trim(value), do: String.trim(value)
end
