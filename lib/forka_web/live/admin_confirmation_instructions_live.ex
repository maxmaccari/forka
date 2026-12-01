defmodule ForkaWeb.AdminConfirmationInstructionsLive do
  use ForkaWeb, :live_view

  alias Forka.Backoffice

  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-sm">
      <.header class="text-center">
        No confirmation instructions received?
        <:subtitle>We'll send a new confirmation link to your inbox</:subtitle>
      </.header>

      <.simple_form
        for={@form}
        id="resend_confirmation_form"
        action={~p"/admin/confirm"}
        method="post"
        phx-submit={@live_form_ready? && "send_instructions"}
      >
        <.input field={@form[:email]} type="email" placeholder="Email" required />
        <:actions>
          <.button phx-disable-with="Sending..." class="w-full">
            Resend confirmation instructions
          </.button>
        </:actions>
      </.simple_form>

      <p class="text-center mt-4">
        <.link href={~p"/admin/log_in"}>Log in</.link>
      </p>
    </div>
    """
  end

  def mount(_params, _session, socket) do
    {:ok, assign(socket, form: to_form(%{}, as: "admin"), live_form_ready?: connected?(socket))}
  end

  def handle_event("send_instructions", %{"admin" => %{"email" => email}}, socket) do
    if admin = Backoffice.get_admin_by_email(email) do
      Backoffice.deliver_admin_confirmation_instructions(
        admin,
        &url(~p"/admin/confirm/#{&1}")
      )
    end

    info =
      "If your email is in our system and it has not been confirmed yet, you will receive an email with instructions shortly."

    {:noreply,
     socket
     |> put_flash(:info, info)
     |> redirect(to: ~p"/")}
  end
end
