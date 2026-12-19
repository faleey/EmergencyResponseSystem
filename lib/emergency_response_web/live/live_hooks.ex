defmodule EmergencyResponseWeb.LiveHooks do
  @moduledoc """
  on_mount hook: applies the session locale, the device's time zone and the login to
  LiveViews. With several boards the LiveView works on the board of the session, or of
  the QR code.
  """
  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 2]
  use Gettext, backend: EmergencyResponseWeb.Gettext

  alias EmergencyResponse.Accounts.Account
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

  # The board's pages: a person's login, or the laptop's PIN.
  def on_mount(:default, _params, session, socket),
    do: let_in(session, socket, [:account, :pin])

  # The big screen and the printout: also a device link.
  def on_mount(:display, _params, session, socket),
    do: let_in(session, socket, [:account, :pin, :device])

  # The logins of a board: only its admins.
  def on_mount(:admin, _params, session, socket) do
    case let_in(session, socket, [:account]) do
      {:cont, %{assigns: %{account: %Account{role: "admin"}}}} = cont -> cont
      {:cont, socket} -> {:halt, redirect(socket, to: "/")}
      halt -> halt
    end
  end

  # The overview of all boards: only the server's operator.
  def on_mount(:operator, _params, session, socket) do
    locale = session["locale"] || "de"
    Gettext.put_locale(EmergencyResponseWeb.Gettext, locale)

    if EmergencyResponseWeb.Operator.logged_in?(session),
      do: {:cont, assign(socket, locale: locale, tz_offset: tz_offset(connect_params(socket)))},
      else: {:halt, redirect(socket, to: "/operator/login")}
  end

  defp let_in(session, socket, allowed) do
    locale = session["locale"] || "de"
    Gettext.put_locale(EmergencyResponseWeb.Gettext, locale)
    access = RequirePin.access(session)

    cond do
      access == :none ->
        {:halt, redirect(socket, to: "/login")}

      RequirePin.kind(access) in allowed ->
        {:cont,
         assign(socket,
           locale: locale,
           tz_offset: tz_offset(connect_params(socket)),
           account: account(access)
         )}

      true ->
        {:halt, redirect(socket, to: RequirePin.home(access))}
    end
  end

  defp account({:account, account}), do: account
  defp account(_), do: nil

  @doc """
  Whom the journal names for what this page does: the person's login, otherwise the
  name typed on the device (laptop).
  """
  def actor(%{assigns: %{account: %Account{name: name}}}, _typed), do: name
  def actor(_socket, typed), do: typed |> to_string() |> String.trim()

  @doc "What the browser has sent along (see app.js), empty until it is connected."
  def connect_params(socket),
    do: if(connected?(socket), do: get_connect_params(socket) || %{}, else: %{})

  # Minutes ahead of UTC
  defp tz_offset(%{"tz_offset" => offset}) when is_integer(offset) and offset in -840..840,
    do: offset

  defp tz_offset(_), do: 0
end
