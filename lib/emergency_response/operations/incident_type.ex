defmodule EmergencyResponse.Operations.IncidentType do
  @moduledoc """
  A type of incident that can be chosen, e.g. "Fallen tree". Defined in the settings.

  The built-in types have translated names, used as long as `name` is empty.
  Types are hidden rather than deleted, as incidents and the journal refer to them.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @builtin ~w(water_building flooding storm tree landslide roof road protection rescue recon other)

  schema "incident_types" do
    field :key, :string, autogenerate: {__MODULE__, :generate_key, []}
    field :name, :string, default: ""
    field :icon, :string, default: ""
    field :position, :integer, default: 50
    field :active, :boolean, default: true

    timestamps(type: :utc_datetime)
  end

  def generate_key, do: "custom_" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)

  def builtin?(%__MODULE__{key: key}), do: key in @builtin

  @doc false
  def changeset(type, attrs) do
    type
    |> cast(attrs, [:name, :icon, :position, :active], empty_values: [])
    |> update_change(:name, &trim/1)
    |> update_change(:icon, &trim/1)
    |> update_change(:position, &(&1 || 50))
    |> then(&if(builtin?(type), do: &1, else: validate_name(&1)))
    |> validate_length(:name, max: 60)
    |> validate_length(:icon, max: 4)
    |> validate_required([:active])
  end

  defp validate_name(changeset) do
    if get_field(changeset, :name) == "",
      do: add_error(changeset, :name, "can't be blank", validation: :required),
      else: changeset
  end

  defp trim(nil), do: ""
  defp trim(value), do: String.trim(value)
end
