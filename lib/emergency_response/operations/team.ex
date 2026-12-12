defmodule EmergencyResponse.Operations.Team do
  @moduledoc "A deployable unit (Gruppe, Trupp, Fahrzeug)."
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(available alerted en_route on_site break unavailable)
  @kinds ~w(vehicle group)

  def statuses, do: @statuses
  def kinds, do: @kinds

  schema "teams" do
    field :name, :string
    field :callsign, :string, default: ""
    field :members, :integer, default: 0
    field :phone, :string, default: ""
    field :status, :string, default: "available"
    field :note, :string, default: ""
    field :position, :integer, default: 0
    field :kind, :string, default: "vehicle"

    belongs_to :incident, EmergencyResponse.Operations.Incident
    belongs_to :station, EmergencyResponse.Operations.Station
    # Always one of the crew; set through `Operations.set_crew/4`.
    belongs_to :leader, EmergencyResponse.Operations.Member
    has_many :crew, EmergencyResponse.Operations.Member
    has_many :messages, EmergencyResponse.Operations.Message
    has_many :feedbacks, EmergencyResponse.Operations.TeamFeedback

    timestamps(type: :utc_datetime)
  end

  @doc "Changeset for the team's master data. Status and assignment go through the context."
  def changeset(team, attrs) do
    team
    |> cast(attrs, [
      :name,
      :kind,
      :station_id,
      :callsign,
      :members,
      :phone,
      :note,
      :position
    ])
    |> update_change(:members, &(&1 || 0))
    |> update_change(:name, &trim/1)
    |> update_change(:callsign, &trim/1)
    |> update_change(:phone, &trim/1)
    |> update_change(:note, &trim/1)
    |> validate_required([:name, :kind])
    |> validate_inclusion(:kind, @kinds)
    |> validate_length(:name, min: 1, max: 80)
    |> validate_length(:callsign, max: 40)
    |> validate_length(:phone, max: 40)
    |> validate_length(:note, max: 300)
    |> validate_number(:members, greater_than_or_equal_to: 0, less_than: 1000)
  end

  @doc false
  def status_changeset(team, attrs) do
    team
    |> cast(attrs, [:status, :incident_id])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
  end

  @doc "People on the team: the checked-in crew if any, else the manually entered crew size."
  def strength(%__MODULE__{crew: crew}) when is_list(crew) and crew != [], do: length(crew)
  def strength(%__MODULE__{members: members}), do: members || 0

  defp trim(nil), do: ""
  defp trim(value), do: String.trim(value)
end
