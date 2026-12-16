defmodule ForkaWeb.AdminResetPasswordLive do
  use ForkaWeb, :live_view

  import ForkaWeb.AdminComponents

  alias Forka.Backoffice
  alias ForkaWeb.AdminAuth
  alias ForkaWeb.RedactedToken

  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-sm">
      <.admin_header class="text-center">
        Reset your password
      </.admin_header>

      <.admin_simple_form
        for={@form}
        id="reset_password_form"
        action={~p"/admin/reset_password"}
        method="post"
        phx-submit={@live_form_ready? && "reset_password"}
        phx-change={@live_form_ready? && "validate"}
      >
        <%!-- Only before the socket connects: no socket event ever carries the token. --%>
        <input
          :if={!@live_form_ready? && assigns[:token]}
          type="hidden"
          name="token"
          value={@token.value}
        />
        <.admin_input
          field={@form[:password]}
          type="password"
          label="New password"
          class="min-h-11"
          autocomplete="new-password"
          required
        />
        <.admin_input
          field={@form[:password_confirmation]}
          type="password"
          label="Confirm new password"
          class="min-h-11"
          autocomplete="new-password"
          required
        />
        <:actions>
          <.admin_button
            phx-disable-with="Resetting..."
            class="min-h-11 w-full btn-outline btn-primary"
          >
            Reset password
          </.admin_button>
        </:actions>
      </.admin_simple_form>
    </div>
    """
  end

  def mount(params, _session, socket) do
    socket =
      socket
      |> assign(page_title: "Reset password", live_form_ready?: connected?(socket))
      |> assign_admin_and_token(params)

    form_source =
      case socket.assigns do
        %{admin: admin} -> Backoffice.change_admin_password(admin)
        _ -> %{}
      end

    {:ok, assign(socket, :form, to_form(form_source, as: "admin")),
     temporary_assigns: [form: nil]}
  end

  # Do not log the admin in after the reset, so a leaked link alone never opens a session.
  def handle_event("reset_password", %{"admin" => admin_params}, socket)
      when is_map(admin_params) do
    case Backoffice.reset_admin_password(socket.assigns.token.value, admin_params) do
      {:ok, admin} ->
        :ok = AdminAuth.disconnect_admin(admin)

        {:noreply,
         socket
         |> put_flash(:info, "Password reset. Log in with your new password.")
         |> redirect(to: ~p"/admin/log_in")}

      {:error, :invalid_token} ->
        {:noreply, redirect_invalid_token(socket)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         assign(socket, :form, to_form(Map.put(changeset, :action, :insert), as: "admin"))}
    end
  end

  def handle_event("validate", %{"admin" => admin_params}, socket) when is_map(admin_params) do
    changeset = Backoffice.change_admin_password(socket.assigns.admin, admin_params)

    {:noreply,
     assign(socket, :form, to_form(Map.put(changeset, :action, :validate), as: "admin"))}
  end

  # A forged or malformed event is ignored, so it cannot crash the page (MAX-100).
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp assign_admin_and_token(socket, %{"token" => token}) do
    if admin = Backoffice.get_admin_by_reset_password_token(token) do
      # Redacted, so a crash report of this socket never prints the token (MAX-100).
      assign(socket, admin: admin, token: %RedactedToken{value: token})
    else
      redirect_invalid_token(socket)
    end
  end

  defp redirect_invalid_token(socket) do
    socket
    |> put_flash(:error, "This reset link no longer works. Ask for a new one below.")
    |> redirect(to: ~p"/admin/reset_password")
  end
end
