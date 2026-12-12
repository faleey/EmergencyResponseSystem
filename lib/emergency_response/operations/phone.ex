defmodule EmergencyResponse.Operations.Phone do
  @moduledoc """
  A personal phone that checked in with the QR code under a member's name.

  Until somebody at the firehouse approves it, it can only look. The approval is
  kept beyond the event. `code` is shown on the phone and next to the approve
  button, so that the right one is approved.
  """
  use Ecto.Schema

  schema "phones" do
    field :code, :string
    field :approved_at, :utc_datetime

    belongs_to :member, EmergencyResponse.Operations.Member

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def generate_code, do: 1000..9999 |> Enum.random() |> Integer.to_string()
end
