defmodule ForkaWeb.PlayerAuth do
  @moduledoc "Handles player sessions and authentication for web requests and LiveViews."

  use ForkaWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias Forka.Players

  # Make the remember me cookie valid for 60 days.
  # If you want bump or reduce this value, also change
  # the token expiry itself in PlayerToken.
  @max_age 60 * 60 * 24 * 60
  @remember_me_cookie "_forka_web_player_remember_me"
  @remember_me_options [sign: true, max_age: @max_age, same_site: "Lax"]

  @doc """
  Logs the player in.

  It renews the session ID and clears the whole session
  to avoid fixation attacks. See the renew_session
  function to customize this behaviour.

  It also sets a `:live_socket_id` key in the session,
  so LiveView sessions are identified and automatically
  disconnected on log out. The line can be safely removed
  if you are not using LiveView.
  """
  def log_in_player(conn, player, params \\ %{}) do
    token = Players.generate_player_session_token(player)

    player_return_to =
      safe_session_return_to(get_session(conn, :player_return_to)) ||
        safe_return_to(params["return_to"])

    conn
    |> renew_session()
    |> put_token_in_session(player, token)
    |> maybe_write_remember_me_cookie(token, params)
    |> redirect(to: player_return_to || signed_in_path(conn))
  end

  @doc """
  Validates that a client-supplied return destination matches an allowlisted
  canonical room invitation path (`/rooms/<uuid>/join`).
  Returns `nil` for anything else (external URLs, backslashes, control chars, or non-allowlisted paths).
  """
  def safe_return_to(path) when is_binary(path) do
    trimmed = String.trim(path)

    with false <- String.contains?(trimmed, "\\"),
         false <- String.match?(trimmed, ~r/[\x00-\x1f\x7f]/u),
         %URI{scheme: nil, host: nil, query: nil, fragment: nil, path: uri_path}
         when is_binary(uri_path) <- URI.parse(trimmed),
         ["", "rooms", room_id, "join"] <- String.split(uri_path, "/"),
         {:ok, valid_id} <- Ecto.UUID.cast(room_id) do
      ~p"/rooms/#{valid_id}/join"
    else
      _ -> nil
    end
  end

  def safe_return_to(_other), do: nil

  defp safe_session_return_to(path) when is_binary(path) do
    trimmed = String.trim(path)

    with false <- String.contains?(trimmed, "\\"),
         false <- String.match?(trimmed, ~r/[\x00-\x1f\x7f]/u),
         true <- String.starts_with?(trimmed, "/") and not String.starts_with?(trimmed, "//"),
         %URI{scheme: nil, host: nil} <- URI.parse(trimmed) do
      trimmed
    else
      _ -> nil
    end
  end

  defp safe_session_return_to(_other), do: nil

  @doc "Returns a keyword query list for `~p` verified routes when `return_to` is safe."
  def return_to_query(return_to) do
    case safe_return_to(return_to) do
      nil -> []
      path -> [return_to: path]
    end
  end

  defp maybe_write_remember_me_cookie(conn, token, %{"remember_me" => "true"}) do
    put_resp_cookie(conn, @remember_me_cookie, token, @remember_me_options)
  end

  defp maybe_write_remember_me_cookie(conn, _token, _params) do
    conn
  end

  # This function renews the session ID and erases the whole
  # session to avoid fixation attacks. If there is any data
  # in the session you may want to preserve after log in/log out,
  # you must explicitly fetch the session data before clearing
  # and then immediately set it after clearing, for example:
  #
  #     defp renew_session(conn) do
  #       preferred_locale = get_session(conn, :preferred_locale)
  #
  #       conn
  #       |> configure_session(renew: true)
  #       |> clear_session()
  #       |> put_session(:preferred_locale, preferred_locale)
  #     end
  #
  defp renew_session(conn) do
    delete_csrf_token()

    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  @doc """
  Logs the player out.

  It clears all session data for safety. See renew_session.
  """
  def log_out_player(conn) do
    player_token = get_session(conn, :player_token)
    player_token && Players.delete_player_session_token(player_token)

    if live_socket_id = get_session(conn, :live_socket_id) do
      ForkaWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> renew_session()
    |> delete_resp_cookie(@remember_me_cookie)
    |> redirect(to: ~p"/")
  end

  @doc "Returns the LiveSocket disconnect topic shared by all open pages of `player`."
  def player_socket_id(%Forka.Players.Player{id: player_id}), do: player_socket_id(player_id)
  def player_socket_id(player_id) when is_binary(player_id), do: "players_sessions:#{player_id}"

  @doc """
  Disconnects every open live socket for `player`.

  Pass `except: pid` to skip the calling transport pid so the submitting tab
  can finish its follow-up request before navigating away.
  """
  def disconnect_player(player, opts \\ []) do
    topic = player_socket_id(player)

    case Keyword.get(opts, :except) do
      pid when is_pid(pid) -> ForkaWeb.Endpoint.broadcast_from(pid, topic, "disconnect", %{})
      _ -> ForkaWeb.Endpoint.broadcast(topic, "disconnect", %{})
    end

    :ok
  end

  @doc """
  Authenticates the player by looking into the session
  and remember me token.
  """
  def fetch_current_player(conn, _opts) do
    {player, conn} = fetch_player_from_session_or_cookie(conn)

    conn
    |> assign(:current_player, player)
    |> assign(:current_scope, Forka.Scope.for_player(player))
  end

  defp fetch_player_from_session_or_cookie(conn) do
    if token = get_session(conn, :player_token) do
      case Players.get_player_by_session_token(token) do
        %Forka.Players.Player{} = player -> {player, ensure_player_socket_id(conn, player)}
        nil -> {nil, conn}
      end
    else
      conn = fetch_cookies(conn, signed: [@remember_me_cookie])

      with token when is_binary(token) <- conn.cookies[@remember_me_cookie],
           %Forka.Players.Player{} = player <- Players.get_player_by_session_token(token) do
        {player, put_token_in_session(conn, player, token)}
      else
        _ -> {nil, conn}
      end
    end
  end

  defp ensure_player_socket_id(conn, player) do
    expected = player_socket_id(player)

    if get_session(conn, :live_socket_id) == expected do
      conn
    else
      put_session(conn, :live_socket_id, expected)
    end
  end

  @doc """
  Handles mounting and authenticating the current_player in LiveViews.

  ## `on_mount` arguments

    * `:mount_current_player` - Assigns current_player
      to socket assigns based on player_token, or nil if
      there's no player_token or no matching player.

    * `:ensure_authenticated` - Authenticates the player from the session,
      and assigns the current_player to socket assigns based
      on player_token.
      Redirects to login page if there's no logged player.

    * `:redirect_if_player_is_authenticated` - Authenticates the player from the session.
      Redirects to signed_in_path if there's a logged player.

  ## Examples

  Use the `on_mount` lifecycle macro in LiveViews to mount or authenticate
  the current_player:

      defmodule ForkaWeb.PageLive do
        use ForkaWeb, :live_view

        on_mount {ForkaWeb.PlayerAuth, :mount_current_player}
        ...
      end

  Or use the `live_session` of your router to invoke the on_mount callback:

      live_session :authenticated, on_mount: [{ForkaWeb.PlayerAuth, :ensure_authenticated}] do
        live "/profile", ProfileLive, :index
      end
  """
  def on_mount(:mount_current_player, _params, session, socket) do
    {:cont, mount_current_player(socket, session)}
  end

  def on_mount(:ensure_authenticated, _params, session, socket) do
    socket = mount_current_player(socket, session)

    if socket.assigns.current_player do
      {:cont, socket}
    else
      socket =
        socket
        |> Phoenix.LiveView.put_flash(:error, "Você precisa entrar para acessar esta página.")
        |> Phoenix.LiveView.redirect(to: ~p"/players/log_in")

      {:halt, socket}
    end
  end

  def on_mount(:redirect_if_player_is_authenticated, _params, session, socket) do
    socket = mount_current_player(socket, session)

    if socket.assigns.current_player do
      {:halt, Phoenix.LiveView.redirect(socket, to: signed_in_path(socket))}
    else
      {:cont, socket}
    end
  end

  defp mount_current_player(socket, session) do
    Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")

    socket =
      Phoenix.Component.assign_new(socket, :current_player, fn ->
        if player_token = session["player_token"] do
          Players.get_player_by_session_token(player_token)
        end
      end)

    Phoenix.Component.assign_new(socket, :current_scope, fn ->
      Forka.Scope.for_player(socket.assigns.current_player)
    end)
  end

  @doc """
  Used for routes that require the player to not be authenticated.
  """
  def redirect_if_player_is_authenticated(conn, _opts) do
    if conn.assigns[:current_player] do
      conn
      |> redirect(to: signed_in_path(conn))
      |> halt()
    else
      conn
    end
  end

  @doc """
  Used for routes that require the player to be authenticated.

  If you want to enforce the player email is confirmed before
  they use the application at all, here would be a good place.
  """
  def require_authenticated_player(conn, _opts) do
    if conn.assigns[:current_player] do
      conn
    else
      conn
      |> put_flash(:error, "Você precisa entrar para acessar esta página.")
      |> maybe_store_return_to()
      |> redirect(to: ~p"/players/log_in")
      |> halt()
    end
  end

  defp put_token_in_session(conn, player, token) do
    conn
    |> put_session(:player_token, token)
    |> put_session(:live_socket_id, player_socket_id(player))
  end

  defp maybe_store_return_to(%{method: "GET"} = conn) do
    put_session(conn, :player_return_to, current_path(conn))
  end

  defp maybe_store_return_to(conn), do: conn

  defp signed_in_path(_conn), do: ~p"/"
end
