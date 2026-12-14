defmodule ForkaWeb.E2E.AccountTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` because
  # `Swoosh.TestAssertions.set_swoosh_global/1` routes emails from LiveView
  # processes to this test process and requires non-async execution.
  use ForkaWeb.E2ECase, async: false

  import Ecto.Query
  import Swoosh.TestAssertions

  alias Forka.Players
  alias Forka.Players.PlayerToken
  alias Forka.Repo
  alias PhoenixTest.Playwright
  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.{BrowserContext, Page}
  alias Swoosh.Email

  setup :set_swoosh_global

  test "a new player registers, lands signed in, and confirms the account from email", %{
    conn: conn
  } do
    email = "nova_jogadora@example.com"
    username = "nova_jogadora"
    password = "SenhaSegura123!"

    conn =
      conn
      |> visit(~p"/players/register")
      |> assert_has("[data-phx-main].phx-connected")
      |> fill_in("E-mail", with: email)
      |> fill_in("Nome de usuário", with: username)
      |> fill_in("Senha", with: password)
      |> click_button("Criar conta")
      |> assert_path(~p"/")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#rooms-live-status", text: "Ao vivo")
      |> assert_has("#flash-info", text: "Conta criada com sucesso!")
      |> assert_has(~s|summary[aria-label="Conta"]|)

    confirm_path = receive_email_path!(email, "Confirmation instructions")

    conn
    |> visit(confirm_path)
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: "Confirmar conta")
    |> click_button("Confirmar minha conta")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> assert_has("#flash-info", text: "Conta confirmada com sucesso!")
    |> assert_has(~s|summary[aria-label="Conta"]|)

    player = Players.get_player_by_email(email)
    assert player.username == username
    refute is_nil(player.confirmed_at)
  end

  test "a player signs in, signs out, and returns to the public room directory", %{
    conn: conn
  } do
    player = insert(:player, username: "lia")

    conn
    |> visit(~p"/players/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> fill_in("E-mail ou nome de usuário", with: player.email)
    |> fill_in("Senha", with: "Password1!456")
    |> click_button("Entrar")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> assert_has("#flash-info", text: "Bem-vindo de volta!")
    |> assert_has(~s|summary[aria-label="Conta"]|)
    # Dismiss the flash toast because fixed top-3 right-3 overlaps the top-right Conta button.
    |> click("#flash-info")
    |> refute_has("#flash-info")
    |> click(~s|summary[aria-label="Conta"]|)
    |> click_link("Sair")
    |> assert_has("#flash-info", text: "Você saiu da conta.")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> refute_has(~s|summary[aria-label="Conta"]|)
    |> assert_has("header a", text: "Entrar")
    |> assert_has("header a", text: "Criar conta")
  end

  @tag browser_context_opts: [viewport: %{width: 390, height: 844}, is_mobile: true]
  test "a player signs in and signs out on the mobile viewport", %{conn: conn} do
    player = insert(:player, username: "bruno")

    conn
    |> visit(~p"/players/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> evaluate("window.innerWidth", &assert(&1 == 390))
    |> fill_in("E-mail ou nome de usuário", with: player.email)
    |> fill_in("Senha", with: "Password1!456")
    |> click_button("Entrar")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> assert_has("#flash-info", text: "Bem-vindo de volta!")
    |> assert_has("#create-room-mobile", text: "Criar sala")
    |> assert_has(~s|summary[aria-label="Conta"]|)
    # Dismiss the flash toast because fixed top-3 right-3 overlaps the top-right Conta button.
    |> click("#flash-info")
    |> refute_has("#flash-info")
    |> click(~s|summary[aria-label="Conta"]|)
    |> click_link("Sair")
    |> assert_has("#flash-info", text: "Você saiu da conta.")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has(~s|summary[aria-label="Conta"]|)
    |> assert_has("header a", text: "Entrar")
  end

  test "wrong password and invalid registration fields show pt-BR error messages", %{
    conn: conn
  } do
    player = insert(:player, email: "existente@example.com")

    conn
    |> visit(~p"/players/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> fill_in("E-mail ou nome de usuário", with: player.email)
    |> fill_in("Senha", with: "SenhaErrada123!")
    |> click_button("Entrar")
    |> assert_has("#flash-error", text: "E-mail, usuário ou senha inválidos.")
    |> assert_path(~p"/players/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has(~s|input[name="player[email_or_username]"]|, value: player.email)
    |> refute_has(~s|summary[aria-label="Conta"]|)
    |> visit(~p"/players/register")
    |> assert_has("[data-phx-main].phx-connected")
    |> fill_in("E-mail", with: player.email)
    |> fill_in("Nome de usuário", with: "bad user!")
    |> fill_in("Senha", with: "curta123")
    |> click_button("Criar conta")
    |> assert_has(
      ~s|#registration_form [role="alert"]|,
      text: "Revise os campos abaixo para continuar."
    )
    |> assert_path(~p"/players/register")
    |> assert_has("#player_email-feedback", text: "já está em uso")
    |> assert_has(
      "#player_username-feedback",
      text: "use apenas letras, números e underline (_)"
    )
    |> assert_has("#player_password-feedback", text: "deve ter no mínimo 12 caracteres")
  end

  test "a player requests a password reset, follows the email link, and signs in with the new password",
       %{conn: conn} do
    player = insert(:player, email: "recuperar@example.com")
    new_password = "NovaSenhaForte123!"

    conn =
      conn
      |> visit(~p"/players/log_in")
      |> assert_has("[data-phx-main].phx-connected")
      |> click_link("Esqueceu a senha?")
      |> assert_path(~p"/players/reset_password")
      |> assert_has("[data-phx-main].phx-connected")
      |> fill_in("E-mail", with: player.email)
      |> click_button("Enviar instruções")
      |> assert_path(~p"/")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has(
        "#flash-info",
        text:
          "Se este e-mail estiver cadastrado, você receberá as instruções para redefinir sua senha em instantes."
      )

    reset_path = receive_email_path!(player.email, "Reset password instructions")

    conn
    |> visit(reset_path)
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: "Redefinir senha")
    |> fill_in("Nova senha", with: new_password)
    |> fill_in("Confirmar nova senha", with: new_password)
    |> click_button("Redefinir senha")
    |> assert_path(~p"/players/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-info", text: "Senha redefinida com sucesso!")
    |> fill_in("E-mail ou nome de usuário", with: player.email)
    |> fill_in("Senha", with: new_password)
    |> click_button("Entrar")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> assert_has("#flash-info", text: "Bem-vindo de volta!")
    |> assert_has(~s|summary[aria-label="Conta"]|)
  end

  test "expired and already-used reset links show a clear pt-BR error and a way to request a new link",
       %{conn: conn} do
    player = insert(:player)
    expired_token = create_reset_token!(player)
    backdate_reset_tokens!(player, 2)

    conn =
      conn
      |> visit(~p"/players/reset_password/#{expired_token}")
      |> assert_path(~p"/players/reset_password")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#flash-error", text: "O link para redefinir a senha é inválido ou expirou.")
      |> assert_has("h1", text: "Esqueceu a senha?")
      |> assert_has("#reset_password_form button", text: "Enviar instruções")

    used_token = create_reset_token!(player)

    {:ok, _player} =
      Players.reset_player_password(used_token, %{
        password: "NovaSenhaUsada123!",
        password_confirmation: "NovaSenhaUsada123!"
      })

    conn
    |> visit(~p"/players/reset_password/#{used_token}")
    |> assert_path(~p"/players/reset_password")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-error", text: "O link para redefinir a senha é inválido ou expirou.")
    |> assert_has("#reset_password_form button", text: "Enviar instruções")
  end

  test "submitting an open reset form after its link expires or is used in another tab keeps the password and lets the player request a new link",
       %{conn: conn} = context do
    player = insert(:player, email: "open-reset@example.com")
    expired_token = create_reset_token!(player)

    conn =
      conn
      |> visit(~p"/players/reset_password/#{expired_token}")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1", text: "Redefinir senha")
      |> fill_in("Nova senha", with: "SenhaExpirada123!")
      |> fill_in("Confirmar nova senha", with: "SenhaExpirada123!")

    backdate_reset_tokens!(player, 2)

    conn =
      conn
      |> click_button("Redefinir senha")
      |> assert_path(~p"/players/reset_password")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#flash-error", text: "O link para redefinir a senha é inválido ou expirou.")
      |> assert_has("h1", text: "Esqueceu a senha?")
      |> assert_has("#reset_password_form button", text: "Enviar instruções")

    assert Players.get_player_by_email_and_password(player.email, "Password1!456")
    refute Players.get_player_by_email_and_password(player.email, "SenhaExpirada123!")

    shared_token = create_reset_token!(player)

    conn =
      conn
      |> visit(~p"/players/reset_password/#{shared_token}")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1", text: "Redefinir senha")

    context
    |> second_session()
    |> visit(~p"/players/reset_password/#{shared_token}")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: "Redefinir senha")
    |> fill_in("Nova senha", with: "NovaSenhaAbaDois123!")
    |> fill_in("Confirmar nova senha", with: "NovaSenhaAbaDois123!")
    |> click_button("Redefinir senha")
    |> assert_path(~p"/players/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-info", text: "Senha redefinida com sucesso!")

    conn
    |> fill_in("Nova senha", with: "NovaSenhaAbaUm123!")
    |> fill_in("Confirmar nova senha", with: "NovaSenhaAbaUm123!")
    |> click_button("Redefinir senha")
    |> assert_path(~p"/players/reset_password")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-error", text: "O link para redefinir a senha é inválido ou expirou.")
    |> assert_has("h1", text: "Esqueceu a senha?")
    |> fill_in("E-mail", with: player.email)
    |> click_button("Enviar instruções")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has(
      "#flash-info",
      text:
        "Se este e-mail estiver cadastrado, você receberá as instruções para redefinir sua senha em instantes."
    )

    assert Players.get_player_by_email_and_password(player.email, "NovaSenhaAbaDois123!")
    refute Players.get_player_by_email_and_password(player.email, "NovaSenhaAbaUm123!")

    new_reset_path = receive_email_path!(player.email, "Reset password instructions")
    assert String.starts_with?(new_reset_path, "/players/reset_password/")
    refute new_reset_path == ~p"/players/reset_password/#{shared_token}"
  end

  test "a player changes their password on the account settings screen and sees the success message",
       %{conn: conn} do
    player = insert(:player)
    new_password = "NovaSenhaConta123!"

    conn
    |> log_in(player)
    # Dismiss the flash toast because fixed top-3 right-3 overlaps the top-right Conta button.
    |> click("#flash-info")
    |> refute_has("#flash-info")
    |> click(~s|summary[aria-label="Conta"]|)
    |> click_link("Minha conta")
    |> assert_path(~p"/players/settings")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: "Minha conta")
    |> within("#password_form", fn session ->
      session
      |> fill_in("Nova senha", with: new_password)
      |> fill_in("Confirmar nova senha", with: new_password)
      |> fill_in("Senha atual", with: "Password1!456")
      |> click_button("Alterar senha")
    end)
    |> assert_has("#flash-info", text: "Senha atualizada com sucesso!")
    |> assert_path(~p"/players/settings")
    |> assert_has("[data-phx-main].phx-connected")

    assert Players.get_player_by_email_and_password(player.email, new_password)
  end

  test "player changes e-mail and rejects reused link", %{conn: conn} do
    old_email = "antigo@example.com"
    new_email = "novo@example.com"
    player = insert(:player, email: old_email, confirmed_at: ~U[2026-01-01 00:00:00Z])

    conn =
      conn
      |> log_in(player)
      |> click(~s|summary[aria-label="Conta"]|)
      |> click_link("Minha conta")
      |> assert_path(~p"/players/settings")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1", text: "Minha conta")
      |> assert_has(~s|form#email_form[phx-submit="update_email"]|)
      |> within("#email_form", fn session ->
        session
        |> fill_in("E-mail", with: new_email)
        |> fill_in("Senha atual", with: "Password1!456")
        |> click_button("Alterar e-mail")
      end)
      |> assert_path(~p"/players/settings")
      |> assert_has("#flash-info", text: "Enviamos um link de confirmação para o novo e-mail.")

    # E-mail stays unchanged in the database and on a fresh settings load until confirmed.
    assert Players.get_player!(player.id).email == old_email
    refute Players.get_player_by_email(new_email)

    conn =
      conn
      |> visit(~p"/players/settings")
      |> assert_path(~p"/players/settings")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has(~s|#email_form input[name="player[email]"]|, value: old_email)

    confirm_path = receive_email_path!(new_email, "Update email instructions")
    assert String.starts_with?(confirm_path, "/players/settings/confirm_email/")

    conn =
      conn
      |> visit(confirm_path)
      |> assert_path(~p"/players/settings")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#flash-info", text: "E-mail alterado com sucesso!")
      |> assert_has(~s|#email_form input[name="player[email]"]|, value: new_email)

    assert Players.get_player!(player.id).email == new_email
    refute Players.get_player_by_email(old_email)

    # Opening the same confirmation link a second time is rejected and changes nothing.
    conn
    |> visit(confirm_path)
    |> assert_path(~p"/players/settings")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-error", text: "O link de alteração de e-mail é inválido ou expirou.")
    |> assert_has(~s|#email_form input[name="player[email]"]|, value: new_email)

    assert Players.get_player!(player.id).email == new_email
    refute Players.get_player_by_email(old_email)
  end

  test "invalid e-mail change link shows pt-BR error", %{conn: conn} do
    player = insert(:player, email: "manter@example.com", confirmed_at: ~U[2026-01-01 00:00:00Z])

    conn
    |> log_in(player)
    |> visit(~p"/players/settings/confirm_email/token-invalido")
    |> assert_path(~p"/players/settings")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-error", text: "O link de alteração de e-mail é inválido ou expirou.")
    |> assert_has(~s|#email_form input[name="player[email]"]|, value: player.email)

    assert Players.get_player!(player.id).email == player.email
  end

  test "protected page redirects and returns after sign-in", %{conn: conn} do
    player = insert(:player, email: "retorno@example.com", confirmed_at: ~U[2026-01-01 00:00:00Z])

    conn
    |> visit(~p"/players/settings")
    |> assert_path(~p"/players/log_in", query_params: %{})
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-error", text: "Você precisa entrar para acessar esta página.")
    |> refute_has(~s|summary[aria-label="Conta"]|)
    |> complete_protected_sign_in(player)
  end

  @tag browser_context_opts: [viewport: %{width: 390, height: 844}, is_mobile: true]
  test "protected page returns after sign-in on mobile", %{conn: conn} do
    player =
      insert(:player,
        email: "retorno-mobile@example.com",
        confirmed_at: ~U[2026-01-01 00:00:00Z]
      )

    conn
    |> visit(~p"/players/settings")
    |> assert_path(~p"/players/log_in", query_params: %{})
    |> assert_has("[data-phx-main].phx-connected")
    |> evaluate("window.innerWidth", &assert(&1 == 390))
    |> assert_has("#flash-error", text: "Você precisa entrar para acessar esta página.")
    |> refute_has(~s|summary[aria-label="Conta"]|)
    |> complete_protected_sign_in(player)
  end

  test "interrupted password change disconnects other open tab", %{conn: conn} do
    player = insert(:player, username: "lia_f01")
    new_password = "NovaSenhaF01!123"

    submitting_tab =
      conn
      |> log_in(player)
      |> visit(~p"/players/settings")
      |> assert_has("[data-phx-main].phx-connected")

    shared_tab =
      submitting_tab
      |> open_tab()
      |> visit(~p"/rooms/new")
      |> assert_has("[data-phx-main].phx-connected")

    submitting_tab =
      submitting_tab
      |> evaluate(
        "HTMLFormElement.prototype.submit = function() { this.dataset.interruptedSubmit = '1'; }"
      )
      |> within("#password_form", fn session ->
        session
        |> fill_in("Nova senha", with: new_password)
        |> fill_in("Confirmar nova senha", with: new_password)
        |> fill_in("Senha atual", with: "Password1!456")
        |> click_button("Alterar senha")
      end)
      |> assert_has(~s|#password_form[data-interrupted-submit="1"]|)

    # Second tab disconnects right at server commit, before any admin action.
    shared_tab
    |> assert_path(~p"/players/log_in", timeout: 12_000)
    |> assert_has("[data-phx-main].phx-connected")

    assert Players.get_player_by_email_and_password(player.email, new_password)
    assert Repo.all(PlayerToken.by_player_and_contexts_query(player, :all)) == []

    submitting_tab
    |> visit(~p"/players/settings")
    |> assert_path(~p"/players/log_in")
  end

  test "normal password change keeps submitting tab signed in", %{conn: conn} = context do
    player = insert(:player, username: "lia_norm")
    new_password = "NovaSenhaNorm!123"

    submitting_tab =
      conn
      |> log_in(player)
      |> visit(~p"/players/settings")
      |> assert_has("[data-phx-main].phx-connected")

    other_tab =
      context
      |> second_session()
      |> log_in(player)
      |> visit(~p"/rooms/new")
      |> assert_has("[data-phx-main].phx-connected")

    submitting_tab
    |> within("#password_form", fn session ->
      session
      |> fill_in("Nova senha", with: new_password)
      |> fill_in("Confirmar nova senha", with: new_password)
      |> fill_in("Senha atual", with: "Password1!456")
      |> click_button("Alterar senha")
    end)
    |> assert_path(~p"/players/settings")
    |> assert_has("#flash-info", text: "Senha atualizada com sucesso!")
    |> assert_has("[data-phx-main].phx-connected")

    other_tab
    |> assert_path(~p"/players/log_in", timeout: 12_000)
    |> assert_has("[data-phx-main].phx-connected")
  end

  test "pre-upgrade cookie moves to player id and disconnects", %{conn: conn} = context do
    player = insert(:player, username: "lia_legacy")
    admin = insert(:admin)
    token = Players.generate_player_session_token(player)
    legacy_socket_id = "players_sessions:#{Base.url_encode64(token)}"

    legacy_tab =
      conn
      |> add_legacy_session_cookie(token, legacy_socket_id)
      |> visit(~p"/rooms/new")
      |> assert_has("[data-phx-main].phx-connected")

    context
    |> second_session()
    |> delete_player_as_admin(admin, player)

    legacy_tab
    |> assert_path(~p"/players/log_in", timeout: 12_000)
    |> assert_has("[data-phx-main].phx-connected")
  end

  defp add_legacy_session_cookie(session, player_token, legacy_socket_id) do
    session_opts =
      Plug.Session.init(
        store: :cookie,
        key: "_forka_key",
        signing_salt: "+MDt+5Hm",
        same_site: "Lax"
      )

    conn =
      Phoenix.ConnTest.build_conn()
      |> Map.put(:secret_key_base, ForkaWeb.Endpoint.config(:secret_key_base))
      |> Plug.Session.call(session_opts)
      |> Plug.Conn.fetch_session()
      |> Plug.Conn.put_session(:player_token, player_token)
      |> Plug.Conn.put_session(:live_socket_id, legacy_socket_id)
      |> Plug.Conn.send_resp(200, "")

    add_cookies(session, [
      [
        name: "_forka_key",
        value: conn.resp_cookies["_forka_key"].value,
        url: ForkaWeb.Endpoint.url()
      ]
    ])
  end

  defp open_tab(session) do
    timeout = Config.global(:timeout)
    {:ok, page} = BrowserContext.new_page(session.context_id, timeout: timeout)

    {:ok, _} =
      Page.update_subscription(page.guid,
        event: :console,
        enabled: true,
        timeout: timeout
      )

    {:ok, _} =
      Page.update_subscription(page.guid,
        event: :dialog,
        enabled: true,
        timeout: timeout
      )

    Playwright.build(%{
      context_id: session.context_id,
      page_id: page.guid,
      frame_id: page.main_frame.guid,
      tracing_id: session.tracing_id,
      config: []
    })
  end

  defp delete_player_as_admin(session, admin, player) do
    session
    |> visit(~p"/admin/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> fill_in("Email", with: admin.email)
    |> fill_in("Password", with: "Password1!456")
    |> click_button("Log in")
    |> assert_path(~p"/admin/categories")
    |> visit(~p"/admin/players")
    |> assert_has("[data-phx-main].phx-connected")
    |> click("#item-action-delete-#{player.id}")
    |> assert_has("#action-confirm-modal form button", text: "Delete")
    |> within("#action-confirm-modal", &click_button(&1, "Delete"))
    |> assert_has("#flash-info", text: "has been deleted successfully.")
  end

  defp complete_protected_sign_in(conn, player) do
    conn
    |> fill_in("E-mail ou nome de usuário", with: player.email)
    |> fill_in("Senha", with: "Password1!456")
    |> click_button("Entrar")
    |> assert_path(~p"/players/settings")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-info", text: "Bem-vindo de volta!")
    |> assert_has("h1", text: "Minha conta")
    |> assert_has(~s|#email_form input[name="player[email]"]|, value: player.email)
    |> assert_has(~s|summary[aria-label="Conta"]|)
  end

  defp receive_email_path!(recipient_email, expected_subject) do
    assert_receive {:email, %Email{subject: ^expected_subject, to: to, text_body: body}}, 2_000

    assert Enum.any?(to, fn {_name, address} -> address == recipient_email end),
           "expected email to #{recipient_email}, got: #{inspect(to)}"

    [url] =
      Regex.run(~r|https?://[^\s]+|, body) ||
        flunk("expected URL in email body, got: #{inspect(body)}")

    expected_origin = URI.parse(ForkaWeb.Endpoint.url())
    uri = URI.parse(url)

    assert {uri.scheme, uri.host, uri.port} ==
             {expected_origin.scheme, expected_origin.host, expected_origin.port},
           "expected email URL origin #{ForkaWeb.Endpoint.url()}, got: #{url}"

    # Visit only path and query because the test server listens on a random port.
    if uri.query, do: "#{uri.path}?#{uri.query}", else: uri.path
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

  defp backdate_reset_tokens!(player, days_ago) do
    past = DateTime.utc_now() |> DateTime.add(-days_ago, :day) |> DateTime.truncate(:second)

    {count, _} =
      from(t in PlayerToken,
        where: t.player_id == ^player.id and t.context == "reset_password"
      )
      |> Repo.update_all(set: [inserted_at: past])

    assert count > 0
  end
end
