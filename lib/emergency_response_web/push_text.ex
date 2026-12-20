defmodule EmergencyResponseWeb.PushText do
  @moduledoc """
  What a notification on a crew's phone says (`EmergencyResponse.Push`), in the language
  the phone showed. It appears on the locked screen, so it is as short as the page's own
  cards, and leaves out the contact on site.

  `tag` makes a notification replace the one before with the same tag.
  """
  use Gettext, backend: EmergencyResponseWeb.Gettext

  alias EmergencyResponse.Operations.{Incident, Message}
  alias EmergencyResponseWeb.Labels

  def message(%Message{} = message, locale) do
    in_locale(locale, fn ->
      title =
        cond do
          message.member_id -> gettext("Message for you")
          message.team_id -> gettext("Command post")
          true -> gettext("Announcement")
        end

      fit(%{title: title, body: message.text, tag: "message-#{message.id}"})
    end)
  end

  def job(%Incident{} = incident, locale) do
    in_locale(locale, fn ->
      fit(%{
        title:
          gettext("New job #%{number}: %{title}",
            number: incident.number,
            title: Labels.incident_label(incident)
          ),
        body: incident.address || "",
        tag: "job"
      })
    end)
  end

  defp in_locale(locale, fun), do: Gettext.with_locale(EmergencyResponseWeb.Gettext, locale, fun)

  # Shortened so that it fits into one message (EmergencyResponse.Push.WebPush) whatever
  # the characters, and into what a phone shows of a notification.
  defp fit(%{title: title, body: body} = text),
    do: %{text | title: shorten(title, 120), body: shorten(body, 300)}

  defp shorten(text, max) do
    if String.length(text) > max, do: String.slice(text, 0, max - 1) <> "…", else: text
  end
end
