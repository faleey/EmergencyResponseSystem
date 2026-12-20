defmodule EmergencyResponseWeb.ReportController do
  @moduledoc """
  The report after the event (`EmergencyResponse.Operations.Report`), as a page to print
  or to save as PDF: for the fire brigade's own report, the commune and insurers. It is
  the state of the moment it was opened, not a live page.
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.Boards
  alias EmergencyResponse.Operations.Report

  def show(conn, params) do
    render(conn, :show,
      report: Report.build(),
      board_name: Boards.current_name(),
      tz_offset: tz_offset(params),
      page_title: gettext("Report")
    )
  end

  # The browser's time zone, as the exports get it: minutes ahead of UTC.
  defp tz_offset(%{"tz" => tz}) do
    case Integer.parse(tz) do
      {minutes, _} when minutes in -840..840 -> minutes
      _ -> 0
    end
  end

  defp tz_offset(_), do: 0
end
