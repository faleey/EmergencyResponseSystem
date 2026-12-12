defmodule EmergencyResponse.Operations.MessageReceipt do
  @moduledoc "Somebody tapped \"Understood\" below a message on their phone."
  use Ecto.Schema

  schema "message_receipts" do
    # Kept when the member is removed from the list.
    field :name, :string

    belongs_to :message, EmergencyResponse.Operations.Message
    belongs_to :member, EmergencyResponse.Operations.Member

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
