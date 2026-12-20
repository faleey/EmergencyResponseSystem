defmodule EmergencyResponseWeb.Router do
  use EmergencyResponseWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {EmergencyResponseWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug EmergencyResponseWeb.Plugs.ContentSecurityPolicy
    plug EmergencyResponseWeb.Plugs.Locale
  end

  # Who may open what, see RequirePin: a person's login or the laptop's PIN ...
  pipeline :protected do
    plug EmergencyResponseWeb.Plugs.RequirePin
  end

  # ... also a big screen's device link ...
  pipeline :display do
    plug EmergencyResponseWeb.Plugs.RequirePin, allow: [:account, :pin, :device]
  end

  # ... only a person's login ...
  pipeline :account do
    plug EmergencyResponseWeb.Plugs.RequirePin, allow: [:account]
  end

  # ... or the board password of a board without logins, to create its first admin.
  pipeline :setup do
    plug EmergencyResponseWeb.Plugs.RequirePin, allow: [:setup]
  end

  # ... and the server's operator, see EmergencyResponseWeb.Operator.
  pipeline :operator do
    plug EmergencyResponseWeb.Plugs.RequireOperator
  end

  # Docker's health check, see HealthController.
  scope "/", EmergencyResponseWeb do
    get "/health", HealthController, :show, log: false
    # The standby laptop's copy, with a standby key in the header, see SyncController.
    get "/sync/latest.db", SyncController, :latest
    # Map tiles the laptop keeps for the time without internet, see TileController.
    get "/tiles/:key/:z/:x/:y", TileController, :show, log: false
  end

  scope "/", EmergencyResponseWeb do
    pipe_through :browser

    get "/login", PinController, :new
    post "/login", PinController, :create
    delete "/logout", PinController, :delete
    get "/open", OpenController, :new
    post "/open", OpenController, :create
    get "/device/:token", DeviceController, :show

    # Opened by scanning a firehouse's QR code; deliberately without PIN.
    live_session :join, on_mount: {EmergencyResponseWeb.LiveHooks, :public} do
      live "/join/:token", JoinLive, :show
    end
  end

  scope "/operator", EmergencyResponseWeb do
    pipe_through :browser

    get "/login", OperatorController, :new
    post "/login", OperatorController, :create
    delete "/logout", OperatorController, :delete
  end

  scope "/operator", EmergencyResponseWeb do
    pipe_through [:browser, :operator]

    live_session :operator, on_mount: {EmergencyResponseWeb.LiveHooks, :operator} do
      live "/", OperatorLive, :index
    end
  end

  scope "/", EmergencyResponseWeb do
    pipe_through [:browser, :setup]

    get "/setup", AccountController, :setup
    post "/setup", AccountController, :create_admin
  end

  scope "/", EmergencyResponseWeb do
    pipe_through [:browser, :account]

    get "/access", OpenController, :show
    get "/account", AccountController, :show
    post "/account/password", AccountController, :change_password

    live_session :admin, on_mount: {EmergencyResponseWeb.LiveHooks, :admin} do
      live "/accounts", AccountsLive, :index
    end
  end

  scope "/", EmergencyResponseWeb do
    pipe_through [:browser, :display]

    live_session :display, on_mount: {EmergencyResponseWeb.LiveHooks, :display} do
      live "/screen", ScreenLive, :show
      live "/print", PrintLive, :show
    end
  end

  scope "/", EmergencyResponseWeb do
    pipe_through [:browser, :protected]
    get "/export/journal.csv", ExportController, :journal
    get "/export/incidents.csv", ExportController, :incidents
    get "/export/backup.db", ExportController, :backup
    get "/export/report", ReportController, :show

    live_session :board, on_mount: EmergencyResponseWeb.LiveHooks do
      live "/", BoardLive, :index
      live "/incidents/new", BoardLive, :new_incident
      live "/incidents/:id", BoardLive, :edit_incident
      live "/teams/new", BoardLive, :new_team
      live "/teams/:id", BoardLive, :edit_team
      live "/teams/:id/crew", BoardLive, :crew
      live "/teams/:id/messages", BoardLive, :messages
      live "/members/:id/messages", BoardLive, :member_messages
      live "/announcements", BoardLive, :announcements
      live "/stations/new", BoardLive, :new_station
      live "/stations/:id", BoardLive, :edit_station
      live "/presence", PresenceLive, :index
      live "/presence/:station_id", PresenceLive, :station
      live "/presence/:station_id/qr", PresenceLive, :qr
      live "/people", PresenceLive, :people
      live "/types/new", BoardLive, :new_type
      live "/types/:id", BoardLive, :edit_type
      live "/settings", BoardLive, :settings
    end
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:emergency_response, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: EmergencyResponseWeb.Telemetry
    end
  end
end
