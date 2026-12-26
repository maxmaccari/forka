defmodule ForkaWeb.Router do
  use ForkaWeb, :router

  import ForkaWeb.PlayerAuth

  import ForkaWeb.GuestRoomAccess, only: [fetch_optional_guest: 2, require_participant: 2]

  import ForkaWeb.AdminAuth

  import Backpex.Router

  # The per-request CSP header is set by the ContentSecurityPolicy plug.
  # sobelow_skip ["Config.CSP"]
  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ForkaWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_player
    plug :put_player_locale
    plug :put_current_path
    plug ForkaWeb.Plugs.ContentSecurityPolicy
  end

  pipeline :room_participant do
    plug :require_participant
  end

  pipeline :room_invite do
    plug :fetch_optional_guest
  end

  pipeline :admin do
    plug :fetch_current_admin
  end

  pipeline :admin_layout do
    plug :put_root_layout, html: {ForkaWeb.Layouts, :admin_root}
    plug :put_admin_locale
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # Render's health check. No session or CSRF; config/prod.exs keeps it out
  # of the HTTPS redirect so the probe reaches the database check.
  scope "/", ForkaWeb do
    get "/health", HealthController, :show
  end

  # Other scopes may use custom stacks.
  # scope "/api", ForkaWeb do
  #   pipe_through :api
  # end

  ## Player authentication routes

  scope "/", ForkaWeb do
    pipe_through [:browser, :redirect_if_player_is_authenticated]

    live_session :redirect_if_player_is_authenticated,
      on_mount: [
        ForkaWeb.LiveAcceptance,
        {ForkaWeb.PlayerAuth, :redirect_if_player_is_authenticated}
      ] do
      live "/players/register", PlayerRegistrationLive, :new
      live "/players/log_in", PlayerLoginLive, :new
      live "/players/reset_password", PlayerForgotPasswordLive, :new
      live "/players/reset_password/:token", PlayerResetPasswordLive, :edit
    end

    post "/players/log_in", PlayerSessionController, :create
    post "/players/reset_password", LiveFormFallbackController, :player_forgot_password
  end

  scope "/", ForkaWeb do
    pipe_through [:browser, :require_authenticated_player]

    live_session :require_authenticated_player,
      on_mount: [ForkaWeb.LiveAcceptance, {ForkaWeb.PlayerAuth, :ensure_authenticated}] do
      live "/rooms/new", RoomFormLive, :new
      live "/players/settings", PlayerSettingsLive, :edit
      live "/players/settings/confirm_email/:token", PlayerSettingsLive, :confirm_email
    end

    post "/players/settings", LiveFormFallbackController, :player_settings
  end

  scope "/", ForkaWeb do
    pipe_through [:browser, :room_participant]

    live_session :room_participant,
      session: {ForkaWeb.GuestRoomAccess, :mount_session, []},
      on_mount: [
        ForkaWeb.LiveAcceptance,
        {ForkaWeb.PlayerAuth, :mount_current_player},
        {ForkaWeb.GuestRoomAccess, :required}
      ] do
      live "/rooms/:id", RoomLive, :show
      live "/rooms/:id/settings", RoomFormLive, :edit
    end
  end

  scope "/", ForkaWeb do
    pipe_through [:browser, :room_participant, :hide_player_header]

    live_session :room_participant_match,
      layout: {ForkaWeb.Layouts, :match},
      session: {ForkaWeb.GuestRoomAccess, :mount_session, []},
      on_mount: [
        ForkaWeb.LiveAcceptance,
        {ForkaWeb.PlayerAuth, :mount_current_player},
        {ForkaWeb.GuestRoomAccess, :required}
      ] do
      live "/rooms/:id/match", MatchLive, :show
    end
  end

  scope "/", ForkaWeb do
    pipe_through [:browser, :room_invite]

    get "/rooms/:id/join/guest", RoomGuestController, :prepare
    post "/rooms/:id/join/guest", RoomGuestController, :create

    live_session :room_invite,
      session: {ForkaWeb.GuestRoomAccess, :mount_session, []},
      on_mount: [
        ForkaWeb.LiveAcceptance,
        {ForkaWeb.PlayerAuth, :mount_current_player},
        {ForkaWeb.GuestRoomAccess, :optional}
      ] do
      live "/rooms/:id/join", RoomInviteLive, :show
    end
  end

  scope "/", ForkaWeb do
    pipe_through [:browser]

    delete "/players/log_out", PlayerSessionController, :delete

    live_session :current_player,
      on_mount: [ForkaWeb.LiveAcceptance, {ForkaWeb.PlayerAuth, :mount_current_player}] do
      live "/", RoomDirectoryLive, :index
    end
  end

  ## Admin routes

  scope "/", ForkaWeb do
    pipe_through [:browser, :admin_layout, :redirect_if_admin_is_authenticated]

    live_session :redirect_if_admin_is_authenticated,
      on_mount: [
        ForkaWeb.LiveAcceptance,
        {ForkaWeb.AdminAuth, :redirect_if_admin_is_authenticated}
      ] do
      live "/admin/log_in", AdminLoginLive, :new
      live "/admin/reset_password", AdminForgotPasswordLive, :new
      live "/admin/reset_password/:token", AdminResetPasswordLive, :edit
    end

    post "/admin/log_in", AdminSessionController, :create
    post "/admin/reset_password", LiveFormFallbackController, :admin_forgot_password
  end

  scope "/", ForkaWeb do
    pipe_through [:browser, :admin_layout]

    delete "/admin/log_out", AdminSessionController, :delete
  end

  scope "/admin", ForkaWeb.Admin do
    pipe_through [:browser, :admin_layout, :admin, :require_authenticated_admin]

    get "/", RedirectController, :redirect_to_categories
    post "/settings", ForkaWeb.LiveFormFallbackController, :admin_settings, alias: false

    backpex_routes()

    live_session :default,
      on_mount: [
        ForkaWeb.LiveAcceptance,
        {ForkaWeb.AdminAuth, :ensure_authenticated},
        Backpex.InitAssigns
      ] do
      live_resources "/categories", CategoryLive
      live_resources "/words", WordLive
      live_resources "/players", PlayerLive
      live_resources "/admins", AdminLive
      live_resources "/games", GameLive

      live "/settings", AdminSettingsLive, :edit
      live "/settings/confirm_email/:token", AdminSettingsLive, :confirm_email
    end
  end

  # The word import follows the player design (MAX-24), so it uses the player root layout.
  scope "/admin", ForkaWeb.Admin do
    pipe_through [:browser, :hide_player_header, :admin, :require_authenticated_admin]

    live_session :admin_word_import,
      layout: {ForkaWeb.Layouts, :word_import},
      on_mount: [ForkaWeb.LiveAcceptance, {ForkaWeb.AdminAuth, :ensure_authenticated}] do
      live "/words/import", WordImportLive, :new
    end
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:forka, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard",
        metrics: ForkaWeb.Telemetry,
        csp_nonce_assign_key: :csp_nonce

      forward "/mailbox", Plug.Swoosh.MailboxPreview,
        csp_nonce_assign_key: %{script: :csp_nonce, style: :csp_nonce}
    end
  end

  defp put_player_locale(conn, _opts) do
    Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")
    conn
  end

  defp put_current_path(conn, _opts), do: assign(conn, :current_path, conn.request_path)

  defp hide_player_header(conn, _opts), do: assign(conn, :hide_player_header, true)

  defp put_admin_locale(conn, _opts) do
    Gettext.put_locale(ForkaWeb.Gettext, "en")
    conn
  end
end
