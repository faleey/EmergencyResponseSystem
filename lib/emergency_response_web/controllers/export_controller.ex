defmodule EmergencyResponseWeb.ExportController do
  @moduledoc """
  CSV exports (semicolon separated, UTF-8 with BOM so Excel opens them correctly) and
  a copy of the database to continue with on another computer.
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.{Backup, Operations}
  alias EmergencyResponse.Operations.Report
  alias EmergencyResponseWeb.Labels

  def journal(conn, params) do
    offset = tz_offset(params)

    rows =
      for entry <- Operations.all_journal() do
        [
          Labels.date_time(entry.inserted_at, offset),
          entry.author,
          if(entry.event == "note", do: gettext("Note"), else: gettext("System")),
          Labels.journal_text(entry, full: true)
        ]
      end

    send_csv(
      conn,
      "journal",
      [gettext("Time"), gettext("Author"), gettext("Kind"), gettext("Entry")],
      rows
    )
  end

  def incidents(conn, params) do
    offset = tz_offset(params)

    # With the units that worked on each incident, also after it was closed, as the
    # report has them.
    rows =
      for %{incident: i} = row <- Report.build().incidents do
        [
          i.number,
          Labels.incident_type(i.type),
          i.title,
          Labels.priority(i.priority),
          Labels.incident_status(i.status),
          i.address,
          i.lat,
          i.lon,
          i.contact,
          i.description,
          Labels.date_time(i.inserted_at, offset),
          i.closed_at && Labels.date_time(i.closed_at, offset),
          row.deployments |> Enum.map(& &1.unit) |> Enum.uniq() |> Enum.join(", "),
          row.minutes
        ]
      end

    headers = [
      gettext("No."),
      gettext("Type"),
      gettext("Title"),
      gettext("Priority"),
      gettext("Status"),
      gettext("Address"),
      "Lat",
      "Lon",
      gettext("Contact"),
      gettext("Description"),
      gettext("Reported"),
      gettext("Closed"),
      gettext("Teams"),
      gettext("Duration (min)")
    ]

    send_csv(conn, "incidents", headers, rows)
  end

  def backup(conn, _params) do
    case Backup.snapshot() do
      {:ok, name, content} ->
        send_download(conn, {:binary, content},
          filename: name,
          content_type: "application/vnd.sqlite3"
        )

      {:error, reason} ->
        conn
        |> put_flash(:error, gettext("Backup failed: %{reason}", reason: reason))
        |> redirect(to: ~p"/settings")
    end
  end

  defp send_csv(conn, name, headers, rows) do
    body = ["﻿", Enum.map([headers | rows], &csv_line/1)]
    stamp = Calendar.strftime(DateTime.utc_now(), "%Y%m%d-%H%M")

    conn
    |> put_resp_content_type("text/csv")
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{name}-#{stamp}.csv"))
    |> send_resp(200, body)
  end

  defp csv_line(fields), do: [Enum.map_intersperse(fields, ";", &csv_field/1), "\r\n"]

  defp csv_field(nil), do: ""

  # Text that Excel or LibreOffice would take for a formula, e.g. a message a crew wrote
  # on its phone, gets an apostrophe in front and is then shown as text. Numbers
  # (coordinates may be negative) stay numbers.
  defp csv_field(value) when is_binary(value), do: value |> plain_text() |> quoted()
  defp csv_field(value), do: value |> to_string() |> quoted()

  defp plain_text(<<first, _::binary>> = text) when first in ~c"=+-@\t\r", do: "'" <> text
  defp plain_text(text), do: text

  defp quoted(value) do
    if String.contains?(value, [";", "\"", "\n", "\r"]) do
      [?", String.replace(value, "\"", "\"\""), ?"]
    else
      value
    end
  end

  defp tz_offset(%{"tz" => tz}) do
    case Integer.parse(tz) do
      {minutes, _} when minutes in -840..840 -> minutes
      _ -> 0
    end
  end

  defp tz_offset(_), do: 0
end
