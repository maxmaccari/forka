defmodule Forka.Mailer do
  @moduledoc """
  Sends Forka's email through Swoosh.

  Production sends through Resend when RESEND_API_KEY and MAIL_FROM are set
  (`config/runtime.exs`), and through `Forka.Mailer.NotConfigured`, which sends
  nothing, when either is missing.
  """
  use Swoosh.Mailer, otp_app: :forka

  require Logger

  @doc "The sender of every email: the name Forka and the address in `config :forka, :mail_from`."
  @spec sender() :: {String.t(), String.t()}
  def sender, do: {"Forka", Application.fetch_env!(:forka, :mail_from)}

  @doc """
  Delivers `email` and returns it, or returns `{:error, reason}` after logging one
  warning that names neither the recipient nor any of the content, so a reset or
  email-change link never reaches the logs.
  """
  @spec deliver_or_warn(Swoosh.Email.t()) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_or_warn(%Swoosh.Email{} = email) do
    case deliver(email) do
      {:ok, _metadata} ->
        {:ok, email}

      {:error, reason} ->
        Logger.warning(failure_message(reason))
        {:error, reason}
    end
  end

  @doc """
  Hands `email` to a process under `Forka.MailTaskSupervisor` that delivers it with
  `deliver_or_warn/1`, and returns `{:ok, email}` at once, so the page answers before the
  provider does and a known address answers like an unknown one. Nothing is stored: an
  email lost to a restart is asked for again. With 50 emails already waiting, the email
  is dropped with one warning that names neither the recipient nor any of the content.
  """
  @spec deliver_later(Swoosh.Email.t()) :: {:ok, Swoosh.Email.t()}
  def deliver_later(%Swoosh.Email{} = email) do
    case Task.Supervisor.start_child(Forka.MailTaskSupervisor, fn -> deliver_or_warn(email) end) do
      {:ok, _pid} ->
        :ok

      {:error, :max_children} ->
        Logger.warning("Email not sent: too many emails are waiting for the provider.")
    end

    {:ok, email}
  end

  defp failure_message(:not_configured),
    do: "Email not sent: no email provider is configured (set RESEND_API_KEY and MAIL_FROM)."

  defp failure_message({status, _body}) when is_integer(status),
    do: "Email not sent: the email provider answered with status #{status}."

  defp failure_message(_reason), do: "Email not sent: the email could not reach the provider."
end
