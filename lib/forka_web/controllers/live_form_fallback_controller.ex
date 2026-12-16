defmodule ForkaWeb.LiveFormFallbackController do
  @moduledoc """
  Handles native HTTP POST submissions from LiveView forms that hold passwords
  or e-mails when JavaScript is disabled or has not loaded yet.

  Never mutates account state or sends e-mails; responds with a localized error
  flash and a Post/Redirect/Get redirect back to the form's clean URL so typed
  values never enter the address bar or browser history.
  """

  use ForkaWeb, :controller

  # Both forgot-password and reset-password forms POST to `/players/reset_password`
  # so the reset token travels in the filtered request body rather than the logged path.
  def player_forgot_password(conn, %{"token" => token})
      when is_binary(token) and token != "" do
    fallback_redirect(conn, ~p"/players/reset_password/#{token}")
  end

  def player_forgot_password(conn, _params) do
    fallback_redirect(conn, ~p"/players/reset_password")
  end

  def player_settings(conn, _params) do
    fallback_redirect(conn, ~p"/players/settings")
  end

  # Both admin forgot-password and reset-password forms POST to `/admin/reset_password`
  # so the reset token travels in the filtered request body rather than the logged path.
  def admin_forgot_password(conn, %{"token" => token})
      when is_binary(token) and token != "" do
    fallback_redirect(conn, ~p"/admin/reset_password/#{token}")
  end

  def admin_forgot_password(conn, _params) do
    fallback_redirect(conn, ~p"/admin/reset_password")
  end

  def admin_settings(conn, _params) do
    fallback_redirect(conn, ~p"/admin/settings")
  end

  defp fallback_redirect(conn, destination) do
    conn
    |> put_flash(
      :error,
      gettext(
        "Action not completed. JavaScript is needed — enable it or wait for the page to load and try again."
      )
    )
    |> redirect(to: destination)
  end
end
