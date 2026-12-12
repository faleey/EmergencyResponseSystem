defmodule EmergencyResponseWeb.BoardLive.Helpers do
  @moduledoc "Shared by the board LiveView and its dialogs."
  use EmergencyResponseWeb, :verified_routes
  use Gettext, backend: EmergencyResponseWeb.Gettext

  import Phoenix.LiveView

  @doc "Closes the dialog because what it shows was deleted in the meantime."
  def gone(socket, message) do
    socket
    |> put_flash(:error, message)
    |> push_patch(to: ~p"/")
  end

  @doc "What to tell somebody whose change was turned down."
  def error_message(:incident_closed),
    do: gettext("This incident is closed. Reopen it before assigning teams.")

  def error_message(_), do: gettext("Could not save.")

  @doc "What this user has entered themselves: the form's parameters for the changed fields."
  def own_params(params, changes),
    do: Map.take(params, Enum.map(Map.keys(changes), &to_string/1))

  @doc """
  This user's selection, carried over to what others have selected in the meantime:
  what they have added and removed since `initial`, applied to `current`.
  """
  def merge_ids(current, initial, selected),
    do: Enum.uniq(current ++ (selected -- initial)) -- (initial -- selected)

  @doc """
  The state a form is based on, for a hidden input of the form.

  After a lost connection the dialog is opened anew with the current state, and the
  browser sends what its form contained before. Only with this can be told apart what
  the user has entered and what somebody else has changed since.
  """
  def encode_base(record, fields, extra \\ %{}),
    do: record |> Map.take([:id | fields]) |> Map.merge(extra) |> Jason.encode!()

  @doc """
  Reads it back as `{record, all decoded values}`, with the other fields as in `current`.
  Nil if the form is based on `current` already, or on nothing usable.
  """
  def decode_base(text, %schema{id: id} = current, fields) when is_binary(text) and id != nil do
    with {:ok, %{"id" => ^id} = values} <- Jason.decode(text),
         {:ok, seen} <- cast_fields(schema, values, fields),
         true <- seen != Map.take(current, fields) do
      {struct!(current, seen), values}
    else
      _ -> nil
    end
  end

  def decode_base(_, _, _), do: nil

  defp cast_fields(schema, values, fields) do
    Enum.reduce_while(fields, {:ok, %{}}, fn field, {:ok, seen} ->
      case Ecto.Type.cast(schema.__schema__(:type, field), values[to_string(field)]) do
        {:ok, value} -> {:cont, {:ok, Map.put(seen, field, value)}}
        _ -> {:halt, :error}
      end
    end)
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
