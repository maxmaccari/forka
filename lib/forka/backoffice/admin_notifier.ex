defmodule Forka.Backoffice.AdminNotifier do
  @moduledoc """
  Sends the password-reset and email-change emails to admins, always in English
  (MAX-100), like the admin screens. The text is literal, so no locale applies.
  """
  import Swoosh.Email

  alias Forka.Backoffice.Admin
  alias Forka.Mailer

  @doc """
  Sends `admin` the link that lets them choose a new password. The link works for one day.
  The email leaves from a supervised process, so this returns before the provider answers.
  """
  @spec deliver_reset_password_instructions(Admin.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_reset_password_instructions(%Admin{} = admin, url) do
    deliver(
      admin.email,
      "Reset your Forka admin password",
      [
        "Hi #{admin.email},",
        "We got a request to reset the password of your Forka admin account. To choose a new password, open the link below:",
        url,
        "The link works for 24 hours and only once.",
        "If you did not ask for this, ignore this email: your password stays the same."
      ],
      &Mailer.deliver_later/1
    )
  end

  @doc """
  Sends the link that confirms `admin`'s new email address to that address. The link
  works for seven days.
  """
  @spec deliver_update_email_instructions(Admin.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_update_email_instructions(%Admin{} = admin, url) do
    deliver(
      admin.email,
      "Confirm your new Forka admin email",
      [
        "Hi #{admin.email},",
        "To use this address on your Forka admin account, open the link below:",
        url,
        "The link works for 7 days and only once.",
        "If you did not ask for this change, ignore this email: your account stays as it is."
      ],
      &Mailer.deliver_or_warn/1
    )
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
