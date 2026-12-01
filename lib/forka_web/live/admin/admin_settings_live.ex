defmodule ForkaWeb.Admin.AdminSettingsLive do
  use ForkaWeb, :live_view

  import ForkaWeb.AdminComponents

  alias Forka.Backoffice

  def render(assigns) do
    ~H"""
    <div class="bg-base-100 px-6 py-4">
      <.admin_header>
        Account Settings
        <:subtitle>
          Manage your account email address and password settings
        </:subtitle>
      </.admin_header>

      <div class="space-y-12 divide-y">
        <div>
          <.admin_simple_form
            for={@email_form}
            id="email_form"
            action={~p"/admin/settings"}
            method="post"
            phx-submit={@live_form_ready? && "update_email"}
            phx-change={@live_form_ready? && "validate_email"}
          >
            <.admin_input field={@email_form[:email]} type="email" label="Email" required />
            <.admin_input
              field={@email_form[:current_password]}
              name="current_password"
              id="current_password_for_email"
              type="password"
              label="Current password"
              value={@email_form_current_password}
              required
            />
            <:actions>
              <.admin_button class="btn-sm btn-outline btn-primary" phx-disable-with="Changing...">
                Change Email
              </.admin_button>
            </:actions>
          </.admin_simple_form>
        </div>
        <div>
          <.admin_simple_form
            for={@password_form}
            id="password_form"
            action={~p"/admin/log_in?_action=password_updated"}
            method="post"
            phx-change="validate_password"
            phx-submit="update_password"
            phx-trigger-action={@trigger_submit}
          >
            <input
              name={@password_form[:email].name}
              type="hidden"
              id="hidden_admin_email"
              value={@current_email}
            />
            <.admin_input
              field={@password_form[:password]}
              type="password"
              label="New password"
              required
            />
            <.admin_input
              field={@password_form[:password_confirmation]}
              type="password"
              label="Confirm new password"
            />
            <.admin_input
              field={@password_form[:current_password]}
              name="current_password"
              type="password"
              label="Current password"
              id="current_password_for_password"
              value={@current_password}
              required
            />
            <:actions>
              <.admin_button class="btn-sm btn-outline btn-primary" phx-disable-with="Changing...">
                Change Password
              </.admin_button>
            </:actions>
          </.admin_simple_form>
        </div>
      </div>
    </div>
    """
  end

  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Backoffice.update_admin_email(socket.assigns.current_admin, token) do
        :ok ->
          put_flash(socket, :info, "Email changed successfully.")

        :error ->
          put_flash(socket, :error, "Email change link is invalid or it has expired.")
      end

    {:ok, push_navigate(socket, to: ~p"/admin/settings"), layout: {ForkaWeb.Layouts, :admin}}
  end

  def mount(_params, _session, socket) do
    admin = socket.assigns.current_admin
    email_changeset = Backoffice.change_admin_email(admin)
    password_changeset = Backoffice.change_admin_password(admin)

    socket =
      socket
      |> assign(:current_password, nil)
      |> assign(:email_form_current_password, nil)
      |> assign(:current_email, admin.email)
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)
      |> assign(:fluid?, false)
      |> assign(:live_form_ready?, connected?(socket))

    {:ok, socket, layout: {ForkaWeb.Layouts, :admin}}
  end

  def handle_event("validate_email", params, socket) do
    %{"current_password" => password, "admin" => admin_params} = params

    email_form =
      socket.assigns.current_admin
      |> Backoffice.change_admin_email(admin_params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form, email_form_current_password: password)}
  end

  def handle_event("update_email", params, socket) do
    %{"current_password" => password, "admin" => admin_params} = params
    admin = socket.assigns.current_admin

    case Backoffice.apply_admin_email(admin, password, admin_params) do
      {:ok, applied_admin} ->
        Backoffice.deliver_admin_update_email_instructions(
          applied_admin,
          admin.email,
          &url(~p"/admin/settings/confirm_email/#{&1}")
        )

        info = "A link to confirm your email change has been sent to the new address."
        {:noreply, socket |> put_flash(:info, info) |> assign(email_form_current_password: nil)}

      {:error, changeset} ->
        {:noreply, assign(socket, :email_form, to_form(Map.put(changeset, :action, :insert)))}
    end
  end

  def handle_event("validate_password", params, socket) do
    %{"current_password" => password, "admin" => admin_params} = params

    password_form =
      socket.assigns.current_admin
      |> Backoffice.change_admin_password(admin_params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form, current_password: password)}
  end

  def handle_event("update_password", params, socket) do
    %{"current_password" => password, "admin" => admin_params} = params
    admin = socket.assigns.current_admin

    case Backoffice.update_admin_password(admin, password, admin_params) do
      {:ok, admin} ->
        password_form =
          admin
          |> Backoffice.change_admin_password(admin_params)
          |> to_form()

        {:noreply, assign(socket, trigger_submit: true, password_form: password_form)}

      {:error, changeset} ->
        {:noreply, assign(socket, password_form: to_form(changeset))}
    end
  end
end
