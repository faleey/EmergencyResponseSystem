defmodule EmergencyResponse.Boards.Board do
  @moduledoc "Name and access data of a board."
  @enforce_keys [:code, :name, :password]
  defstruct [:code, :name, :password]
end
