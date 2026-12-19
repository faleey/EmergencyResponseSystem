defmodule EmergencyResponse.Offsite do
  @moduledoc """
  Copies of the backups in S3-compatible object storage, away from the server, and
  their restore onto a new one.

  After every scheduled backup, `EmergencyResponse.Backup` calls `upload_backup/1`.
  Under the configured bucket and prefix, every board (`local` with a single board)
  has:

      <board>/latest.db.enc            the newest backup, replaced every time
      <board>/daily/<date>.db.enc      the first backup of every day, for `:keep_days`
      <board>/archives/<file>.enc      every archive, kept (see `prune_archives/1`)
      <board>/board.json.enc           name and (encrypted) password of the board
      _server/secret_key.enc           the key the boards' passwords are encrypted with

  Everything is encrypted before it leaves the server (AES-256-GCM, with a key derived
  from `:passphrase`), so the storage provider cannot read it. Without the passphrase
  the copies cannot be restored: keep it apart from the server.

  Configured in `config/runtime.exs` from the `OFFSITE_*` environment variables;
  without `:bucket` there are no copies. The operator checks the settings with
  `check/0` and restores with `restore_all/0` or `restore/2` (see README.md).
  """
  alias EmergencyResponse.Boards

  @magic "ERSB"
  @format 1
  @aad "einsatzlage-offsite-v1"
  @iterations 100_000
  @single "local"
  @server "_server"

  ## Configuration

  @doc "Whether copies are configured."
  def enabled?, do: config()[:bucket] not in [nil, ""]

  defp config, do: Application.get_env(:emergency_response, __MODULE__, [])

  # Folder of the current board.
  defp board_prefix, do: board_prefix(Boards.current())
  defp board_prefix(nil), do: @single
  defp board_prefix(code), do: code

  ## Uploads, called by EmergencyResponse.Backup

  @doc """
  Uploads a scheduled backup as the board's newest copy and, with `daily: date`, also
  as the copy of that day, deletes the daily copies older than `:keep_days` and
  uploads the server's key again. Returns `:ok` or `{:error, text}`.
  """
  def upload_backup(path, opts \\ []) do
    with {:ok, data} <- read(path),
         blob = encrypt(data),
         :ok <- put(object(board_prefix(), "latest.db.enc"), blob),
         :ok <- put_daily(blob, opts[:daily]),
         :ok <- put_board_file(),
         :ok <- if(opts[:daily], do: put_secret_key(), else: :ok) do
      :ok
    end
  end

  @doc "Uploads an archive. Returns `:ok` or `{:error, text}`."
  def upload_archive(path) do
    with {:ok, data} <- read(path) do
      put(object(board_prefix(), "archives/#{Path.basename(path)}.enc"), encrypt(data))
    end
  end

  defp put_daily(_blob, nil), do: :ok

  defp put_daily(blob, %Date{} = date) do
    with :ok <- put(object(board_prefix(), "daily/#{date}.db.enc"), blob) do
      prune_daily(date)
    end
  end

  defp prune_daily(today) do
    oldest = Date.add(today, -keep_days())

    with {:ok, keys} <- list_keys(object(board_prefix(), "daily/")) do
      Enum.reduce_while(keys, :ok, fn key, :ok ->
        if daily_date(key) && Date.compare(daily_date(key), oldest) == :lt do
          case delete(key) do
            :ok -> {:cont, :ok}
            error -> {:halt, error}
          end
        else
          {:cont, :ok}
        end
      end)
    end
  end

  defp keep_days, do: config()[:keep_days] || 30

  @doc """
  Deletes the current board's archives written before the day `oldest`
  (see `EmergencyResponse.Backup`). Returns `:ok` or `{:error, text}`.
  """
  def prune_archives(%Date{} = oldest) do
    with {:ok, keys} <- list_keys(object(board_prefix(), "archives/")) do
      Enum.reduce_while(keys, :ok, fn key, :ok ->
        date = EmergencyResponse.Backup.file_date(key |> Path.basename() |> Path.rootname(".enc"))

        if date && Date.compare(date, oldest) == :lt do
          case delete(key) do
            :ok -> {:cont, :ok}
            error -> {:halt, error}
          end
        else
          {:cont, :ok}
        end
      end)
    end
  end

  @doc """
  Deletes all copies of the board `code` away from the server, for a board that is
  deleted. `:ok` without object storage; otherwise `:ok` or `{:error, text}`.
  """
  def delete_board(code) do
    if enabled?() do
      with {:ok, keys} <- list_keys(object(code, "")) do
        Enum.reduce_while(keys, :ok, fn key, :ok ->
          case delete(key) do
            :ok -> {:cont, :ok}
            error -> {:halt, error}
          end
        end)
      end
    else
      :ok
    end
  end

  defp daily_date(key) do
    with [_, date] <- Regex.run(~r|/daily/(\d{4}-\d{2}-\d{2})\.db\.enc$|, key),
         {:ok, date} <- Date.from_iso8601(date),
         do: date,
         else: (_ -> nil)
  end

  # Name and password of the board; without it, a restored database has no board.
  defp put_board_file do
    case Boards.current() do
      nil ->
        :ok

      code ->
        with {:ok, json} <- read(code |> Boards.path() |> Path.join("board.json")) do
          put(object(code, "board.json.enc"), encrypt(json))
        end
    end
  end

  # The key the passwords in board.json are encrypted with, and the sessions signed.
  # A new server needs the same one.
  defp put_secret_key do
    secret = EmergencyResponseWeb.Endpoint.config(:secret_key_base)
    put(object(@server, "secret_key.enc"), encrypt(secret))
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp read(path) do
    case File.read(path) do
      {:ok, data} -> {:ok, data}
      {:error, reason} -> {:error, "#{Path.basename(path)}: #{:file.format_error(reason)}"}
    end
  end

  ## For the operator

  @doc """
  Writes, reads and deletes a test object, and prints whether the settings work.
  Run it after setting up the `OFFSITE_*` variables.
  """
  def check do
    start()
    key = object(@server, "check-#{System.unique_integer([:positive])}")
    data = :crypto.strong_rand_bytes(32)

    result =
      with :ok <- require_enabled(),
           :ok <- put(key, encrypt(data)),
           {:ok, blob} <- get(key),
           {:ok, ^data} <- decrypt(blob),
           :ok <- delete(key) do
        :ok
      else
        {:ok, _other} -> {:error, "the object read back is not the one written"}
        error -> error
      end

    case result do
      :ok -> IO.puts("Copies in #{location()} work.")
      {:error, reason} -> IO.puts("Copies in #{location()} do not work: #{reason}")
    end

    result
  end

  @doc "Prints the boards that have copies, with the date of their newest one."
  def print_list do
    start()

    with :ok <- require_enabled(),
         {:ok, prefixes} <- list_prefixes(object_prefix()) do
      for prefix <- prefixes, (name = Path.basename(prefix)) != @server do
        days =
          case list_keys(object(name, "daily/")) do
            {:ok, keys} -> keys |> Enum.map(&daily_date/1) |> Enum.reject(&is_nil/1)
            {:error, _} -> []
          end

        newest = days |> Enum.max(Date, fn -> "–" end)
        IO.puts("#{name}  #{length(days)} daily copies, newest #{newest}")
      end

      :ok
    else
      {:error, reason} = error ->
        IO.puts("Could not list the copies: #{reason}")
        error
    end
  end

  @doc """
  Restores every board that has copies and does not exist on this server yet, from its
  newest copy, and the key of the old server if this one has no board yet. Run it with
  the board stopped, see README.md.
  """
  def restore_all do
    start()

    with :ok <- require_enabled(),
         {:ok, prefixes} <- list_prefixes(object_prefix()) do
      names = for p <- prefixes, (n = Path.basename(p)) != @server, do: n
      fresh? = Boards.enabled?() and Boards.list() == []

      with :ok <- if(fresh?, do: restore_secret_key(), else: :ok) do
        results =
          for name <- names do
            result = restore(name, "latest")
            IO.puts("#{name}: #{describe(result)}")
            result
          end

        if Enum.all?(results, &(&1 in [:ok, {:error, :exists}])),
          do: :ok,
          else: {:error, "not all boards were restored"}
      end
    else
      {:error, reason} = error ->
        IO.puts("Nothing restored: #{reason}")
        error
    end
  end

  defp describe(:ok), do: "restored"
  defp describe({:error, :exists}), do: "exists here already, left as it is"
  defp describe({:error, reason}), do: "not restored: #{reason}"

  @doc """
  Restores one board (its code, or `"local"` for the single board) from its newest
  copy (`"latest"`) or the copy of a day (`"2026-12-18"`). A board that exists here
  is not overwritten unless `overwrite: true` is given.
  """
  def restore(name, which \\ "latest", opts \\ []) do
    start()

    with :ok <- require_enabled(),
         {:ok, target} <- restore_target(name),
         :ok <- refuse_existing(target, opts[:overwrite]),
         {:ok, blob} <- get(object(name, copy_name(which))),
         {:ok, data} <- decrypt(blob),
         :ok <- restore_board_file(name, target) do
      write_database(target.database, data)
    end
  end

  defp copy_name("latest"), do: "latest.db.enc"
  defp copy_name(date), do: "daily/#{date}.db.enc"

  defp restore_target(@single) do
    case Application.get_env(:emergency_response, EmergencyResponse.Repo)[:database] do
      nil -> {:error, "DATABASE_PATH is not set"}
      database -> {:ok, %{database: database, board_file: nil}}
    end
  end

  defp restore_target(code) do
    if Boards.enabled?() and code =~ ~r/\A\d{6}\z/ do
      dir = Boards.path(code)
      {:ok, %{database: Path.join(dir, "board.db"), board_file: Path.join(dir, "board.json")}}
    else
      {:error, "#{code} is not a board of this server"}
    end
  end

  defp refuse_existing(_target, true), do: :ok

  defp refuse_existing(target, _) do
    if File.exists?(target.database), do: {:error, :exists}, else: :ok
  end

  defp restore_board_file(_name, %{board_file: nil}), do: :ok

  defp restore_board_file(name, %{board_file: file}) do
    with {:ok, blob} <- get(object(name, "board.json.enc")),
         {:ok, json} <- decrypt(blob) do
      write_file(file, json)
    end
  end

  defp restore_secret_key do
    with {:ok, blob} <- get(object(@server, "secret_key.enc")),
         {:ok, secret} <- decrypt(blob) do
      data_dir = :emergency_response |> Application.fetch_env!(:boards_dir) |> Path.dirname()
      write_file(Path.join(data_dir, ".emergency_response_secret"), secret)
    end
  end

  # The database files of the old state have to go, or SQLite would apply them.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_database(path, data) do
    Enum.each(["-wal", "-shm"], &File.rm(path <> &1))
    write_file(path, data)
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp write_file(path, data) do
    File.mkdir_p!(Path.dirname(path))

    with :ok <- File.write(path <> ".new", data),
         :ok <- File.rename(path <> ".new", path) do
      :ok
    else
      {:error, reason} -> {:error, "#{path}: #{:file.format_error(reason)}"}
    end
  end

  defp require_enabled do
    if enabled?(), do: :ok, else: {:error, "OFFSITE_BUCKET is not set"}
  end

  # Commands run with `bin/emergency_response eval`, where nothing is started.
  defp start do
    {:ok, _} = Application.ensure_all_started(:req)
    :ok
  end

  defp location, do: "#{config()[:endpoint]}/#{config()[:bucket]}/#{object_prefix()}"

  ## Encryption

  @doc false
  def encrypt(data) do
    salt = :crypto.strong_rand_bytes(16)
    iv = :crypto.strong_rand_bytes(12)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key(salt), iv, data, @aad, true)

    <<@magic::binary, @format, salt::binary, iv::binary, tag::binary, ciphertext::binary>>
  end

  @doc false
  def decrypt(
        <<@magic::binary, @format, salt::binary-16, iv::binary-12, tag::binary-16,
          ciphertext::binary>>
      ) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key(salt), iv, ciphertext, @aad, tag, false) do
      data when is_binary(data) -> {:ok, data}
      :error -> {:error, "cannot be decrypted, the passphrase is not the one it was written with"}
    end
  end

  def decrypt(_), do: {:error, "is not a copy written by this software"}

  defp key(salt) do
    passphrase = config()[:passphrase] || raise "OFFSITE_PASSPHRASE is not set"
    :crypto.pbkdf2_hmac(:sha256, passphrase, salt, @iterations, 32)
  end

  ## S3 requests

  defp object_prefix do
    case config()[:prefix] do
      prefix when prefix in [nil, ""] -> ""
      prefix -> String.trim(prefix, "/") <> "/"
    end
  end

  defp object(name, file), do: object_prefix() <> name <> "/" <> file

  defp put(key, body) do
    case request(method: :put, url: url(key), body: body) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      other -> failed("upload of #{key}", other)
    end
  end

  defp get(key) do
    case request(method: :get, url: url(key), decode_body: false) do
      {:ok, %{status: 200, body: body}} -> {:ok, body}
      {:ok, %{status: 404}} -> {:error, "#{key} does not exist"}
      other -> failed("download of #{key}", other)
    end
  end

  defp delete(key) do
    case request(method: :delete, url: url(key)) do
      {:ok, %{status: status}} when status in [200, 204, 404] -> :ok
      other -> failed("deletion of #{key}", other)
    end
  end

  # The folders directly below `prefix`.
  defp list_prefixes(prefix) do
    with {:ok, pages} <- list(prefix, delimiter: "/"),
         do: {:ok, pages |> Enum.flat_map(&tags(&1, "Prefix", within: "CommonPrefixes"))}
  end

  defp list_keys(prefix) do
    with {:ok, pages} <- list(prefix, []), do: {:ok, Enum.flat_map(pages, &tags(&1, "Key"))}
  end

  defp list(prefix, opts, token \\ nil, pages \\ []) do
    params =
      [{"list-type", "2"}, {"prefix", prefix}] ++
        Enum.map(opts, fn {k, v} -> {to_string(k), v} end) ++
        if(token, do: [{"continuation-token", token}], else: [])

    case request(method: :get, url: bucket_url(), params: params, decode_body: false) do
      {:ok, %{status: 200, body: xml}} ->
        case tags(xml, "NextContinuationToken") do
          [next] -> list(prefix, opts, next, [xml | pages])
          [] -> {:ok, Enum.reverse([xml | pages])}
        end

      other ->
        failed("listing of #{prefix}", other)
    end
  end

  # The listings are small and have a fixed form, so no XML parser is needed.
  defp tags(xml, name, opts \\ []) do
    xml =
      case opts[:within] do
        nil ->
          xml

        outer ->
          ~r|<#{outer}>(.*?)</#{outer}>|s |> Regex.scan(xml) |> Enum.map_join(&List.last/1)
      end

    ~r|<#{name}>(.*?)</#{name}>|s
    |> Regex.scan(xml)
    |> Enum.map(fn [_, value] -> unescape(value) end)
  end

  defp unescape(text) do
    text
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&apos;", "'")
    |> String.replace("&amp;", "&")
  end

  defp bucket_url do
    endpoint = config()[:endpoint] |> to_string() |> String.trim_trailing("/")
    "#{endpoint}/#{config()[:bucket]}"
  end

  defp url(key) do
    path =
      key
      |> String.split("/")
      |> Enum.map_join("/", fn part -> URI.encode(part, &URI.char_unreserved?/1) end)

    "#{bucket_url()}/#{path}"
  end

  defp request(opts) do
    config = config()

    [
      aws_sigv4: [
        access_key_id: config[:access_key_id],
        secret_access_key: config[:secret_access_key],
        region: config[:region] || "us-east-1",
        service: :s3
      ],
      retry: :transient,
      max_retries: 2,
      receive_timeout: 60_000
    ]
    |> Keyword.merge(config[:req_options] || [])
    |> Keyword.merge(opts)
    |> Req.request()
  end

  defp failed(what, {:ok, %{status: status, body: body}}) do
    detail = if is_binary(body), do: body |> tags("Code") |> List.first()
    {:error, "#{what} failed: HTTP #{status}#{if detail, do: " #{detail}"}"}
  end

  defp failed(what, {:error, exception}),
    do: {:error, "#{what} failed: #{Exception.message(exception)}"}
end
