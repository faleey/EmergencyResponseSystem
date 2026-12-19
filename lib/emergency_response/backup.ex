defmodule EmergencyResponse.Backup do
  @moduledoc """
  Copies of the database while the board is running.

  Writes `backup-<time>.db` to the configured folder at a fixed interval and
  keeps the newest ones. `archive/0` writes `archive-<time>.db`, which is never
  deleted; it is called before an event is reset.

  The copies are made with SQLite's `VACUUM INTO`. Unlike copying the database
  file, this includes changes that are still in the `-wal` file.

  Configured in `config/runtime.exs`:

      config :emergency_response, EmergencyResponse.Backup,
        dir: "/path", interval_minutes: 5, archive_keep_days: 365

  With `archive_keep_days: n`, archives and the copies kept before an update
  (`update-<time>.db`) are deleted after `n` days, here and away from the server;
  without it they are kept for good.

  Without `:dir` there are no backups. The folder has to exist: if it is on a USB
  stick that was pulled out, creating it would silently write to the internal disk.

  With `EmergencyResponse.Offsite` configured, every backup and archive is also copied
  to object storage away from the server.
  """
  use GenServer

  require Logger

  alias EmergencyResponse.{Alerts, Boards, Cache, Offsite, Repo}
  alias Exqlite.Sqlite3

  # One day at the default interval.
  @keep 288

  @doc "Backups of the only board, or with `board: code` of one of several."
  def start_link(opts) do
    opts = List.wrap(opts)
    server = if opts[:board], do: [], else: [name: __MODULE__]
    GenServer.start_link(__MODULE__, opts[:board], server)
  end

  @doc "Folder for the backups, or nil if they are switched off."
  def dir do
    case Boards.current() do
      nil -> config()[:dir]
      code -> code |> Boards.path() |> Path.join("backups")
    end
  end

  @doc """
  Result of the last scheduled backup: `%{at: time of the last good one or nil,
  error: text or nil}`, and the same for its copy away from the server as
  `offsite_at` and `offsite_error`.
  """
  def status, do: status(Boards.current())

  @doc "Like `status/0`, for the board `code` (nil: the only board)."
  def status(code),
    do:
      Cache.get({__MODULE__, code}, %{
        at: nil,
        error: nil,
        offsite_at: nil,
        offsite_error: nil
      })

  @doc "Keeps the current state for good. `{:ok, nil}` if backups are switched off."
  def archive do
    case dir() do
      nil ->
        {:ok, nil}

      dir ->
        with {:ok, path} <- write(database(), dir, "archive") do
          copy_offsite(fn -> Offsite.upload_archive(path) end, "archive")
          {:ok, path}
        end
    end
  end

  @doc """
  Before a new version brings the database up to date: keeps its state as
  `update-<time>.db` in `dir`, if the database is not new and one of `versions` (all
  migrations of the new version) has not run on it yet. Like an archive, it is not
  deleted. If it cannot be written, the update goes ahead (a board that does not start
  is worse) and the operator is alerted.
  """
  def before_update(database, dir, versions) do
    with {:ok, [_ | _] = applied} <- applied_versions(database),
         [_ | _] <- versions -- applied do
      case dir && write(database, dir, "update") do
        {:ok, path} ->
          Logger.info("State before the update kept in #{path}")
          {:ok, path}

        other ->
          reason = if other, do: elem(other, 1), else: "backups are switched off"
          text = "#{Path.dirname(database)}: no copy before the update: #{reason}"
          Logger.error(text)
          Alerts.failed({:update, database}, text)
          {:error, reason}
      end
    else
      _ -> :ok
    end
  end

  # The migrations that ran on the file, without starting a Repo for it.
  defp applied_versions(database) do
    with {:ok, conn} <- Sqlite3.open(database, mode: :readonly) do
      try do
        with {:ok, statement} <- Sqlite3.prepare(conn, "SELECT version FROM schema_migrations"),
             {:ok, rows} <- Sqlite3.fetch_all(conn, statement) do
          :ok = Sqlite3.release(conn, statement)
          {:ok, List.flatten(rows)}
        end
      after
        Sqlite3.close(conn)
      end
    end
  end

  @doc false
  # Started before Ecto.Migrator with a single board.
  def start_before_update do
    versions = for {_status, version, _name} <- Ecto.Migrator.migrations(Repo), do: version
    before_update(Repo.config()[:database], config()[:dir], versions)
    :ignore
  end

  @doc """
  The current state as `{:ok, file name, content}`, for downloading. Independent of
  the backup folder. Without the logins and device links: the copy is for a laptop,
  which has its PIN, and must not carry the password hashes along.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def snapshot(database \\ database()) do
    with {:ok, path} <- write(database, System.tmp_dir!(), "board") do
      try do
        with :ok <- without_logins(path) do
          read_copy(path)
        end
      after
        File.rm(path)
      end
    end
  end

  # Deleted rows would stay in the file's free pages until VACUUM.
  defp without_logins(path) do
    with {:ok, conn} <- Sqlite3.open(path) do
      try do
        Enum.reduce_while(
          [
            "DELETE FROM accounts",
            "DELETE FROM device_links",
            # Addresses of the phones' notifications: of no use on another computer.
            "DELETE FROM push_subscriptions",
            "VACUUM"
          ],
          :ok,
          fn sql, :ok ->
            case Sqlite3.execute(conn, sql) do
              :ok -> {:cont, :ok}
              # A copy from before personal logins has no such tables.
              {:error, "no such table" <> _} -> {:cont, :ok}
              {:error, reason} -> {:halt, {:error, to_text(reason)}}
            end
          end
        )
      after
        Sqlite3.close(conn)
      end
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp read_copy(path) do
    case File.read(path) do
      {:ok, content} -> {:ok, Path.basename(path), content}
      {:error, reason} -> {:error, to_text(reason)}
    end
  end

  @doc "Writes a copy of the database file to `dir` and returns its path."
  # sobelow_skip ["Traversal.FileModule"]
  def write(database, dir, prefix) do
    target = Path.join(dir, "#{prefix}-#{timestamp()}.db")
    # Only complete copies get the final name.
    partial = target <> ".partial"

    with :ok <- check_dir(dir),
         :ok <- vacuum_into(database, partial),
         :ok <- File.rename(partial, target) do
      {:ok, target}
    else
      {:error, reason} ->
        _ = File.rm(partial)
        {:error, to_text(reason)}
    end
  end

  @doc "Deletes all but the `keep` newest scheduled backups and what was left unfinished."
  # sobelow_skip ["Traversal.FileModule"]
  def prune(dir, keep \\ @keep) do
    old =
      dir |> Path.join("backup-*.db") |> Path.wildcard() |> Enum.sort(:desc) |> Enum.drop(keep)

    unfinished = dir |> Path.join("backup-*.db.partial") |> Path.wildcard()
    Enum.each(old ++ unfinished, &File.rm/1)
  end

  ## Schedule

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def init(board) do
    if board do
      Boards.enter_from_supervisor(board)
      File.mkdir_p!(dir())
    end

    if dir(), do: Process.send_after(self(), :backup, :timer.seconds(10))
    # The day whose copy away from the server has been written, and the day whose
    # old archives have been deleted.
    {:ok, %{last_run: nil, daily: nil, cleaned: nil}}
  end

  @impl true
  def handle_info(:backup, state) do
    started = System.os_time(:second)

    state =
      if unchanged?(state.last_run) do
        put_status(%{status() | at: now()})
        state
      else
        run(state)
      end

    state = clean_up(state)
    Process.send_after(self(), :backup, :timer.minutes(config()[:interval_minutes] || 5))
    {:noreply, %{state | last_run: started}}
  end

  # Once a day, also for a board nobody uses.
  defp clean_up(state) do
    today = NaiveDateTime.local_now() |> NaiveDateTime.to_date()

    with days when is_integer(days) <- config()[:archive_keep_days],
         true <- state.cleaned != today do
      oldest = Date.add(today, -days)
      prune_archives(dir(), oldest)

      case if(Offsite.enabled?(), do: Offsite.prune_archives(oldest), else: :ok) do
        :ok ->
          %{state | cleaned: today}

        {:error, reason} ->
          # Tried again at the next backup.
          Logger.error("Deleting old archives away from the server failed: #{reason}")
          state
      end
    else
      _ -> state
    end
  end

  @doc """
  Deletes the archives and the copies from before an update in `dir` written before
  the day `oldest`.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def prune_archives(dir, %Date{} = oldest) do
    for file <- Path.wildcard(Path.join(dir, "{archive,update}-*.db")),
        date = file_date(Path.basename(file)),
        date && Date.compare(date, oldest) == :lt do
      File.rm(file)
    end

    :ok
  end

  @doc false
  # The day in a name written by `write/3`, e.g. `archive-20261219-163000-123456.db`.
  def file_date(name) do
    with [_, y, m, d] <- Regex.run(~r/^(?:archive|update|backup)-(\d{4})(\d{2})(\d{2})-/, name),
         {:ok, date} <- Date.new(String.to_integer(y), String.to_integer(m), String.to_integer(d)),
         do: date,
         else: (_ -> nil)
  end

  # Most of the time nothing happens. Without this, the copies of the last event would
  # be pushed out by identical ones within a day. A failed copy is tried again.
  defp unchanged?(last_run) do
    last_run != nil and status().error == nil and status().offsite_error == nil and
      dir() |> Path.join("backup-*.db") |> Path.wildcard() != [] and
      Enum.all?([database(), database() <> "-wal"], fn file ->
        case File.stat(file, time: :posix) do
          {:ok, %{mtime: changed}} -> changed < last_run
          {:error, _} -> true
        end
      end)
  end

  defp run(state) do
    case write(database(), dir(), "backup") do
      {:ok, path} ->
        prune(dir())
        put_status(%{status() | at: now(), error: nil})
        Alerts.resolved({:backup, Boards.current()})
        today = NaiveDateTime.local_now() |> NaiveDateTime.to_date()
        daily = if state.daily != today, do: today

        if copy_offsite(fn -> Offsite.upload_backup(path, daily: daily) end, "backup") == :ok,
          do: %{state | daily: today},
          else: state

      {:error, reason} ->
        Logger.error("Backup to #{dir()} failed: #{reason}")
        put_status(%{status() | error: reason})
        Alerts.failed({:backup, Boards.current()}, "#{board_label()}: backup failed: #{reason}")
        state
    end
  end

  # Nothing to do without object storage; a failure is kept for the settings and logged.
  defp copy_offsite(upload, what) do
    if Offsite.enabled?() do
      case upload.() do
        :ok ->
          put_status(%{status() | offsite_at: now(), offsite_error: nil})
          Alerts.resolved({:offsite, Boards.current()})
          :ok

        {:error, reason} = error ->
          Logger.error("Copy of the #{what} away from the server failed: #{reason}")
          put_status(%{status() | offsite_error: reason})

          Alerts.failed(
            {:offsite, Boards.current()},
            "#{board_label()}: copy away from the server failed: #{reason}"
          )

          error
      end
    else
      :ok
    end
  end

  ## Helpers

  defp config, do: Application.get_env(:emergency_response, __MODULE__, [])

  defp status_key, do: {__MODULE__, Boards.current()}
  defp put_status(status), do: Cache.put(status_key(), status)
  defp now, do: DateTime.utc_now(:second)

  defp board_label do
    if code = Boards.current(), do: "Board #{code}", else: "The board"
  end

  defp database do
    case Boards.current() do
      nil -> Repo.config()[:database]
      code -> code |> Boards.path() |> Path.join("board.db")
    end
  end

  defp check_dir(dir), do: if(File.dir?(dir), do: :ok, else: {:error, :enoent})

  # With a connection of its own, as VACUUM is not possible within a transaction.
  # sobelow_skip ["Traversal.FileModule"]
  defp vacuum_into(database, target) do
    _ = File.rm(target)

    with {:ok, conn} <- Sqlite3.open(database, mode: :readwrite) do
      try do
        with :ok <- Sqlite3.execute(conn, "PRAGMA busy_timeout = 5000"),
             do: Sqlite3.execute(conn, "VACUUM INTO '#{String.replace(target, "'", "''")}'")
      after
        Sqlite3.close(conn)
      end
    end
  end

  # Local time, as people look for "the state at half past two". The milliseconds
  # keep two archives apart.
  defp timestamp do
    NaiveDateTime.local_now()
    |> NaiveDateTime.add(System.system_time(:millisecond) |> rem(1000), :millisecond)
    |> Calendar.strftime("%Y%m%d-%H%M%S-%f")
  end

  defp to_text(reason) when is_atom(reason), do: reason |> :file.format_error() |> to_string()
  defp to_text(reason) when is_binary(reason), do: reason
  defp to_text(reason), do: inspect(reason)
end
