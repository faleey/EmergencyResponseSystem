import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/emergency_response start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :emergency_response, EmergencyResponseWeb.Endpoint, server: true
end

config :emergency_response, EmergencyResponseWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

# Optional shared access PIN. When set, every device must enter it once
# before it can see or change the board. Leave unset for open access
# (e.g. on an isolated command post network).
config :emergency_response, :access_pin, System.get_env("ACCESS_PIN", "")

# Where users find the source code (AGPL-3.0, section 13). Point it to your own
# repository if you run a changed version.
case System.get_env("SOURCE_URL", "") do
  "" -> :ok
  source_url -> config :emergency_response, :source_url, source_url
end

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :emergency_response, EmergencyResponseWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/emergency_response_web/router\.ex$"E,
        ~r"lib/emergency_response_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  scheme = System.get_env("PUBLIC_SCHEME", "https")

  # With HTTPS this is taken to be on the internet, with a separate board for every fire
  # brigade (see EmergencyResponse.Boards). In the command post's own network (http)
  # there is just one board.
  data_dir =
    if scheme == "https" do
      if System.get_env("PHX_HOST") in [nil, ""] do
        raise "environment variable PHX_HOST is missing, e.g. board.example.com"
      end

      # Who opens boards: the operator at /operator (OPERATOR_PASSWORD), and with an
      # OPENING_CODE also the fire brigades themselves at /open.
      opening_code = System.get_env("OPENING_CODE", "")
      operator_password = System.get_env("OPERATOR_PASSWORD", "")

      cond do
        opening_code == "" and operator_password == "" ->
          raise """
          With PUBLIC_SCHEME=https this is on the internet with a board for every fire
          brigade, and needs an OPERATOR_PASSWORD of at least 12 characters for the
          overview of all boards at /operator, where boards are opened. With an
          OPENING_CODE of at least 10 characters the fire brigades can also open boards
          themselves. For a command post network without HTTPS set PUBLIC_SCHEME=http.
          """

        opening_code != "" and String.length(opening_code) < 10 ->
          raise "OPENING_CODE needs at least 10 characters, or leave it empty."

        operator_password != "" and String.length(operator_password) < 12 ->
          raise "OPERATOR_PASSWORD needs at least 12 characters, or leave it empty."

        true ->
          :ok
      end

      dir =
        System.get_env("DATA_DIR") ||
          raise "environment variable DATA_DIR is missing, the folder for all boards, e.g. /data"

      config :emergency_response,
        opening_code: opening_code,
        operator_password: operator_password,
        boards_dir: Path.join(dir, "boards")

      dir
    else
      database_path =
        System.get_env("DATABASE_PATH") ||
          raise """
          environment variable DATABASE_PATH is missing.
          For example: /etc/emergency_response/emergency_response.db
          """

      config :emergency_response, EmergencyResponse.Repo,
        database: database_path,
        pool_size: String.to_integer(System.get_env("POOL_SIZE") || "5")

      Path.dirname(database_path)
    end

  # Signs the PIN sessions and the phones' check-in. It has to survive a restart,
  # otherwise every device is logged out in the middle of an event. It is therefore
  # generated once and kept with the data, unless it is set explicitly.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      (
        path = Path.join(data_dir, ".emergency_response_secret")

        case File.read(path) do
          {:ok, secret} ->
            String.trim(secret)

          {:error, :enoent} ->
            secret = 48 |> :crypto.strong_rand_bytes() |> Base.encode64()
            File.mkdir_p!(Path.dirname(path))
            # Renamed once complete, so a power cut cannot leave an empty key behind.
            File.touch!(path <> ".new")
            File.chmod!(path <> ".new", 0o600)
            File.write!(path <> ".new", secret)
            File.rename!(path <> ".new", path)
            secret
        end
      )

  host = System.get_env("PHX_HOST") || "example.com"

  # Over plain HTTP devices reach the board directly, under any of this computer's
  # names and addresses (localhost, changing IP): the page's address just has to be
  # the one it connects to. Behind an HTTPS proxy the address has to be PHX_HOST.
  check_origin =
    cond do
      System.get_env("CHECK_ORIGIN") == "false" -> false
      scheme == "http" -> :conn
      true -> true
    end

  config :emergency_response, EmergencyResponseWeb.Endpoint,
    # For an HTTP-only command post network set e.g.
    # PHX_HOST=192.168.1.10 PUBLIC_SCHEME=http PUBLIC_PORT=4000
    url: [
      host: host,
      port: String.to_integer(System.get_env("PUBLIC_PORT", "443")),
      scheme: scheme
    ],
    check_origin: check_origin,
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :emergency_response, EmergencyResponseWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
end

# Backups (see EmergencyResponse.Backup). The default folder is next to the database;
# BACKUP_DIR should point to another disk, e.g. a USB stick, and has to exist.
if config_env() != :test do
  # Several boards keep their backups in their own folders.
  several? = config_env() == :prod and System.get_env("PUBLIC_SCHEME", "https") == "https"

  backup_dir =
    case System.get_env("BACKUP_DIR") do
      _ when several? ->
        nil

      dir when dir in [nil, ""] ->
        database =
          if config_env() == :prod,
            do: System.fetch_env!("DATABASE_PATH"),
            else: Path.expand("../emergency_response_dev.db", __DIR__)

        dir = database |> Path.dirname() |> Path.join("backups")
        File.mkdir_p!(dir)
        dir

      dir ->
        dir
    end

  config :emergency_response, EmergencyResponse.Backup,
    dir: backup_dir,
    interval_minutes: String.to_integer(System.get_env("BACKUP_INTERVAL_MINUTES", "5")),
    # Empty: archives are kept for good.
    archive_keep_days:
      (case System.get_env("ARCHIVE_KEEP_DAYS", "") do
         "" -> nil
         days -> String.to_integer(days)
       end)
end

# A laptop in the command post that keeps the copy of a board on a server, to take
# over if the server cannot be reached (see EmergencyResponse.Standby). The key is
# created by the board's admin under "Logins and device links".
if config_env() != :test do
  config :emergency_response, EmergencyResponse.Standby,
    url: System.get_env("STANDBY_URL", ""),
    key: System.get_env("STANDBY_KEY", ""),
    interval_minutes: String.to_integer(System.get_env("STANDBY_INTERVAL_MINUTES", "5"))
end

# Alerts for the operator (EmergencyResponse.Alerts) and the free disk space /health
# asks for.
if config_env() != :test do
  config :emergency_response, EmergencyResponse.Alerts,
    webhook_url:
      (case System.get_env("ALERT_WEBHOOK_URL", "") do
         "" -> nil
         url -> url
       end)

  case System.get_env("MIN_FREE_DISK_MB", "") do
    "" -> :ok
    mb -> config :emergency_response, :min_free_disk_mb, String.to_integer(mb)
  end
end

# Copies of the backups in S3-compatible object storage, away from the server (see
# EmergencyResponse.Offsite). Off without OFFSITE_BUCKET.
if config_env() != :test do
  case System.get_env("OFFSITE_BUCKET", "") do
    "" ->
      :ok

    bucket ->
      required = fn name ->
        case System.get_env(name, "") do
          "" -> raise "environment variable #{name} is missing, needed with OFFSITE_BUCKET"
          value -> value
        end
      end

      # docker-compose.yml passes the settings left out in .env as empty.
      optional = fn name, default ->
        case System.get_env(name, "") do
          "" -> default
          value -> value
        end
      end

      passphrase = required.("OFFSITE_PASSPHRASE")

      if String.length(passphrase) < 20 do
        raise """
        OFFSITE_PASSPHRASE has to have at least 20 characters. The copies are encrypted
        with it, and cannot be restored without it: keep it apart from the server.
        """
      end

      config :emergency_response, EmergencyResponse.Offsite,
        endpoint: required.("OFFSITE_ENDPOINT"),
        bucket: bucket,
        prefix: optional.("OFFSITE_PREFIX", ""),
        region: optional.("OFFSITE_REGION", "us-east-1"),
        access_key_id: required.("OFFSITE_ACCESS_KEY_ID"),
        secret_access_key: required.("OFFSITE_SECRET_ACCESS_KEY"),
        passphrase: passphrase,
        keep_days: String.to_integer(optional.("OFFSITE_KEEP_DAYS", "30"))
  end
end
