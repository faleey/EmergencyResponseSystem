defmodule EmergencyResponseWeb.Router do
  use EmergencyResponseWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {EmergencyResponseWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug EmergencyResponseWeb.Plugs.Locale
  end

  pipeline :protected do
    plug EmergencyResponseWeb.Plugs.RequirePin
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", EmergencyResponseWeb do
    pipe_through :browser

    get "/login", PinController, :new
    post "/login", PinController, :create
    delete "/logout", PinController, :delete
    get "/open", OpenController, :new
    post "/open", OpenController, :create

    # Opened by scanning a firehouse's QR code; deliberately without PIN.
    live_session :join, on_mount: {EmergencyResponseWeb.LiveHooks, :public} do
      live "/join/:token", JoinLive, :show
    end
  end

  scope "/", EmergencyResponseWeb do
    pipe_through [:browser, :protected]

    get "/access", OpenController, :show
    post "/access/password", OpenController, :renew
    get "/export/journal.csv", ExportController, :journal
    get "/export/incidents.csv", ExportController, :incidents
    get "/export/backup.db", ExportController, :backup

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
      live "/report", ReportLive, :send
      live "/report/receive", ReportLive, :receive
      live "/types/new", BoardLive, :new_type
      live "/types/:id", BoardLive, :edit_type
      live "/settings", BoardLive, :settings
      live "/screen", ScreenLive, :show
      live "/print", PrintLive, :show
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", EmergencyResponseWeb do
  #   pipe_through :api
  # end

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
