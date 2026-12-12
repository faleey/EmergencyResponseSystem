defmodule EmergencyResponseWeb.LiveHooks do
  @moduledoc """
  on_mount hook: applies the session locale, the device's time zone and the login to
  LiveViews. With several boards the LiveView works on the board of the session, or of
  the QR code.
  """
  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 2]
  use Gettext, backend: EmergencyResponseWeb.Gettext

  alias EmergencyResponseWeb.JoinLink
  alias EmergencyResponseWeb.Plugs.RequirePin

  # Self check-in page: reachable with the QR code link, without the board PIN.
  def on_mount(:public, %{"token" => token}, session, socket) do
    locale = session["locale"] || "de"
    Gettext.put_locale(EmergencyResponseWeb.Gettext, locale)

    case JoinLink.enter_board(token) do
      :ok ->
        {:cont, assign(socket, locale: locale, tz_offset: tz_offset(connect_params(socket)))}

      {:error, _} ->
        {:halt,
         socket
         |> put_flash(
           :error,
           gettext(
             "This QR code is no longer valid. Please scan the current one at the firehouse."
           )
         )
         |> redirect(to: "/login")}
    end
  end

  def on_mount(:default, _params, session, socket) do
    locale = session["locale"] || "de"
    Gettext.put_locale(EmergencyResponseWeb.Gettext, locale)

    if RequirePin.enter(session) do
      {:cont, assign(socket, locale: locale, tz_offset: tz_offset(connect_params(socket)))}
    else
      {:halt, redirect(socket, to: "/login")}
    end
  end

  @doc "What the browser has sent along (see app.js), empty until it is connected."
  def connect_params(socket),
    do: if(connected?(socket), do: get_connect_params(socket) || %{}, else: %{})

  # Minutes ahead of UTC
  defp tz_offset(%{"tz_offset" => offset}) when is_integer(offset) and offset in -840..840,
    do: offset

  defp tz_offset(_), do: 0
end
