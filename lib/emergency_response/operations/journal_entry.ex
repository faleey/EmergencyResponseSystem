defmodule EmergencyResponse.Operations.JournalEntry do
  @moduledoc """
  One line of the operations journal (Einsatzjournal).

  System entries store an `event` name plus `params`, so each viewer
  sees them rendered in their own language. Manual entries use
  `event: "note"` and carry their text in `note`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "journal_entries" do
    field :event, :string
    field :params, :map, default: %{}
    field :note, :string, default: ""
    field :author, :string, default: ""
    field :incident_id, :integer
    field :team_id, :integer

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc false
  def note_changeset(entry, attrs) do
    entry
    |> cast(attrs, [:note, :incident_id])
    |> update_change(:note, &((&1 || "") |> String.trim()))
    |> validate_required([:note])
    |> validate_length(:note, min: 1, max: 2000)
  end
end
