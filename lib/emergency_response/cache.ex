defmodule EmergencyResponse.Cache do
  @moduledoc """
  Small values that are read often and change now and then, mostly per board: the
  result of the last backup, the incident types, the database pool of a running board.

  In ETS and not in `:persistent_term`: changing a persistent term makes every process of
  the server go through a garbage collection, and a server for a whole canton has
  thousands of open pages while each board's backup status changes every few minutes.
  Values that are written once and never changed may stay in `:persistent_term`.

  The process only owns the table and does nothing else, so it does not crash.
  """
  use GenServer

  @table __MODULE__

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def get(key, default \\ nil) do
    case :ets.lookup(@table, key) do
      [{_, value}] -> value
      [] -> default
    end
  end

  def put(key, value) do
    true = :ets.insert(@table, {key, value})
    :ok
  end

  def delete(key) do
    true = :ets.delete(@table, key)
    :ok
  end

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, nil}
  end
end
