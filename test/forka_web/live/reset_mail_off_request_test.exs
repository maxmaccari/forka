defmodule ForkaWeb.ResetMailOffRequestTest do
  # MAX-100: the forgot-password pages answer before the email provider does, so a known and
  # an unknown address take the same time (security.md S2). The provider here never answers
  # until released; an inline send would hold the page past the 5 s timeout.
  use ForkaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @moduletag timeout: 5_000

  setup do
    previous = Application.get_env(:forka, Forka.Mailer)

    Application.put_env(:forka, Forka.Mailer,
      adapter: Forka.StallingMailAdapter,
      test_pid: self()
    )

    on_exit(fn -> Application.put_env(:forka, Forka.Mailer, previous) end)
  end

  test "D-11: a known player email gets its answer while the provider is still stalled", %{
    conn: conn
  } do
    player = insert(:player)
    {:ok, lv, _html} = live(conn, ~p"/players/reset_password")

    assert {:error, {:redirect, %{to: "/"}}} =
             lv
             |> form("#reset_password_form", player: %{"email" => player.email})
             |> render_submit()

    assert_receive {:mail_stalled, sender, %Swoosh.Email{to: [{_name, address}]}}, 1_000
    assert address == player.email
    refute sender == lv.pid

    send(sender, :release)
  end

  test "EDGE-01: an unknown player email gets the same answer and starts no email", %{
    conn: conn
  } do
    {:ok, lv, _html} = live(conn, ~p"/players/reset_password")

    assert {:error, {:redirect, %{to: "/"}}} =
             lv
             |> form("#reset_password_form", player: %{"email" => "nobody@example.com"})
             |> render_submit()

    refute_receive {:mail_stalled, _sender, _email}
  end

  test "D-11: a known admin email gets its answer while the provider is still stalled", %{
    conn: conn
  } do
    admin = insert(:admin)
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password")

    assert {:error, {:redirect, %{to: "/admin/log_in"}}} =
             lv
             |> form("#reset_password_form", admin: %{"email" => admin.email})
             |> render_submit()

    assert_receive {:mail_stalled, sender, %Swoosh.Email{to: [{_name, address}]}}, 1_000
    assert address == admin.email
    refute sender == lv.pid

    send(sender, :release)
  end
end
