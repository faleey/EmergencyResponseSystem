defmodule EmergencyResponse.Standby do
  @moduledoc """
  The laptop in the command post as standby for a board on a server: it fetches the
  board's copy every few minutes, so that it can take over if the server cannot be
  reached any more, without anybody having downloaded a copy in time.

  Configured on the laptop (a single board) with the server's address and the board's
  standby key, which a board admin creates on the server (`/accounts`):

      config :emergency_response, EmergencyResponse.Standby,
        url: "https://board.example.com", key: "482913-…", interval_minutes: 5

  The server answers at `GET /sync/latest.db` (`EmergencyResponseWeb.SyncController`)
  with a copy without logins. It is kept as `standby/server.db` next to the laptop's
  database. `take_over/1` replaces the laptop's board by it, after archiving the
  laptop's own state. Both have to run the same version.
  """
  use GenServer

  require Logger

  alias EmergencyResponse.{Backup, Boards, Cache, Repo}
  alias EmergencyResponse.Operations.{Changes, IncidentTypes}
  alias Exqlite.Sqlite3

  ## Configuration

  @doc "Whether this laptop fetches a board's copy."
  def enabled?,
    do:
      not Boards.enabled?() and config()[:url] not in [nil, ""] and
        config()[:key] not in [nil, ""]

  defp config, do: Application.get_env(:emergency_response, __MODULE__, [])

  @doc "The process, only if `enabled?/0`."
  def children, do: if(enabled?(), do: [__MODULE__], else: [])

  @doc "Where the newest copy from the server is kept."
  def copy_path do
    Repo.config()[:database] |> Path.dirname() |> Path.join("standby/server.db")
  end

  @doc """
  The last fetch: `%{at: when the newest copy was fetched (UTC) or nil, local: the same
  in the laptop's time, board: the board's name, error: text of the last failure or nil}`.
  """
  def status,
    do: Cache.get({__MODULE__, :status}, %{at: nil, local: nil, board: nil, error: nil})

  defp put_status(changes), do: Cache.put({__MODULE__, :status}, Map.merge(status(), changes))

  ## Fetching

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Fetches the copy now. Returns `:ok` or `{:error, text}`."
  def fetch_now, do: GenServer.call(__MODULE__, :fetch, :timer.minutes(2))

  @impl true
  def init(_opts) do
    Process.send_after(self(), :fetch, :timer.seconds(5))
    {:ok, nil}
  end

  @impl true
  def handle_info(:fetch, state) do
    _ = fetch()
    Process.send_after(self(), :fetch, :timer.minutes(config()[:interval_minutes] || 5))
    {:noreply, state}
  end

  @impl true
  def handle_call(:fetch, _from, state), do: {:reply, fetch(), state}

  defp fetch do
    case download() do
      {:ok, board} ->
        put_status(%{
          at: DateTime.utc_now(:second),
          local: NaiveDateTime.local_now(),
          board: board,
          error: nil
        })

        :ok

      {:error, reason} = error ->
        Logger.warning("Standby copy could not be fetched: #{reason}")
        put_status(%{error: reason})
        error
    end
  end

  defp download do
    url = String.trim_trailing(config()[:url], "/") <> "/sync/latest.db"

    options =
      [
        url: url,
        auth: {:bearer, config()[:key]},
        decode_body: false,
        retry: false,
        receive_timeout: :timer.seconds(60)
      ] ++ (config()[:req_options] || [])

    case Req.get(options) do
      {:ok, %{status: 200, body: body} = response} ->
        with :ok <- keep(body) do
          {:ok,
           response |> Req.Response.get_header("x-board-name") |> List.first("") |> URI.decode()}
        end

      {:ok, %{status: status}} when status in [401, 403] ->
        {:error, "the server refused the standby key (withdrawn, or the board deactivated)"}

      {:ok, %{status: 429}} ->
        {:error, "the server refuses for a while after too many wrong keys"}

      {:ok, %{status: status}} ->
        {:error, "the server answered HTTP #{status}"}

      {:error, exception} ->
        {:error, "the server cannot be reached (#{Exception.message(exception)})"}
    end
  end

  # Written next to the old copy and renamed once it is checked, so a broken download
  # never replaces a good copy.
  # sobelow_skip ["Traversal.FileModule"]
  defp keep(body) do
    path = copy_path()
    partial = path <> ".partial"
    File.mkdir_p!(Path.dirname(path))

    with :ok <- File.write(partial, body),
         {:ok, _versions} <- versions(partial),
         :ok <- File.rename(partial, path) do
      :ok
    else
      {:error, reason} ->
        File.rm(partial)
        {:error, "the copy is not usable: #{text(reason)}"}
    end
  end

  # The migrations a database has, as a check that it is one of ours.
  defp versions(path) do
    with {:ok, conn} <- Sqlite3.open(path, mode: :readonly) do
      try do
        with {:ok, statement} <-
               Sqlite3.prepare(conn, "SELECT version FROM schema_migrations ORDER BY version"),
             {:ok, rows} <- Sqlite3.fetch_all(conn, statement) do
          {:ok, List.flatten(rows)}
        end
      after
        Sqlite3.close(conn)
      end
    end
  end

  ## Taking over

  @doc """
  Replaces the laptop's board by the newest copy from the server: incidents, journal,
  units, people, settings, everything. The laptop's own state is archived first; if
  that fails, nothing is replaced. All open pages show the new state.

  Returns `{:ok, fetched}` with the local time the copy was fetched, or
  `{:error, :no_copy | :other_version | {:archive, reason} | reason}`.
  """
  def take_over(actor) do
    path = copy_path()
    fetched = status().local

    with true <- File.exists?(path) || {:error, :no_copy},
         {:ok, theirs} <- versions(path),
         {:ok, %{rows: ours}} <-
           Repo.query("SELECT version FROM schema_migrations ORDER BY version"),
         true <- theirs == List.flatten(ours) || {:error, :other_version},
         {:ok, _} <- archive(),
         {:ok, _} <- replace(path, actor, fetched) do
      IncidentTypes.refresh()
      Changes.broadcast({:ok, nil}, actor, %{replaced: true, settings: true})
      {:ok, fetched}
    end
  end

  defp archive do
    case Backup.archive() do
      {:ok, path} -> {:ok, path}
      {:error, reason} -> {:error, {:archive, reason}}
    end
  end

  # In one transaction: either the whole copy is there, or nothing changed. The copy is
  # read into memory first; a board's data are a few megabytes. The names of tables and
  # columns are the laptop's own (sqlite_master), quoted; the values are parameters.
  # sobelow_skip ["SQL.Query"]
  defp replace(path, actor, fetched) do
    tables = for table <- tables(), do: {table, columns(table)}

    with {:ok, data} <- read_copy(path, tables) do
      Repo.transact(fn ->
        Repo.query!("PRAGMA defer_foreign_keys = ON")

        for {table, columns, rows} <- data do
          Repo.query!("DELETE FROM #{quote_name(table)}")
          insert(table, columns, rows)
        end

        time = if fetched, do: Calendar.strftime(fetched, "%d.%m.%Y %H:%M"), else: "?"
        Changes.journal("standby_taken_over", %{"time" => time}, actor)
        {:ok, :replaced}
      end)
    end
  end

  # SQLite takes at most 32766 values in one statement.
  defp insert(_table, _columns, []), do: :ok

  # sobelow_skip ["SQL.Query"]
  defp insert(table, columns, rows) do
    names = Enum.map_join(columns, ", ", &quote_name/1)
    row = "(" <> Enum.map_join(columns, ", ", fn _ -> "?" end) <> ")"

    for chunk <- Enum.chunk_every(rows, max(div(32_000, length(columns)), 1)) do
      Repo.query!(
        "INSERT INTO #{quote_name(table)} (#{names}) VALUES " <>
          Enum.map_join(chunk, ", ", fn _ -> row end),
        List.flatten(chunk)
      )
    end

    :ok
  end

  defp read_copy(path, tables) do
    with {:ok, conn} <- Sqlite3.open(path, mode: :readonly) do
      try do
        Enum.reduce_while(tables, {:ok, []}, fn {table, columns}, {:ok, acc} ->
          sql =
            "SELECT #{Enum.map_join(columns, ", ", &quote_name/1)} FROM #{quote_name(table)}"

          with {:ok, statement} <- Sqlite3.prepare(conn, sql),
               {:ok, rows} <- Sqlite3.fetch_all(conn, statement) do
            {:cont, {:ok, [{table, columns, rows} | acc]}}
          else
            {:error, reason} -> {:halt, {:error, "the copy is not usable: #{text(reason)}"}}
          end
        end)
      after
        Sqlite3.close(conn)
      end
    end
  end

  # The board's tables, without SQLite's own and the list of migrations.
  defp tables do
    %{rows: rows} =
      Repo.query!(
        "SELECT name FROM sqlite_master WHERE type = 'table' " <>
          "AND name NOT LIKE 'sqlite_%' AND name != 'schema_migrations' ORDER BY name"
      )

    List.flatten(rows)
  end

  defp columns(table) do
    %{rows: rows} = Repo.query!("SELECT name FROM pragma_table_info(?1)", [table])
    List.flatten(rows)
  end

  defp quote_name(name), do: ~s("#{String.replace(name, ~s("), ~s(""))}")

  defp text(reason) when is_binary(reason), do: reason
  defp text(reason) when is_atom(reason), do: reason |> :file.format_error() |> to_string()
  defp text(reason), do: inspect(reason)
end
