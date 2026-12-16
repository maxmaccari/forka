defmodule ForkaWeb.AdminForgotPasswordLive do
  use ForkaWeb, :live_view

  import ForkaWeb.AdminComponents

  alias Forka.Backoffice

  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-sm">
      <.admin_header class="text-center">
        Forgot your password?
        <:subtitle>We will send a link to choose a new one.</:subtitle>
      </.admin_header>

      <.admin_simple_form
        for={@form}
        id="reset_password_form"
        action={~p"/admin/reset_password"}
        method="post"
        phx-submit={@live_form_ready? && "send_email"}
      >
        <.admin_input
          field={@form[:email]}
          type="email"
          label="Email"
          class="min-h-11"
          autocomplete="email"
          required
        />
        <:actions>
          <.admin_button phx-disable-with="Sending..." class="min-h-11 w-full btn-outline btn-primary">
            Send reset link
          </.admin_button>
        </:actions>
      </.admin_simple_form>

      <p class="mt-6 text-center text-sm">
        <.link navigate={~p"/admin/log_in"} class="link inline-flex min-h-11 items-center px-2">
          Back to log in
        </.link>
      </p>
    </div>
    """
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Forgot password")
     |> assign(:live_form_ready?, connected?(socket))
     |> assign(:form, to_form(%{}, as: "admin"))}
  end

  def handle_event("send_email", %{"admin" => %{"email" => email}}, socket)
      when is_binary(email) do
    if admin = Backoffice.get_admin_by_email(email) do
      Backoffice.deliver_admin_reset_password_instructions(
        admin,
        &url(~p"/admin/reset_password/#{&1}")
      )
    end

    info =
      "If your email is in our system, you will receive a link to reset your password shortly."

    {:noreply,
     socket
     |> put_flash(:info, info)
     |> redirect(to: ~p"/admin/log_in")}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}
end
