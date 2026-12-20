defmodule EmergencyResponseWeb.ReportHTML do
  @moduledoc "The report after the event, see `EmergencyResponseWeb.ReportController`."
  use EmergencyResponseWeb, :html

  alias EmergencyResponseWeb.Labels

  embed_templates "report_html/*"

  # From when to when, with the date only where it is needed.
  defp period(nil, _to, _tz), do: "–"

  defp period(from, to, tz) do
    if Labels.local_date(from, tz) == Labels.local_date(to, tz),
      do: "#{Labels.date_time(from, tz)} – #{Labels.clock(to, tz)}",
      else: "#{Labels.date_time(from, tz)} – #{Labels.date_time(to, tz)}"
  end

  # A time of the event: with its date if that is another day than the incident's.
  defp time(nil, _reference, _tz), do: ""

  defp time(at, reference, tz) do
    if Labels.local_date(at, tz) == Labels.local_date(reference, tz),
      do: Labels.clock(at, tz),
      else: Labels.date_time(at, tz)
  end
end
