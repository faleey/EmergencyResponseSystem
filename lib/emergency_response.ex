defmodule EmergencyResponse do
  @moduledoc """
  Live operations board for a fire brigade. The rules and all data access are in
  `EmergencyResponse.Operations`.
  """

  @doc """
  Whether the board is reachable from the internet, i.e. runs behind a proxy with
  HTTPS (`PUBLIC_SCHEME=https`), and not only in the command post's own network.
  """
  def internet?, do: Application.get_env(:emergency_response, :internet, false)
end
