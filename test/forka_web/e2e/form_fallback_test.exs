defmodule ForkaWeb.E2E.FormFallbackTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` because
  # `Swoosh.TestAssertions.set_swoosh_global/1` requires non-async execution.
  use ForkaWeb.E2ECase, async: false

  import Swoosh.TestAssertions

  alias Forka.Backoffice
  alias Forka.Players
  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.{Page, Route}
  alias Swoosh.Email

  @pt_br_fallback "A ação não foi concluída. É preciso ter JavaScript — ative-o ou aguarde a página carregar e tente novamente."
  @en_fallback "Action not completed. JavaScript is needed — enable it or wait for the page to load and try again."

  setup :set_swoosh_global

  @tag browser_context_opts: [java_script_enabled: false]
  test "player forms with JS off do not leak", %{conn: conn} do
    player = insert(:player, email: "semjs@example.com")
    token = create_reset_token!(player)

    secret_password = "NovaSenhaSemJs123!"
    new_email = "novo-semjs@example.com"

    with_recorded_requests(conn, fn conn ->
      # 1. Player reset password
      conn =
        conn
        |> visit(~p"/players/reset_password/#{token}")
        |> fill_in("Nova senha", with: secret_password)
        |> fill_in("Confirmar nova senha", with: secret_password)
        |> click_button("Redefinir senha")
        |> assert_path(~p"/players/reset_password/#{token}", query_params: %{})
        |> assert_has("#flash-error", text: @pt_br_fallback)

      assert_no_url_leaks!([secret_password])
      assert Players.get_player_by_email_and_password(player.email, "Password1!456")
      refute Players.get_player_by_email_and_password(player.email, secret_password)
      assert Players.get_player_by_reset_password_token(token).id == player.id

      # 2. Player forgot password
      conn =
        conn
        |> visit(~p"/players/reset_password")
        |> fill_in("E-mail", with: player.email)
        |> click_button("Enviar instruções")
        |> assert_path(~p"/players/reset_password", query_params: %{})
        |> assert_has("#flash-error", text: @pt_br_fallback)

      assert_no_url_leaks!([player.email])
      refute_email_sent()

      # 3. Player resend confirmation
      conn =
        conn
        |> visit(~p"/players/confirm")
        |> fill_in("E-mail", with: player.email)
        |> click_button("Reenviar instruções de confirmação")
        |> assert_path(~p"/players/confirm", query_params: %{})
        |> assert_has("#flash-error", text: @pt_br_fallback)

      assert_no_url_leaks!([player.email])
      refute_email_sent()

      # 4. Player settings email change (log in natively via POST /players/log_in)
      conn
      |> visit(~p"/players/log_in")
      |> fill_in("E-mail ou nome de usuário", with: player.email)
      |> fill_in("Senha", with: "Password1!456")
      |> click_button("Entrar")
      |> assert_path(~p"/")
      |> visit(~p"/players/settings")
      |> within("#email_form", fn session ->
        session
        |> fill_in("E-mail", with: new_email)
        |> fill_in("Senha atual", with: "Password1!456")
        |> click_button("Alterar e-mail")
      end)
      |> assert_path(~p"/players/settings", query_params: %{})
      |> assert_has("#flash-error", text: @pt_br_fallback)

      assert_no_url_leaks!(["Password1!456", new_email])
      assert Players.get_player_by_email(player.email)
      refute Players.get_player_by_email(new_email)
      refute_email_sent()
    end)
  end

  test "reset before app.js loads is refused, token kept", %{conn: conn} do
    player = insert(:player, email: "semscript@example.com")
    token = create_reset_token!(player)
    secret_password = "NovaSenhaAntesScript123!"

    with_recorded_requests(conn, [abort_app_js: true], fn conn ->
      conn
      |> visit(~p"/players/reset_password/#{token}")
      |> fill_in("Nova senha", with: secret_password)
      |> fill_in("Confirmar nova senha", with: secret_password)
      |> click_button("Redefinir senha")
      |> assert_path(~p"/players/reset_password/#{token}", query_params: %{})
      |> assert_has("#flash-error", text: @pt_br_fallback)

      assert_no_url_leaks!([secret_password])
      assert Players.get_player_by_email_and_password(player.email, "Password1!456")
      refute Players.get_player_by_email_and_password(player.email, secret_password)
      assert Players.get_player_by_reset_password_token(token).id == player.id
    end)
  end

  @tag browser_context_opts: [java_script_enabled: false]
  test "admin forms with JS off do not leak", %{conn: conn} do
    admin = insert(:admin, email: "admin-nojs@example.com")
    new_email = "admin-new-nojs@example.com"

    with_recorded_requests(conn, fn conn ->
      # 1. Admin resend confirmation (/admin/confirm has placeholder="Email", no label)
      conn =
        conn
        |> visit(~p"/admin/confirm")
        |> type(~s|input[name="admin[email]"]|, admin.email)
        |> click_button("Resend confirmation instructions")
        |> assert_path(~p"/admin/confirm", query_params: %{})
        |> assert_has("#flash-error", text: @en_fallback)

      assert_no_url_leaks!([admin.email])
      refute_email_sent()

      # 2. Admin settings email change (log in natively via POST /admin/log_in)
      conn
      |> visit(~p"/admin/log_in")
      |> fill_in("Email", with: admin.email)
      |> fill_in("Password", with: "Password1!456")
      |> click_button("Log in")
      |> assert_path(~p"/admin/categories")
      |> visit(~p"/admin/settings")
      |> within("#email_form", fn session ->
        session
        |> fill_in("Email", with: new_email)
        |> fill_in("Current password", with: "Password1!456")
        |> click_button("Change Email")
      end)
      |> assert_path(~p"/admin/settings", query_params: %{})
      |> assert_has("#flash-error", text: @en_fallback)

      assert_no_url_leaks!(["Password1!456", new_email])
      assert Backoffice.get_admin_by_email(admin.email)
      refute Backoffice.get_admin_by_email(new_email)
      refute_email_sent()
    end)
  end

  test "forms refuse safely while the socket is connecting", %{conn: conn} do
    player = insert(:player, email: "conectando@example.com")
    admin = insert(:admin, email: "admin-connecting@example.com")
    token = create_reset_token!(player)
    secret_password = "NovaSenhaConectando123!"

    timeout = Config.global(:timeout)

    # Keep LiveSocket's WebSocket permanently in CONNECTING state while app.js loads normally.
    {:ok, _} =
      Page.add_init_script(
        conn.page_id,
        source:
          "window.WebSocket = class PendingWebSocket { constructor() { this.readyState = 0; } close() {} send() {} };",
        timeout: timeout
      )

    # Block LongPoll fallback too so the LiveView genuinely stays unconnected.
    {:ok, _} =
      Page.route(
        conn.page_id,
        "**/live/longpoll*",
        fn route, _request ->
          {:ok, _} = Route.abort(route, error_code: "failed")
        end,
        timeout: timeout
      )

    try do
      # 1. Player reset password (player layout / #flash-group)
      conn =
        conn
        |> visit(~p"/players/reset_password/#{token}")
        |> evaluate("Boolean(window.liveSocket) && !window.liveSocket.isConnected()", &assert(&1))
        |> fill_in("Nova senha", with: secret_password)
        |> fill_in("Confirmar nova senha", with: secret_password)
        |> click_button("Redefinir senha")
        |> assert_path(~p"/players/reset_password/#{token}", query_params: %{})
        |> assert_has("#flash-error", text: @pt_br_fallback)

      assert Players.get_player_by_email_and_password(player.email, "Password1!456")
      refute Players.get_player_by_email_and_password(player.email, secret_password)
      assert Players.get_player_by_reset_password_token(token).id == player.id

      # 2. Admin settings email change (Backpex layout / admin.html.heex)
      conn
      |> visit(~p"/admin/log_in")
      |> fill_in("Email", with: admin.email)
      |> fill_in("Password", with: "Password1!456")
      |> click_button("Log in")
      |> assert_path(~p"/admin/categories")
      |> visit(~p"/admin/settings")
      |> evaluate("Boolean(window.liveSocket) && !window.liveSocket.isConnected()", &assert(&1))
      |> within("#email_form", fn session ->
        session
        |> fill_in("Email", with: "admin-changed@example.com")
        |> fill_in("Current password", with: "Password1!456")
        |> click_button("Change Email")
      end)
      |> assert_path(~p"/admin/settings", query_params: %{})
      |> assert_has("#flash-error", text: @en_fallback)

      assert Backoffice.get_admin_by_email(admin.email)
      refute Backoffice.get_admin_by_email("admin-changed@example.com")
      refute_email_sent()
    after
      {:ok, _} = Page.unroute_all(conn.page_id, timeout: timeout)
    end
  end

  test "reset refuses safely while the join is pending", %{conn: conn} do
    player = insert(:player, email: "join-pendente@example.com")
    token = create_reset_token!(player)
    secret_password = "NovaSenhaJoinPendente123!"
    timeout = Config.global(:timeout)

    # Allow the WebSocket transport to open so liveSocket.isConnected() is true,
    # while holding LiveView's phx_join so the view stays unjoined.
    {:ok, _} =
      Page.add_init_script(
        conn.page_id,
        source: """
        (() => {
          const RealWebSocket = window.WebSocket;
          let resolveDelayed;
          window.__joinDelayed = new Promise((resolve) => { resolveDelayed = resolve; });
          window.__delayedPhxJoins = [];
          window.WebSocket = class DelayedJoinWebSocket extends RealWebSocket {
            send(data) {
              if (typeof data === "string" && data.includes('"phx_join"') && data.includes('"lv:')) {
                window.__delayedPhxJoins.push(data);
                resolveDelayed(true);
                return;
              }
              return super.send(data);
            }
          };
        })();
        """,
        timeout: timeout
      )

    with_recorded_requests(conn, fn conn ->
      conn
      |> visit(~p"/players/reset_password/#{token}")
      |> evaluate(
        "window.__joinDelayed.then(() => Boolean(window.liveSocket?.isConnected()) && !document.querySelector('[data-phx-main].phx-connected'))",
        &assert(&1)
      )
      |> fill_in("Nova senha", with: secret_password)
      |> fill_in("Confirmar nova senha", with: secret_password)
      |> click_button("Redefinir senha")
      |> assert_path(~p"/players/reset_password/#{token}", query_params: %{})
      |> assert_has("#flash-error", text: @pt_br_fallback)

      assert_no_url_leaks!([secret_password])
      assert Players.get_player_by_email_and_password(player.email, "Password1!456")
      refute Players.get_player_by_email_and_password(player.email, secret_password)
      assert Players.get_player_by_reset_password_token(token).id == player.id
    end)
  end

  defp with_recorded_requests(conn, opts \\ [], fun) do
    timeout = Config.global(:timeout)
    test_pid = self()
    abort_app_js? = Keyword.get(opts, :abort_app_js, false)

    {:ok, _} =
      Page.route(
        conn.page_id,
        "**/*",
        fn route, request ->
          if abort_app_js? and String.contains?(request.url, "/assets/app.js") do
            {:ok, _} = Route.abort(route, error_code: "failed")
          else
            send(test_pid, {:recorded_request, request.method, request.url})
            {:ok, _} = Route.continue(route)
          end
        end,
        timeout: timeout
      )

    try do
      fun.(conn)
    after
      {:ok, _} = Page.unroute_all(conn.page_id, timeout: timeout)
    end
  end

  defp assert_no_url_leaks!(secrets) do
    urls = drain_recorded_urls([])

    for secret <- secrets,
        variant <- Enum.uniq([secret, URI.encode_www_form(secret), URI.encode(secret)]),
        url <- urls do
      refute String.contains?(url, variant),
             "expected no request URL to contain #{inspect(secret)}, got: #{inspect(url)}"
    end
  end

  defp drain_recorded_urls(acc) do
    receive do
      {:recorded_request, _method, url} -> drain_recorded_urls([url | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp create_reset_token!(player) do
    {:ok, %{text_body: body}} =
      Players.deliver_player_reset_password_instructions(
        player,
        &"[TOKEN]#{&1}[TOKEN]"
      )

    assert_receive {:email, %Email{subject: "Reset password instructions"}}
    [_, token | _] = String.split(body, "[TOKEN]")
    token
  end
end
