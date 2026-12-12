defmodule EmergencyResponse.Operations.TeamFeedback do
  @moduledoc "Feedback a crew sends from a phone; open until the command post acknowledges it."
  use Ecto.Schema
  import Ecto.Changeset

  @kinds ~w(message finished support)

  schema "team_feedbacks" do
    field :kind, :string
    field :note, :string, default: ""
    field :author, :string, default: ""
    field :acknowledged_at, :utc_datetime

    belongs_to :team, EmergencyResponse.Operations.Team
    belongs_to :incident, EmergencyResponse.Operations.Incident

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc false
  def changeset(feedback, attrs) do
    feedback
    |> cast(attrs, [:kind, :note])
    |> update_change(:note, &((&1 || "") |> String.trim()))
    |> validate_required([:kind])
    |> validate_inclusion(:kind, @kinds)
    |> validate_length(:note, max: 1000)
    |> require_note()
  end

  # "Finished" and "support" speak for themselves; a message needs a text.
  defp require_note(changeset) do
    if get_field(changeset, :kind) == "message",
      do: validate_required(changeset, [:note]),
      else: changeset
  end
end
