defmodule Forka.Mailer.NotConfigured do
  @moduledoc """
  Swoosh adapter for a production without RESEND_API_KEY or MAIL_FROM (MAX-100, D-2).

  It sends nothing and returns `{:error, :not_configured}`, so the app boots and every
  page keeps working; `Forka.Mailer.deliver_or_warn/1` logs one warning without the
  recipient, subject, body or link.
  """
  use Swoosh.Adapter

  @impl true
  @spec deliver(Swoosh.Email.t(), keyword()) :: {:error, :not_configured}
  def deliver(%Swoosh.Email{}, _config), do: {:error, :not_configured}
end
