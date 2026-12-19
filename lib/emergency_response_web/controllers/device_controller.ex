defmodule EmergencyResponseWeb.DeviceController do
  @moduledoc """
  Opens a board's big screen on a device with its device link
  (`/device/<board code>-<token>`), without a personal login. The device sees only the
  big screen and the printout, until a board admin withdraws the link.
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.{Accounts, Boards}
  alias EmergencyResponse.Accounts.DeviceLink
  alias EmergencyResponse.Boards.Board
  alias EmergencyResponseWeb.LoginLimiter
  alias EmergencyResponseWeb.Plugs.RequirePin

  def show(conn, %{"token" => <<code::binary-size(6), "-", token::binary>>}) do
    with :ok <- LoginLimiter.attempt(conn.remote_ip),
         %Board{} = board <- Boards.get(code),
         :ok <- Boards.enter(board.code),
         %DeviceLink{} = link <- Accounts.get_device_link_by_token(token) do
      LoginLimiter.reset(conn.remote_ip)
      link = Accounts.touch_device_link(link)

      conn
      |> configure_session(renew: true)
      |> RequirePin.log_in(board, link)
      |> redirect(to: ~p"/screen")
    else
      _ -> invalid(conn)
    end
  end

  def show(conn, _params), do: invalid(conn)

  defp invalid(conn) do
    conn
    |> put_flash(:error, gettext("This device link is not valid (any more)."))
    |> redirect(to: ~p"/login")
  end
end
