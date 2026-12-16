defmodule Forka.Backoffice.AdminNotifier do
  @moduledoc "Delivers email change and password reset emails to admins."

  import Swoosh.Email

  alias Forka.Backoffice.Admin
  alias Forka.Mailer

  # Delivers the email using the application mailer.
  defp deliver(recipient, subject, body, deliver_fun) do
    email =
      new()
      |> to(recipient)
      |> from({"Forka", "contact@example.com"})
      |> subject(subject)
      |> text_body(body)

    deliver_fun.(email)
  end

  @doc """
  Deliver instructions to reset a admin password.
  The email leaves from a supervised process, so this returns before the provider answers.
  """
  @spec deliver_reset_password_instructions(Admin.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_reset_password_instructions(admin, url) do
    deliver(
      admin.email,
      "Reset password instructions",
      """

      ==============================

      Hi #{admin.email},

      You can reset your password by visiting the URL below:

      #{url}

      If you didn't request this change, please ignore this.

      ==============================
      """,
      &Mailer.deliver_later/1
    )
  end

  @doc """
  Deliver instructions to update a admin email.
  """
  @spec deliver_update_email_instructions(Admin.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_update_email_instructions(admin, url) do
    deliver(
      admin.email,
      "Update email instructions",
      """

      ==============================

      Hi #{admin.email},

      You can change your email by visiting the URL below:

      #{url}

      If you didn't request this change, please ignore this.

      ==============================
      """,
      &Mailer.deliver_or_warn/1
    )
  end
end
