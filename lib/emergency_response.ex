defmodule EmergencyResponse do
  @moduledoc """
  Live operations board for a fire brigade. The rules and all data access are in
  `EmergencyResponse.Operations`.
  """

  @doc """
  Whether this runs on the internet, i.e. behind a proxy with HTTPS
  (`PUBLIC_SCHEME=https`), and not in the command post's own network. There it has
  several separate boards, see `EmergencyResponse.Boards`.
  """
  def internet?, do: EmergencyResponse.Boards.enabled?()
end
