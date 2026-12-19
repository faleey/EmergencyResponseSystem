defmodule EmergencyResponse.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        EmergencyResponseWeb.Telemetry,
        {Phoenix.PubSub, name: EmergencyResponse.PubSub},
        EmergencyResponse.Cache,
        EmergencyResponse.Operations.Snapshot,
        EmergencyResponse.Alerts
      ] ++
        data() ++
        [
          EmergencyResponseWeb.LoginLimiter,
          # Start to serve requests, typically the last entry
          EmergencyResponseWeb.Endpoint
        ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: EmergencyResponse.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    EmergencyResponseWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp data do
    if EmergencyResponse.Boards.enabled?() do
      [EmergencyResponse.Boards]
    else
      [EmergencyResponse.Repo] ++
        before_update() ++
        [
          {Ecto.Migrator,
           repos: Application.fetch_env!(:emergency_response, :ecto_repos),
           skip: skip_migrations?()},
          EmergencyResponse.Backup
        ] ++ EmergencyResponse.Standby.children() ++ EmergencyResponse.OfflineMap.children()
    end
  end

  # Keeps the state before the migrations of a new version run.
  defp before_update do
    if skip_migrations?(),
      do: [],
      else: [%{id: :before_update, start: {EmergencyResponse.Backup, :start_before_update, []}}]
  end

  defp skip_migrations?() do
    # By default, sqlite migrations are run when using a release
    System.get_env("RELEASE_NAME") == nil
  end
end
