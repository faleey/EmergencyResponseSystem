defmodule EmergencyResponseWeb.LiveHooks do
  @moduledoc "on_mount hook: applies the session locale and the PIN check to LiveViews."
  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 3]

  alias EmergencyResponseWeb.Plugs.RequirePin

  # Self check-in page: reachable with the QR code link, without the board PIN.
  def on_mount(:public, _params, session, socket) do
    locale = session["locale"] || "de"
    Gettext.put_locale(EmergencyResponseWeb.Gettext, locale)
    {:cont, assign(socket, :locale, locale)}
  end

  def on_mount(:default, _params, session, socket) do
    locale = session["locale"] || "de"
    Gettext.put_locale(EmergencyResponseWeb.Gettext, locale)

    if RequirePin.authorized?(session) do
      {:cont, assign(socket, :locale, locale)}
    else
      {:halt, redirect(socket, to: "/login")}
    end
  end
end
