defmodule EmergencyResponse.Operations.Changes do
  @moduledoc """
  What every write has in common, whichever context it belongs to: its line in the
  journal, the new state for the board's pages (`EmergencyResponse.Operations.Snapshot`)
  and the notice to all open pages of the board, and to the phones that have turned
  notifications on (`EmergencyResponse.Push`).
  """
  alias EmergencyResponse.{Boards, Operations, Push, Repo}
  alias EmergencyResponse.Operations.{JournalEntry, Snapshot}

  @pubsub EmergencyResponse.PubSub

  def subscribe, do: Phoenix.PubSub.subscribe(@pubsub, topic())

  defp topic, do: "operations:#{Boards.current()}"

  @doc """
  Tells all pages that something has changed, if the result is a success, and returns the
  result. To be called once the transaction is committed.
  """
  def broadcast(result, actor, extra \\ %{})

  def broadcast({:ok, _} = result, actor, extra) do
    # First, so that the lists are up to date when a page shows a notice about the change.
    Snapshot.publish()
    meta = Map.put(extra, :actor, actor)
    Phoenix.PubSub.broadcast(@pubsub, topic(), {Operations, {:changed, meta}})
    # And the phones whose page is closed, if the write announced something for them.
    Push.flush()
    result
  end

  def broadcast(error, _actor, _extra) do
    Push.discard()
    error
  end

  @doc """
  Runs an update or deletion of a single record. If somebody else has deleted the record
  in the meantime, the result is `{:error, :not_found}`.
  """
  def unless_gone(fun) do
    fun.()
  rescue
    Ecto.StaleEntryError -> {:error, :not_found}
  end

  @doc "Writes a journal entry. Belongs in the transaction of the change it describes."
  def journal(event, params, actor, opts \\ []) do
    Repo.insert!(%JournalEntry{
      event: event,
      params: params,
      author: actor || "",
      incident_id: opts[:incident_id],
      team_id: opts[:team_id]
    })
  end
end
