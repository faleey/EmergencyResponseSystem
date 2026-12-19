defmodule EmergencyResponse.Boards.Board do
  @moduledoc """
  Name and access data of a board. A deactivated board keeps its data, but nobody can
  open it until the operator activates it again.
  """
  @enforce_keys [:code, :name, :password]
  defstruct [:code, :name, :password, active: true]
end
