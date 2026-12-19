defmodule EmergencyResponse.Boards do
  @moduledoc """
  Several separate boards in one installation, one per fire brigade. Used on the
  internet; in a command post's own network there is just one board and no code.

  Every board has a folder named after its six-digit code:

      <boards_dir>/482913/board.json   name, (encrypted) password, active
      <boards_dir>/482913/board.db     its own database
      <boards_dir>/482913/backups/

  A process (request, LiveView) works on the one board it has entered with `enter/1`.
  From then on `EmergencyResponse.Repo` uses that board's database. The shared
  default database is not running in this mode, so code that forgets to enter a board
  fails instead of reading the data of another one.

  A process started from there does not inherit the board. Start it with `async/1`,
  `start_task/1` or `bind/1`, never with `Task` or `spawn` directly.
  """
  require Logger

  alias EmergencyResponse.{Alerts, Backup, Cache, Offsite, Repo}
  alias EmergencyResponse.Boards.Board
  alias Exqlite.Sqlite3

  # Without characters that are easily confused: 0/o, 1/l/i.
  @alphabet ~c"abcdefghjkmnpqrstuvwxyz23456789"
  @max_name 80

  ## Supervision

  def child_spec(_opts) do
    children = [
      {Registry, keys: :unique, name: __MODULE__.Registry},
      {DynamicSupervisor, name: __MODULE__.Running},
      %{id: :start_all, start: {__MODULE__, :start_all, []}}
    ]

    %{
      id: __MODULE__,
      type: :supervisor,
      start: {Supervisor, :start_link, [children, [strategy: :one_for_all]]}
    }
  end

  @doc false
  # sobelow_skip ["Traversal.FileModule"]
  def start_all do
    File.mkdir_p!(dir())

    for %Board{code: code, active: true} <- list(), {:error, reason} <- [ensure_running(code)] do
      # The others have to work nevertheless.
      Logger.error("Board #{code} could not be started: #{inspect(reason)}")
    end

    :ignore
  end

  # Starting happens one after the other in the DynamicSupervisor.
  defp ensure_running(code) do
    if repo = running_repo(code) do
      {:ok, repo}
    else
      spec = %{
        id: code,
        type: :supervisor,
        # Started again when somebody opens the board; must not take the others down.
        restart: :temporary,
        start:
          {Supervisor, :start_link,
           [
             [
               %{id: :repo, type: :supervisor, start: {__MODULE__, :start_repo, [code]}},
               {Backup, board: code}
             ],
             [strategy: :rest_for_one, name: {:via, Registry, {__MODULE__.Registry, code}}]
           ]}
      }

      case DynamicSupervisor.start_child(__MODULE__.Running, spec) do
        {:ok, _} -> {:ok, running_repo(code)}
        {:error, {:already_started, _}} -> {:ok, running_repo(code)}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc false
  # sobelow_skip ["Traversal.FileModule"]
  def start_repo(code) do
    database = Path.join(path(code), "board.db")
    :ok = create_database(database)

    backups = Path.join(path(code), "backups")
    File.mkdir_p!(backups)
    Backup.before_update(database, backups, Enum.map(migrations(), &elem(&1, 0)))

    opts = [
      name: nil,
      database: database,
      pool: DBConnection.ConnectionPool,
      pool_size: 3
    ]

    with {:ok, pid} <- Repo.start_link(opts) do
      Ecto.Migrator.run(Repo, migrations(), :up, all: true, dynamic_repo: pid, log: false)
      Cache.put({__MODULE__, code}, pid)
      {:ok, pid}
    end
  end

  # The connections of the pool would otherwise get in each other's way when all of
  # them switch a new file to write-ahead logging.
  defp create_database(path) do
    with {:ok, conn} <- Sqlite3.open(path) do
      result = Sqlite3.execute(conn, "PRAGMA journal_mode = WAL")
      _ = Sqlite3.close(conn)
      result
    end
  end

  # Loaded once, as Ecto would otherwise compile the files again for every new board.
  # sobelow_skip ["RCE.Compile"]
  defp migrations do
    key = {__MODULE__, :migrations}

    with nil <- :persistent_term.get(key, nil) do
      migrations =
        for file <-
              Repo |> Ecto.Migrator.migrations_path() |> Path.join("*.exs") |> Path.wildcard(),
            {version, _} <- [file |> Path.basename() |> Integer.parse()] do
          [{module, _} | _] = Code.compile_file(file)
          {version, module}
        end

      :persistent_term.put(key, migrations)
      migrations
    end
  end

  @doc """
  For the health check: the boards' supervisor runs and the database of a running board
  answers (any one, so a request does not start a board).
  """
  def responsive? do
    codes = Registry.select(__MODULE__.Registry, [{{:"$1", :_, :_}, [], [:"$1"]}])

    cond do
      Process.whereis(__MODULE__.Running) == nil ->
        false

      codes == [] ->
        true

      repo = codes |> Enum.random() |> running_repo() ->
        before = Repo.get_dynamic_repo()
        Repo.put_dynamic_repo(repo)

        try do
          match?({:ok, _}, Repo.query("SELECT 1", []))
        after
          Repo.put_dynamic_repo(before)
        end

      # Stopped between the two lines.
      true ->
        true
    end
  end

  defp running_repo(code) do
    pid = Cache.get({__MODULE__, code})
    if pid && Process.alive?(pid), do: pid
  end

  ## The board of the current process

  @doc "Makes this process work on the board."
  def enter(code) do
    with %Board{active: true} <- get(code),
         {:ok, repo} when is_pid(repo) <- ensure_running(code) do
      put_current(code, repo)
    else
      nil ->
        {:error, :not_found}

      %Board{active: false} ->
        {:error, :deactivated}

      other ->
        Logger.error("Board #{code} is not available: #{inspect(other)}")
        {:error, :not_available}
    end
  end

  @doc """
  Runs `fun` on the board `code` and returns its result, or `{:error, reason}` if the
  board cannot be entered. The calling process works on its own board again afterwards.
  """
  def run(code, fun) when is_function(fun, 0) do
    before = current()

    case enter(code) do
      :ok ->
        try do
          fun.()
        after
          enter!(before)
        end

      error ->
        enter!(before)
        error
    end
  end

  @doc false
  def enter_from_supervisor(code), do: put_current(code, running_repo(code))

  defp put_current(code, repo) do
    Repo.put_dynamic_repo(repo)
    Process.put(__MODULE__, code)
    :ok
  end

  @doc """
  Forgets the board. A connection's process answers the requests of several visitors
  one after the other, so this has to happen before each of them.
  """
  def leave do
    Process.delete(__MODULE__)
    Repo.put_dynamic_repo(Repo)
    :ok
  end

  @doc "Code of the board this process works on; nil if there is only one board."
  def current, do: Process.get(__MODULE__)

  @doc "Name of the current board, nil if there is only one board."
  def current_name do
    case get(current()) do
      %Board{name: name} -> name
      nil -> nil
    end
  end

  ## Work in other processes

  # A new process does not inherit the board: `current/0` is nil there, and `Repo` uses
  # the default database, which is not running when there are several boards. With a
  # single board it is, so a plain `Task` works on a laptop and only fails on the server.

  @doc "Like `Task.async/1`, on the board of the calling process."
  def async(fun) when is_function(fun, 0), do: fun |> bind() |> Task.async()

  @doc "Like `Task.start/1`, on the board of the calling process."
  def start_task(fun) when is_function(fun, 0), do: fun |> bind() |> Task.start()

  @doc """
  Returns a function that runs `fun` on the board of the calling process, whichever
  process calls it. The board is taken when `bind/1` is called. For other functions
  that run code elsewhere, such as `Task.async_stream/3`:

      Task.async_stream(items, Boards.bind(&work/1))
  """
  def bind(fun) when is_function(fun, 0) do
    code = current()

    fn ->
      enter!(code)
      fun.()
    end
  end

  def bind(fun) when is_function(fun, 1) do
    code = current()

    fn arg ->
      enter!(code)
      fun.(arg)
    end
  end

  # With a single board there is none to enter: the default database is the right one.
  defp enter!(nil), do: leave()

  defp enter!(code) do
    with {:error, reason} <- enter(code) do
      raise "Board #{code} could not be entered: #{reason}"
    end
  end

  ## Opening and access

  @doc "Whether this installation has several boards."
  def enabled?, do: dir() != nil

  defp dir, do: Application.get_env(:emergency_response, :boards_dir)

  @doc "Folder of a board."
  def path(code), do: Path.join(dir(), code)

  def list do
    for path <- dir() |> Path.join("*/board.json") |> Path.wildcard(),
        %Board{} = board <- [path |> Path.dirname() |> Path.basename() |> get()],
        do: board
  end

  # sobelow_skip ["Traversal.FileModule"]
  def get(code) when is_binary(code) do
    with true <- code =~ ~r/\A\d{6}\z/,
         {:ok, json} <- code |> path() |> Path.join("board.json") |> File.read(),
         {:ok, %{"name" => name, "password" => encrypted} = data} <- Jason.decode(json),
         {:ok, password} <- decrypt(encrypted) do
      %Board{code: code, name: name, password: password, active: data["active"] != false}
    else
      _ -> nil
    end
  end

  def get(_), do: nil

  @doc """
  Boards changed in the last `hours`, newest first, as `{board, last change}`: the ones
  an update would interrupt.
  """
  def recent(hours \\ 24) do
    since = System.os_time(:second) - hours * 3600

    for board <- list(),
        changed = last_change(board.code),
        changed >= since do
      {board, DateTime.from_unix!(changed)}
    end
    |> Enum.sort_by(fn {_, at} -> at end, {:desc, DateTime})
  end

  @doc "When the board's data last changed, as Unix time; nil for a new board."
  def last_change(code) do
    for file <- ["board.db", "board.db-wal"],
        {:ok, %{mtime: mtime}} <- [File.stat(Path.join(path(code), file), time: :posix)],
        reduce: nil do
      newest -> max(newest || mtime, mtime)
    end
  end

  @doc """
  For the operator before an update (`bin/emergency_response eval`): prints the boards
  changed in the last `hours`, in the server's time zone.
  """
  def print_recent(hours \\ 24) do
    case recent(hours) do
      [] ->
        IO.puts("No board changed in the last #{hours} hours.")

      boards ->
        for {board, at} <- boards do
          local = at |> DateTime.to_naive() |> NaiveDateTime.add(utc_offset(), :second)
          IO.puts("#{board.code}  #{Calendar.strftime(local, "%Y-%m-%d %H:%M")}  #{board.name}")
        end
    end

    :ok
  end

  defp utc_offset do
    NaiveDateTime.diff(NaiveDateTime.local_now(), NaiveDateTime.utc_now(), :second)
    |> Kernel./(60)
    |> round()
    |> Kernel.*(60)
  end

  @doc "Creates an empty board with a new code and password."
  # sobelow_skip ["Traversal.FileModule"]
  def open(name) do
    name = name |> to_string() |> String.trim()

    if name == "" or String.length(name) > @max_name do
      {:error, :invalid_name}
    else
      code = reserve_code()

      case ensure_running(code) do
        {:ok, _repo} ->
          board = %Board{code: code, name: name, password: generate_password()}
          # Written last: without this file the board does not exist.
          write!(board)
          {:ok, board}

        {:error, reason} ->
          Logger.error("Could not create a board: #{inspect(reason)}")
          File.rm_rf(path(code))
          {:error, :not_available}
      end
    end
  end

  @doc "The board if code and password match. Spaces, hyphens and upper case do not matter."
  def authenticate(code, password) when is_binary(code) and is_binary(password) do
    board = code |> String.replace(~r/\D/, "") |> get()

    if board && Plug.Crypto.secure_compare(normalize(password), normalize(board.password)),
      do: {:ok, board},
      else: :error
  end

  def authenticate(_, _), do: :error

  @doc "Replaces the password, which logs all devices out."
  def renew_password(code) do
    case get(code) do
      nil ->
        {:error, :not_found}

      board ->
        board = %{board | password: generate_password()}
        write!(board)
        {:ok, board}
    end
  end

  @doc "Disk space of the board's database, in bytes (without its backups)."
  def size(code) do
    for file <- ["board.db", "board.db-wal"],
        {:ok, %{size: size}} <- [File.stat(Path.join(path(code), file))],
        reduce: 0,
        do: (total -> total + size)
  end

  @doc """
  Closes the board for everybody: its pages stop working and nobody can log in or
  check in, until `activate/1`. Its data and backups stay.
  """
  def deactivate(code) do
    with %Board{} = board <- get(code) || {:error, :not_found} do
      # Its last state, kept for good (and away from the server, if set up).
      if board.active, do: run(code, &Backup.archive/0)
      write!(%{board | active: false})
      stop(code)
      {:ok, %{board | active: false}}
    end
  end

  @doc "Opens a deactivated board again."
  def activate(code) do
    with %Board{} = board <- get(code) || {:error, :not_found} do
      board = %{board | active: true}
      write!(board)

      case ensure_running(code) do
        {:ok, _} -> {:ok, board}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc """
  Deletes a deactivated board for good: first its copies away from the server, then its
  folder with the database and all backups. If the copies cannot be deleted, nothing is.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def delete(code) do
    case get(code) do
      nil ->
        {:error, :not_found}

      %Board{active: true} ->
        {:error, :active}

      board ->
        with :ok <- Offsite.delete_board(code) do
          stop(code)
          File.rm_rf!(path(code))
          Cache.delete({Backup, code})
          Alerts.resolved({:backup, code})
          Alerts.resolved({:offsite, code})
          Logger.info("Board #{code} (#{board.name}) deleted")
          {:ok, board}
        end
    end
  end

  # Stops the board's database and backups.
  defp stop(code) do
    with [{pid, _}] <- Registry.lookup(__MODULE__.Registry, code) do
      _ = DynamicSupervisor.terminate_child(__MODULE__.Running, pid)
    end

    Cache.delete({__MODULE__, code})
    :ok
  end

  ## Commands for the operator of the server, see README.md

  # These run beside the board's own process, where nothing has been started.
  def print_list do
    {:ok, _} = Application.ensure_all_started(:plug_crypto)
    Enum.each(list(), &IO.puts("#{&1.code}  #{&1.name}"))
  end

  def print_new_password(code) do
    {:ok, _} = Application.ensure_all_started(:plug_crypto)

    case renew_password(code) do
      {:ok, board} -> IO.puts("#{board.name}: code #{board.code}, password #{board.password}")
      {:error, :not_found} -> IO.puts("There is no board #{code}.")
    end
  end

  @doc """
  Gives a board's login `username` a new password and makes it an active admin, or
  creates it. Run in the server with `rpc`, see README.md.
  """
  def print_admin_password(code, username) do
    with %Board{} = board <- get(code),
         :ok <- enter(board.code),
         {:ok, account, password} <-
           EmergencyResponse.Accounts.recover_admin(username, "Server operator") do
      IO.puts(
        "#{board.name}: code #{board.code}, username #{account.username}, password #{password}"
      )
    else
      nil -> IO.puts("There is no board #{code}.")
      {:error, %Ecto.Changeset{}} -> IO.puts("Not a valid username: #{username}")
      error -> IO.puts("Failed: #{inspect(error)}")
    end
  after
    leave()
  end

  ## Helpers

  # sobelow_skip ["Traversal.FileModule"]
  defp reserve_code do
    code = (:rand.uniform(900_000) + 99_999) |> to_string()

    case File.mkdir(path(code)) do
      :ok -> code
      {:error, :eexist} -> reserve_code()
      {:error, reason} -> raise File.Error, reason: reason, action: "create", path: path(code)
    end
  end

  # About 59 bits, in groups that can be read out on the phone.
  defp generate_password do
    Enum.map_join(1..3, "-", fn _ -> for _ <- 1..4, into: "", do: <<random_character()>> end)
  end

  # From the operating system's generator. Values beyond a multiple of the alphabet's
  # size are dropped, so every character is equally likely.
  defp random_character do
    case :crypto.strong_rand_bytes(1) do
      <<n>> when n < 248 -> Enum.at(@alphabet, rem(n, 31))
      _ -> random_character()
    end
  end

  defp normalize(password), do: password |> String.downcase() |> String.replace(~r/[\s-]/, "")

  # sobelow_skip ["Traversal.FileModule"]
  defp write!(board) do
    file = board.code |> path() |> Path.join("board.json")

    json =
      Jason.encode!(%{
        name: board.name,
        password: encrypt(board.password),
        active: board.active
      })

    File.write!(file <> ".new", json)
    File.rename!(file <> ".new", file)
  end

  # Encrypted rather than hashed: whoever is logged in can look the password up, to
  # let another command post in during an event.
  defp encrypt(password), do: Plug.Crypto.encrypt(secret(), "board password", password)

  defp decrypt(encrypted),
    do: Plug.Crypto.decrypt(secret(), "board password", encrypted, max_age: :infinity)

  defp secret do
    :emergency_response
    |> Application.fetch_env!(EmergencyResponseWeb.Endpoint)
    |> Keyword.fetch!(:secret_key_base)
  end
end
