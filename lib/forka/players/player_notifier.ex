defmodule Forka.Players.PlayerNotifier do
  @moduledoc """
  Sends the password-reset and email-change emails to players, always in Brazilian
  Portuguese (MAX-100): the locale is set here and never taken from the calling process.
  """
  use Gettext, backend: Forka.Gettext

  import Swoosh.Email

  alias Forka.Mailer
  alias Forka.Players.Player

  @locale "pt_BR"

  @doc """
  Sends `player` the link that lets them choose a new password. The link works for one day.
  The email leaves from a supervised process, so this returns before the provider answers.
  """
  @spec deliver_reset_password_instructions(Player.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_reset_password_instructions(%Player{} = player, url) do
    Gettext.with_locale(Forka.Gettext, @locale, fn ->
      deliver(
        player.email,
        gettext("Reset your Forka password"),
        [
          gettext("Hi %{username},", username: player.username),
          gettext(
            "We got a request to reset the password of your Forka account. To choose a new password, open the link below:"
          ),
          url,
          gettext("The link works for 24 hours and only once."),
          gettext("If you did not ask for this, ignore this email: your password stays the same.")
        ],
        &Mailer.deliver_later/1
      )
    end)
  end

  @doc """
  Sends the link that confirms `player`'s new email address to that address. The link
  works for seven days.
  """
  @spec deliver_update_email_instructions(Player.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_update_email_instructions(%Player{} = player, url) do
    Gettext.with_locale(Forka.Gettext, @locale, fn ->
      deliver(
        player.email,
        gettext("Confirm your new email on Forka"),
        [
          gettext("Hi %{username},", username: player.username),
          gettext("To use this address on your Forka account, open the link below:"),
          url,
          gettext("The link works for 7 days and only once."),
          gettext(
            "If you did not ask for this change, ignore this email: your account stays as it is."
          )
        ],
        &Mailer.deliver_or_warn/1
      )
    end)
  end

  defp deliver(recipient, subject, paragraphs, deliver_fun) do
    new()
    |> to(recipient)
    |> from(Mailer.sender())
    |> subject(subject)
    |> text_body(Enum.join(paragraphs, "\n\n") <> "\n")
    |> deliver_fun.()
  end
end
