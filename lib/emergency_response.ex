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

  @doc """
  Where the source code of the running version is (`SOURCE_URL`). The AGPL asks a
  server to offer it to everybody who uses the board.
  """
  def source_url,
    do:
      Application.get_env(
        :emergency_response,
        :source_url,
        "https://github.com/faleey/EmergencyResponseSystem"
      )

  @doc "The running version, as in mix.exs, e.g. \"2.0.0\"."
  def version, do: Application.spec(:emergency_response, :vsn) |> to_string()
end
