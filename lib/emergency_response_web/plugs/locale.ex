defmodule EmergencyResponseWeb.Plugs.Locale do
  @moduledoc """
  Picks the UI language: `?locale=de|en` (remembered in the session),
  then the session, then the browser's Accept-Language. Defaults to German.
  """
  import Plug.Conn

  @locales ~w(de en)

  def locales, do: @locales

  def init(opts), do: opts

  def call(conn, _opts) do
    locale =
      case conn.params do
        %{"locale" => locale} when locale in @locales -> locale
        _ -> get_session(conn, "locale") || from_header(conn)
      end

    Gettext.put_locale(EmergencyResponseWeb.Gettext, locale)

    conn
    |> put_session("locale", locale)
    |> assign(:locale, locale)
  end

  defp from_header(conn) do
    case get_req_header(conn, "accept-language") do
      [value | _] -> if String.starts_with?(value, "en"), do: "en", else: "de"
      _ -> "de"
    end
  end
end
