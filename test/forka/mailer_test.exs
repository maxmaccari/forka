defmodule Forka.MailerTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Swoosh.Email

  alias Forka.Mailer

  setup do
    previous = Application.get_env(:forka, Forka.Mailer)
    on_exit(fn -> Application.put_env(:forka, Forka.Mailer, previous) end)
  end

  defp reset_email do
    new()
    |> to("lia@example.com")
    |> from(Mailer.sender())
    |> subject("Redefina sua senha do Forka")
    |> text_body("https://forka.example/players/reset_password/SECRET-TOKEN-123")
  end

  defp assert_no_content(log) do
    refute log =~ "lia@example.com"
    refute log =~ "SECRET-TOKEN-123"
    refute log =~ "Redefina"
  end

  test "D-3: every email comes from Forka at the configured address" do
    assert Mailer.sender() == {"Forka", "contact@example.com"}
  end

  test "D-11: a delivered email is returned as it was sent" do
    email = reset_email()
    assert Mailer.deliver_or_warn(email) == {:ok, email}
    assert_received {:email, ^email}
  end

  test "D-2: with no provider configured, nothing is sent and the warning names no recipient, subject or link" do
    Application.put_env(:forka, Forka.Mailer, adapter: Forka.Mailer.NotConfigured)

    {result, log} = with_log([level: :warning], fn -> Mailer.deliver_or_warn(reset_email()) end)

    assert result == {:error, :not_configured}

    assert log =~
             "Email not sent: no email provider is configured (set RESEND_API_KEY and MAIL_FROM)."

    assert_no_content(log)
    refute_received {:email, _}
  end

  test "D-11: a provider error is logged by its status only" do
    reason = {422, %{"message" => "lia@example.com SECRET-TOKEN-123"}}
    Application.put_env(:forka, Forka.Mailer, adapter: Forka.FailingMailAdapter, reason: reason)

    {result, log} = with_log([level: :warning], fn -> Mailer.deliver_or_warn(reset_email()) end)

    assert result == {:error, reason}
    assert log =~ "Email not sent: the email provider answered with status 422."
    assert_no_content(log)
  end

  test "D-11: a provider that cannot be reached is logged without content" do
    Application.put_env(:forka, Forka.Mailer,
      adapter: Forka.FailingMailAdapter,
      reason: :econnrefused
    )

    {result, log} = with_log([level: :warning], fn -> Mailer.deliver_or_warn(reset_email()) end)

    assert result == {:error, :econnrefused}
    assert log =~ "Email not sent: the email could not reach the provider."
    assert_no_content(log)
  end

  test "D-11: deliver_later answers at once and the email leaves from another process" do
    Application.put_env(:forka, Forka.Mailer,
      adapter: Forka.StallingMailAdapter,
      test_pid: self()
    )

    email = reset_email()

    assert Mailer.deliver_later(email) == {:ok, email}
    assert_receive {:mail_stalled, sender, ^email}, 1_000
    refute sender == self()

    send(sender, :release)
  end

  test "D-11: with 50 emails already waiting, the next is dropped with a warning that names nothing" do
    Application.put_env(:forka, Forka.Mailer,
      adapter: Forka.StallingMailAdapter,
      test_pid: self()
    )

    senders =
      for _ <- 1..50 do
        {:ok, _email} = Mailer.deliver_later(reset_email())
        assert_receive {:mail_stalled, sender, _email}, 1_000
        sender
      end

    on_exit(fn -> Enum.each(senders, &send(&1, :release)) end)

    email = reset_email()
    {result, log} = with_log([level: :warning], fn -> Mailer.deliver_later(email) end)

    assert result == {:ok, email}
    assert log =~ "Email not sent: too many emails are waiting for the provider."
    assert_no_content(log)
    refute_receive {:mail_stalled, _sender, _email}
  end
end
