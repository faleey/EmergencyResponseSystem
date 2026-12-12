defmodule EmergencyResponseWeb.BoardLive.Helpers do
  @moduledoc "Shared by the board LiveView and its dialogs."
  use EmergencyResponseWeb, :verified_routes

  import Phoenix.LiveView

  @doc "Closes the dialog because what it shows was deleted in the meantime."
  def gone(socket, message) do
    socket
    |> put_flash(:error, message)
    |> push_patch(to: ~p"/")
  end

  @doc "Integer from a form or URL parameter, nil if it is none."
  def parse_int(value) when is_integer(value), do: value

  def parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  def parse_int(_), do: nil

  def parse_ids(ids) do
    ids |> List.wrap() |> Enum.map(&parse_int/1) |> Enum.reject(&is_nil/1) |> Enum.uniq()
  end
end
