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

  defp failure_message(:not_configured),
    do: "Email not sent: no email provider is configured (set RESEND_API_KEY and MAIL_FROM)."

  defp failure_message({status, _body}) when is_integer(status),
    do: "Email not sent: the email provider answered with status #{status}."

  defp failure_message(_reason), do: "Email not sent: the email could not reach the provider."
end
