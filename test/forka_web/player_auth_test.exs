defmodule ForkaWeb.PlayerAuthTest do
  use ForkaWeb.ConnCase, async: true

  alias Forka.Players
  alias ForkaWeb.PlayerAuth
  alias Phoenix.LiveView

  @remember_me_cookie "_forka_web_player_remember_me"

  setup %{conn: conn} do
    conn =
      conn
      |> Map.replace!(:secret_key_base, ForkaWeb.Endpoint.config(:secret_key_base))
      |> init_test_session(%{})

    %{player: insert(:player), conn: conn}
  end

  describe "log_in_player/3" do
    test "stores the player token in the session", %{conn: conn, player: player} do
      conn = PlayerAuth.log_in_player(conn, player)
      assert token = get_session(conn, :player_token)
      assert get_session(conn, :live_socket_id) == "players_sessions:#{player.id}"
      assert redirected_to(conn) == ~p"/"
      assert Players.get_player_by_session_token(token)
    end

    test "clears everything previously stored in the session", %{conn: conn, player: player} do
      conn = conn |> put_session(:to_be_removed, "value") |> PlayerAuth.log_in_player(player)
      refute get_session(conn, :to_be_removed)
    end

    test "redirects to the configured path", %{conn: conn, player: player} do
      conn = conn |> put_session(:player_return_to, "/hello") |> PlayerAuth.log_in_player(player)
      assert redirected_to(conn) == "/hello"
    end

    test "writes a cookie if remember_me is configured", %{conn: conn, player: player} do
      conn =
        conn |> fetch_cookies() |> PlayerAuth.log_in_player(player, %{"remember_me" => "true"})

      assert get_session(conn, :player_token) == conn.cookies[@remember_me_cookie]

      assert %{value: signed_token, max_age: max_age} = conn.resp_cookies[@remember_me_cookie]
      assert signed_token != get_session(conn, :player_token)
      assert max_age == 5_184_000
    end
  end

  describe "logout_player/1" do
    test "erases session and cookies", %{conn: conn, player: player} do
      player_token = Players.generate_player_session_token(player)

      conn =
        conn
        |> put_session(:player_token, player_token)
        |> put_req_cookie(@remember_me_cookie, player_token)
        |> fetch_cookies()
        |> PlayerAuth.log_out_player()

      refute get_session(conn, :player_token)
      refute conn.cookies[@remember_me_cookie]
      assert %{max_age: 0} = conn.resp_cookies[@remember_me_cookie]
      assert redirected_to(conn) == ~p"/"
      refute Players.get_player_by_session_token(player_token)
    end

    test "broadcasts to the given live_socket_id", %{conn: conn} do
      live_socket_id = "players_sessions:abcdef-token"
      ForkaWeb.Endpoint.subscribe(live_socket_id)

      conn
      |> put_session(:live_socket_id, live_socket_id)
      |> PlayerAuth.log_out_player()

      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect", topic: ^live_socket_id}
    end

    test "works even if player is already logged out", %{conn: conn} do
      conn = conn |> fetch_cookies() |> PlayerAuth.log_out_player()
      refute get_session(conn, :player_token)
      assert %{max_age: 0} = conn.resp_cookies[@remember_me_cookie]
      assert redirected_to(conn) == ~p"/"
    end
  end

  describe "fetch_current_player/2" do
    test "authenticates player from session", %{conn: conn, player: player} do
      player_token = Players.generate_player_session_token(player)

      conn =
        conn |> put_session(:player_token, player_token) |> PlayerAuth.fetch_current_player([])

      assert conn.assigns.current_player.id == player.id
    end

    test "upgrades a pre-upgrade token-keyed live_socket_id to the player-keyed id", %{
      conn: conn,
      player: player
    } do
      player_token = Players.generate_player_session_token(player)
      legacy_socket_id = "players_sessions:#{Base.url_encode64(player_token)}"

      conn =
        conn
        |> put_session(:player_token, player_token)
        |> put_session(:live_socket_id, legacy_socket_id)
        |> PlayerAuth.fetch_current_player([])

      assert conn.assigns.current_player.id == player.id
      assert get_session(conn, :live_socket_id) == "players_sessions:#{player.id}"
    end

    test "authenticates player from cookies", %{conn: conn, player: player} do
      logged_in_conn =
        conn |> fetch_cookies() |> PlayerAuth.log_in_player(player, %{"remember_me" => "true"})

      player_token = logged_in_conn.cookies[@remember_me_cookie]
      %{value: signed_token} = logged_in_conn.resp_cookies[@remember_me_cookie]

      conn =
        conn
        |> put_req_cookie(@remember_me_cookie, signed_token)
        |> PlayerAuth.fetch_current_player([])

      assert conn.assigns.current_player.id == player.id
      assert get_session(conn, :player_token) == player_token
      assert get_session(conn, :live_socket_id) == "players_sessions:#{player.id}"
    end

    test "does not authenticate if data is missing", %{conn: conn, player: player} do
      _ = Players.generate_player_session_token(player)
      conn = PlayerAuth.fetch_current_player(conn, [])
      refute get_session(conn, :player_token)
      refute conn.assigns.current_player
    end
  end

  describe "on_mount :mount_current_player" do
    test "assigns current_player based on a valid player_token", %{conn: conn, player: player} do
      player_token = Players.generate_player_session_token(player)
      session = conn |> put_session(:player_token, player_token) |> get_session()

      {:cont, updated_socket} =
        PlayerAuth.on_mount(:mount_current_player, %{}, session, %LiveView.Socket{})

      assert updated_socket.assigns.current_player.id == player.id
    end

    test "assigns nil to current_player assign if there isn't a valid player_token", %{conn: conn} do
      player_token = "invalid_token"
      session = conn |> put_session(:player_token, player_token) |> get_session()

      {:cont, updated_socket} =
        PlayerAuth.on_mount(:mount_current_player, %{}, session, %LiveView.Socket{})

      assert updated_socket.assigns.current_player == nil
    end

    test "assigns nil to current_player assign if there isn't a player_token", %{conn: conn} do
      session = conn |> get_session()

      {:cont, updated_socket} =
        PlayerAuth.on_mount(:mount_current_player, %{}, session, %LiveView.Socket{})

      assert updated_socket.assigns.current_player == nil
    end
  end

  describe "on_mount :ensure_authenticated" do
    test "authenticates current_player based on a valid player_token", %{
      conn: conn,
      player: player
    } do
      player_token = Players.generate_player_session_token(player)
      session = conn |> put_session(:player_token, player_token) |> get_session()

      {:cont, updated_socket} =
        PlayerAuth.on_mount(:ensure_authenticated, %{}, session, %LiveView.Socket{})

      assert updated_socket.assigns.current_player.id == player.id
    end

    test "redirects to login page if there isn't a valid player_token", %{conn: conn} do
      player_token = "invalid_token"
      session = conn |> put_session(:player_token, player_token) |> get_session()

      socket = %LiveView.Socket{
        endpoint: ForkaWeb.Endpoint,
        assigns: %{__changed__: %{}, flash: %{}}
      }

      {:halt, updated_socket} = PlayerAuth.on_mount(:ensure_authenticated, %{}, session, socket)
      assert updated_socket.assigns.current_player == nil

      assert Phoenix.Flash.get(updated_socket.assigns.flash, :error) ==
               "Você precisa entrar para acessar esta página."
    end

    test "redirects to login page if there isn't a player_token", %{conn: conn} do
      session = conn |> get_session()

      socket = %LiveView.Socket{
        endpoint: ForkaWeb.Endpoint,
        assigns: %{__changed__: %{}, flash: %{}}
      }

      {:halt, updated_socket} = PlayerAuth.on_mount(:ensure_authenticated, %{}, session, socket)
      assert updated_socket.assigns.current_player == nil

      assert Phoenix.Flash.get(updated_socket.assigns.flash, :error) ==
               "Você precisa entrar para acessar esta página."
    end
  end

  describe "on_mount :redirect_if_player_is_authenticated" do
    test "redirects if there is an authenticated  player ", %{conn: conn, player: player} do
      player_token = Players.generate_player_session_token(player)
      session = conn |> put_session(:player_token, player_token) |> get_session()

      assert {:halt, _updated_socket} =
               PlayerAuth.on_mount(
                 :redirect_if_player_is_authenticated,
                 %{},
                 session,
                 %LiveView.Socket{}
               )
    end

    test "doesn't redirect if there is no authenticated player", %{conn: conn} do
      session = conn |> get_session()

      assert {:cont, _updated_socket} =
               PlayerAuth.on_mount(
                 :redirect_if_player_is_authenticated,
                 %{},
                 session,
                 %LiveView.Socket{}
               )
    end
  end

  describe "redirect_if_player_is_authenticated/2" do
    test "redirects if player is authenticated", %{conn: conn, player: player} do
      conn =
        conn
        |> assign(:current_player, player)
        |> PlayerAuth.redirect_if_player_is_authenticated([])

      assert conn.halted
      assert redirected_to(conn) == ~p"/"
    end

    test "does not redirect if player is not authenticated", %{conn: conn} do
      conn = PlayerAuth.redirect_if_player_is_authenticated(conn, [])
      refute conn.halted
      refute conn.status
    end
  end

  describe "require_authenticated_player/2" do
    test "redirects if player is not authenticated", %{conn: conn} do
      conn = conn |> fetch_flash() |> PlayerAuth.require_authenticated_player([])
      assert conn.halted

      assert redirected_to(conn) == ~p"/players/log_in"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "Você precisa entrar para acessar esta página."
    end

    test "stores the path to redirect to on GET", %{conn: conn} do
      halted_conn =
        %{conn | path_info: ["foo"], query_string: ""}
        |> fetch_flash()
        |> PlayerAuth.require_authenticated_player([])

      assert halted_conn.halted
      assert get_session(halted_conn, :player_return_to) == "/foo"

      halted_conn =
        %{conn | path_info: ["foo"], query_string: "bar=baz"}
        |> fetch_flash()
        |> PlayerAuth.require_authenticated_player([])

      assert halted_conn.halted
      assert get_session(halted_conn, :player_return_to) == "/foo?bar=baz"

      halted_conn =
        %{conn | path_info: ["foo"], query_string: "bar", method: "POST"}
        |> fetch_flash()
        |> PlayerAuth.require_authenticated_player([])

      assert halted_conn.halted
      refute get_session(halted_conn, :player_return_to)
    end

    test "does not redirect if player is authenticated", %{conn: conn, player: player} do
      conn =
        conn |> assign(:current_player, player) |> PlayerAuth.require_authenticated_player([])

      refute conn.halted
      refute conn.status
    end
  end

  describe "player LiveView locale" do
    test "sets Gettext locale to pt_BR on mount_current_player and translates errors and flash chrome",
         %{conn: conn} do
      session = conn |> get_session()
      Gettext.put_locale(ForkaWeb.Gettext, "en")

      {:cont, _updated_socket} =
        PlayerAuth.on_mount(:mount_current_player, %{}, session, %LiveView.Socket{})

      assert Gettext.get_locale(ForkaWeb.Gettext) == "pt_BR"

      assert Gettext.gettext(ForkaWeb.Gettext, "Success!") == "Sucesso!"
      assert Gettext.gettext(ForkaWeb.Gettext, "Error!") == "Erro!"
      assert Gettext.gettext(ForkaWeb.Gettext, "close") == "fechar"

      assert ForkaWeb.CoreComponents.translate_error({"can't be blank", []}) ==
               "não pode ficar em branco"

      assert ForkaWeb.CoreComponents.translate_error({"has already been taken", []}) ==
               "já está em uso"

      assert ForkaWeb.CoreComponents.translate_error({"must have the @ sign and no spaces", []}) ==
               "deve conter @ e não ter espaços"

      assert ForkaWeb.CoreComponents.translate_error(
               {"only letters, numbers, and underscores allowed", []}
             ) == "use apenas letras, números e underline (_)"

      assert ForkaWeb.CoreComponents.translate_error({"did not change", []}) ==
               "não foi alterado"

      assert ForkaWeb.CoreComponents.translate_error({"does not match password", []}) ==
               "não confere com a senha"

      assert ForkaWeb.CoreComponents.translate_error({"is not valid", []}) ==
               "não é válida"

      assert ForkaWeb.CoreComponents.translate_error(
               {"should be at least %{count} character(s)", [count: 12]}
             ) == "deve ter no mínimo 12 caracteres"
    end
  end

  describe "safe_return_to/1" do
    test "accepts allowlisted room invite paths and rejects open redirects, backslashes, or non-allowlisted routes" do
      valid_id = Ecto.UUID.generate()
      assert PlayerAuth.safe_return_to("/rooms/#{valid_id}/join") == "/rooms/#{valid_id}/join"

      assert PlayerAuth.safe_return_to(nil) == nil
      assert PlayerAuth.safe_return_to("") == nil
      assert PlayerAuth.safe_return_to("//evil.com") == nil
      assert PlayerAuth.safe_return_to("https://evil.com/rooms/#{valid_id}/join") == nil
      assert PlayerAuth.safe_return_to("/\\evil.com") == nil
      assert PlayerAuth.safe_return_to("/rooms/#{valid_id}\\join") == nil
      assert PlayerAuth.safe_return_to("/rooms/#{valid_id}/join\\evil") == nil
      assert PlayerAuth.safe_return_to("/rooms/#{valid_id}/join?ref=copy") == nil
      assert PlayerAuth.safe_return_to("/rooms/not-a-uuid/join") == nil
      assert PlayerAuth.safe_return_to("/players/settings") == nil
      assert PlayerAuth.safe_return_to("/rooms/#{valid_id}/join\r\nSet-Cookie: a=b") == nil
      assert PlayerAuth.safe_return_to("rooms/#{valid_id}/join") == nil
    end

    test "log_in_player/3 prefers valid session :player_return_to, falls back to allowlisted params return_to, and ignores unsafe values",
         %{
           conn: conn,
           player: player
         } do
      valid_id = Ecto.UUID.generate()
      invite_path = "/rooms/#{valid_id}/join"

      conn_param = PlayerAuth.log_in_player(conn, player, %{"return_to" => invite_path})
      assert redirected_to(conn_param) == invite_path

      conn_unsafe = PlayerAuth.log_in_player(conn, player, %{"return_to" => "https://evil.com"})
      assert redirected_to(conn_unsafe) == ~p"/"

      conn_backslash =
        PlayerAuth.log_in_player(conn, player, %{"return_to" => "/rooms/#{valid_id}/join\\evil"})

      assert redirected_to(conn_backslash) == ~p"/"

      conn_session =
        conn
        |> put_session(:player_return_to, "/players/settings")
        |> PlayerAuth.log_in_player(player, %{"return_to" => invite_path})

      assert redirected_to(conn_session) == "/players/settings"

      conn_bad_session =
        conn
        |> put_session(:player_return_to, "/players/settings\\evil")
        |> PlayerAuth.log_in_player(player, %{})

      assert redirected_to(conn_bad_session) == ~p"/"
    end
  end

  describe "disconnect_player/2" do
    test "AC-P4: broadcasts a disconnect to the player's stable live socket topic" do
      player = insert(:player)
      topic = "players_sessions:#{player.id}"
      ForkaWeb.Endpoint.subscribe(topic)

      assert :ok = PlayerAuth.disconnect_player(player)

      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
    end

    test "skips the sender pid when :except is given" do
      player = insert(:player)
      topic = "players_sessions:#{player.id}"
      ForkaWeb.Endpoint.subscribe(topic)

      assert :ok = PlayerAuth.disconnect_player(player, except: self())

      refute_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
    end
  end
end
