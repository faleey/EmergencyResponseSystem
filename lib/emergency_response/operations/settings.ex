defmodule EmergencyResponse.Operations.Settings do
  @moduledoc "Single-row configuration for the current event and the map."
  use Ecto.Schema
  import Ecto.Changeset

  @map_bases ~w(swisstopo_color swisstopo_grey swissimage osm custom)
  @geocoders ~w(geoadmin nominatim none)

  def map_bases, do: @map_bases
  def geocoders, do: @geocoders

  schema "settings" do
    field :event_name, :string, default: ""
    field :map_enabled, :boolean, default: true
    field :map_base, :string, default: "swisstopo_color"
    field :map_custom_url, :string, default: ""
    field :map_custom_attribution, :string, default: ""
    field :map_overlay_url, :string, default: ""
    field :map_overlay_opacity, :float, default: 0.6
    field :map_lat, :float, default: 46.8
    field :map_lon, :float, default: 8.23
    field :map_zoom, :integer, default: 8
    field :geocoder, :string, default: "geoadmin"
    field :report_email, :string, default: ""
    field :cp_phone, :string, default: ""
    # Whether "job finished" on a crew's phone closes the incident right away.
    field :crew_closes_incidents, :boolean, default: true

    belongs_to :home_station, EmergencyResponse.Operations.Station

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(settings, attrs) do
    settings
    |> cast(
      attrs,
      [
        :event_name,
        :map_enabled,
        :map_base,
        :map_custom_url,
        :map_custom_attribution,
        :map_overlay_url,
        :map_overlay_opacity,
        :map_lat,
        :map_lon,
        :map_zoom,
        :geocoder,
        :report_email,
        :cp_phone,
        :crew_closes_incidents
      ],
      empty_values: []
    )
    # cast/4 remembers the empty values from above; here "" means none.
    |> cast(attrs, [:home_station_id], empty_values: empty_values())
    |> update_change(:report_email, &String.trim/1)
    |> validate_format(:report_email, ~r/^([^\s@,;?&]+@[^\s@,;?&]+)?$/)
    |> validate_length(:report_email, max: 160)
    |> update_change(:cp_phone, &String.trim/1)
    |> validate_format(:cp_phone, ~r/^(\+?[0-9][0-9 ]{2,24})?$/)
    |> validate_length(:event_name, max: 120)
    |> validate_inclusion(:map_base, @map_bases)
    |> validate_inclusion(:geocoder, @geocoders)
    |> validate_tile_url(:map_custom_url)
    |> validate_tile_url(:map_overlay_url)
    |> validate_number(:map_overlay_opacity,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 1
    )
    |> validate_number(:map_zoom, greater_than_or_equal_to: 1, less_than_or_equal_to: 20)
  end

  defp validate_tile_url(changeset, field) do
    validate_change(changeset, field, fn _, url ->
      cond do
        url == "" -> []
        String.starts_with?(url, ["https://", "http://"]) -> []
        true -> [{field, "must start with https:// or http://"}]
      end
    end)
  end
end
