defmodule EmergencyResponse.Operations.Message do
  @moduledoc """
  A message from the command post to a team's crew, to a single member or, with
  neither, an announcement to everybody checked in. Announcements stay until ended.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "messages" do
    field :text, :string
    field :author, :string, default: ""
    field :on_screen, :boolean, default: false
    field :ended_at, :utc_datetime

    belongs_to :team, EmergencyResponse.Operations.Team
    belongs_to :member, EmergencyResponse.Operations.Member
    has_many :receipts, EmergencyResponse.Operations.MessageReceipt

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc false
  def changeset(message, attrs) do
    message
    |> cast(attrs, [:text, :on_screen])
    |> update_change(:text, &String.trim(&1 || ""))
    |> validate_required([:text])
    |> validate_length(:text, max: 1000)
  end
end
