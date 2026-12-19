defmodule EmergencyResponse.Operations.Snapshot do
  @moduledoc """
  The data the board, the big screen and the printout show, loaded once per change
  instead of once per open page.

  After every change, `EmergencyResponse.Operations.Changes` calls `publish/0` in the
  process that made it. That process loads the snapshot and sends it to every page that
  called `subscribe/0`, as `{EmergencyResponse.Operations.Snapshot, snapshot}`. Pages
  opening load their own with `load/0`.

  Loads that are published run one after the other, so each one has seen everything
  committed before it. A change whose snapshot somebody else has already published is
  not loaded again, so a burst of changes needs fewer loads than changes, and with no
  page subscribed nothing is loaded at all. The `:version` grows with every load: a
  page keeps the newest it has received (`newer?/2`), even if an older one arrives late.
  """
  require Logger

  alias EmergencyResponse.{Boards, Messaging, Operations, Personnel, Repo}

  @journal_limit 200

  @doc "How many journal entries the snapshot has, and a page of older ones."
  def journal_limit, do: @journal_limit

  @doc "Keeps track of the subscribed pages; started by the application."
  def child_spec(_opts), do: Registry.child_spec(keys: :duplicate, name: __MODULE__)

  @doc """
  The current process receives `{EmergencyResponse.Operations.Snapshot, snapshot}`
  after every change of the current board, until it ends.
  """
  def subscribe do
    {:ok, _} = Registry.register(__MODULE__, Boards.current(), nil)
    :ok
  end

  @doc """
  Loads the snapshot of the current board, in one read transaction so that its parts
  agree with each other.
  """
  def load do
    version = System.unique_integer([:monotonic])

    {:ok, snapshot} =
      Repo.transact(
        fn ->
          {journal, journal_older?} = Operations.journal_page(limit: @journal_limit)

          {:ok,
           %{
             version: version,
             settings: Operations.get_settings(),
             # Filtered by the pages, so that changing the filter needs no query.
             incidents: Operations.list_incidents(:all),
             teams: Operations.list_teams(),
             stations: Operations.list_stations(),
             stats: Operations.stats(),
             incident_types: Operations.list_incident_types(),
             # The newest entries; a page loads older ones itself when somebody asks.
             journal: journal,
             journal_older?: journal_older?,
             announcements: Messaging.active_announcements(),
             unconfirmed_member_ids: Messaging.unconfirmed_member_ids(),
             present_members: Personnel.present_members(),
             pending_phones: Personnel.count_pending_phones()
           }}
        end,
        # Reads only: an immediate transaction would wait for the write lock.
        mode: :deferred
      )

    snapshot
  end

  @doc "Whether `snapshot` is newer than what the page shows (`nil`: nothing yet)."
  def newer?(snapshot, nil), do: is_map(snapshot)
  def newer?(snapshot, %{version: shown}), do: snapshot.version > shown

  @doc "The incidents for a filter (:active, :done or :all), in the board's order."
  def incidents(%{incidents: incidents}, :all), do: incidents
  def incidents(%{incidents: incidents}, :active), do: Enum.reject(incidents, &done?/1)
  def incidents(%{incidents: incidents}, :done), do: Enum.filter(incidents, &done?/1)

  defp done?(incident), do: incident.status == "done"

  @doc """
  Sends the current state to all subscribed pages. To be called once a change is
  committed. Never fails: the change is saved, and the pages catch up with the next one.
  """
  def publish do
    committed = System.unique_integer([:monotonic])
    key = Boards.current()

    :global.trans({{__MODULE__, key}, self()}, fn -> publish_after(committed, key) end, [node()])
    :ok
  rescue
    error ->
      Logger.error("Could not send the board to the open pages: #{Exception.message(error)}")
      :ok
  end

  defp publish_after(committed, key) do
    # Nobody to send it to, or somebody started a load after this change was committed
    # and has sent it.
    if Registry.lookup(__MODULE__, key) != [] and published(key) < committed do
      snapshot = load()

      Registry.dispatch(__MODULE__, key, fn pages ->
        for {pid, _} <- pages, do: send(pid, {__MODULE__, snapshot})
      end)

      put_published(key, snapshot.version)
    end
  end

  # Version of the last snapshot sent, per board; before the first, below all versions.
  defp published(key) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      nil -> -(2 ** 63)
      ref -> :atomics.get(ref, 1)
    end
  end

  defp put_published(key, version) do
    ref =
      case :persistent_term.get({__MODULE__, key}, nil) do
        nil ->
          ref = :atomics.new(1, signed: true)
          :persistent_term.put({__MODULE__, key}, ref)
          ref

        ref ->
          ref
      end

    :atomics.put(ref, 1, version)
  end
end
