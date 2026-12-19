defmodule EmergencyResponseWeb.SyncController do
  @moduledoc """
  The board's copy for the laptop in the command post (`EmergencyResponse.Standby`):
  `GET /sync/latest.db` with the header `Authorization: Bearer <board code>-<key>`, a
  standby key a board admin has created. The copy has no logins, like a download.
  The key is in a header, not in the address, so that it does not end up in logs.
  """
  use EmergencyResponseWeb, :controller

  require Logger

  alias EmergencyResponse.{Accounts, Backup, Boards}
  alias EmergencyResponse.Accounts.DeviceLink
  alias EmergencyResponseWeb.LoginLimiter

  def latest(conn, _params) do
    with :ok <- LoginLimiter.attempt(conn.remote_ip),
         {:ok, code, key} <- credentials(conn),
         %Boards.Board{} = board <- Boards.get(code),
         :ok <- Boards.enter(code),
         %DeviceLink{} = link <- Accounts.get_device_link_by_token(key, "standby") do
      LoginLimiter.reset(conn.remote_ip)
      Accounts.touch_device_link(link)

      case Backup.snapshot() do
        {:ok, _name, content} ->
          conn
          |> put_resp_content_type("application/vnd.sqlite3", nil)
          |> put_resp_header("cache-control", "no-store")
          |> put_resp_header("x-board-name", URI.encode(board.name))
          |> send_resp(200, content)

        {:error, reason} ->
          Logger.error("Copy for the standby laptop of board #{code} failed: #{reason}")
          send_resp(conn, 503, "The copy could not be made")
      end
    else
      {:wait, seconds} ->
        conn
        |> put_resp_header("retry-after", to_string(seconds))
        |> send_resp(429, "Too many wrong keys")

      {:error, :deactivated} ->
        send_resp(conn, 403, "The board is deactivated")

      _ ->
        send_resp(conn, 401, "Wrong or withdrawn standby key")
    end
  end

  defp credentials(conn) do
    with ["Bearer " <> value] <- get_req_header(conn, "authorization"),
         <<code::binary-size(6), "-", key::binary>> <- String.trim(value),
         true <- code =~ ~r/\A\d{6}\z/ do
      {:ok, code, key}
    else
      _ -> :error
    end
  end
end
