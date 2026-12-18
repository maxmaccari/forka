defmodule Forka.Backoffice do
  @moduledoc """
  The Backoffice context.
  """

  import Ecto.Query, warn: false
  alias Forka.Repo

  alias Forka.Backoffice.{Admin, AdminNotifier, AdminToken}

  # Ecto.Multi.new/0 embeds an empty MapSet that Dialyzer sees as a literal on OTP 29.
  @dialyzer {:no_opaque,
             [
               admin_email_multi: 3,
               update_admin_password: 3
             ]}

  ## Database getters

  @doc """
  Gets a admin by email.

  ## Examples

      iex> get_admin_by_email("foo@example.com")
      %Admin{}

      iex> get_admin_by_email("unknown@example.com")
      nil

  """
  @spec get_admin_by_email(String.t()) :: Admin.t() | nil
  def get_admin_by_email(email) when is_binary(email) do
    Repo.get_by(Admin, email: email)
  end

  @doc """
  Gets a admin by email and password.

  ## Examples

      iex> get_admin_by_email_and_password("foo@example.com", "correct_password")
      %Admin{}

      iex> get_admin_by_email_and_password("foo@example.com", "invalid_password")
      nil

  """
  @spec get_admin_by_email_and_password(String.t(), String.t()) :: Admin.t() | nil
  def get_admin_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    admin = Repo.get_by(Admin, email: email)
    if Admin.valid_password?(admin, password), do: admin
  end

  @doc """
  Gets a single admin.

  Raises `Ecto.NoResultsError` if the Admin does not exist.

  ## Examples

      iex> get_admin!(123)
      %Admin{}

      iex> get_admin!(456)
      ** (Ecto.NoResultsError)

  """
  @spec get_admin!(Ecto.UUID.t()) :: Admin.t()
  def get_admin!(id), do: Repo.get!(Admin, id)

  ## Admin registration

  @doc """
  Registers a admin.

  ## Examples

      iex> register_admin(%{field: value})
      {:ok, %Admin{}}

      iex> register_admin(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  @spec register_admin(map()) :: {:ok, Admin.t()} | {:error, Ecto.Changeset.t(Admin.t())}
  def register_admin(attrs) do
    %Admin{}
    |> Admin.registration_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Registers an admin whose email is already confirmed.

  For the first admin, created by the release from its environment.

  ## Examples

      iex> register_confirmed_admin(%{email: "admin@example.com", password: "a long password"})
      {:ok, %Admin{confirmed_at: %DateTime{}}}

      iex> register_confirmed_admin(%{email: "bad"})
      {:error, %Ecto.Changeset{}}

  """
  @spec register_confirmed_admin(map()) ::
          {:ok, Admin.t()} | {:error, Ecto.Changeset.t(Admin.t())}
  def register_confirmed_admin(attrs) do
    %Admin{}
    |> Admin.registration_changeset(attrs)
    |> Admin.confirm_changeset()
    |> Repo.insert()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking admin changes.

  ## Examples

      iex> change_admin_registration(admin)
      %Ecto.Changeset{data: %Admin{}}

  """
  @spec change_admin_registration(Admin.t(), map()) :: Ecto.Changeset.t(Admin.t())
  def change_admin_registration(%Admin{} = admin, attrs \\ %{}) do
    Admin.registration_changeset(admin, attrs, hash_password: false, validate_email: false)
  end

  ## Settings

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the admin email.

  ## Examples

      iex> change_admin_email(admin)
      %Ecto.Changeset{data: %Admin{}}

  """
  @spec change_admin_email(Admin.t(), map()) :: Ecto.Changeset.t(Admin.t())
  def change_admin_email(admin, attrs \\ %{}) do
    Admin.email_changeset(admin, attrs, validate_email: false)
  end

  @doc """
  Emulates that the email will change without actually changing
  it in the database.

  ## Examples

      iex> apply_admin_email(admin, "valid password", %{email: ...})
      {:ok, %Admin{}}

      iex> apply_admin_email(admin, "invalid password", %{email: ...})
      {:error, %Ecto.Changeset{}}

  """
  @spec apply_admin_email(Admin.t(), String.t(), map()) ::
          {:ok, Admin.t()} | {:error, Ecto.Changeset.t(Admin.t())}
  def apply_admin_email(admin, password, attrs) do
    admin
    |> Admin.email_changeset(attrs)
    |> Admin.validate_current_password(password)
    |> Ecto.Changeset.apply_action(:update)
  end

  @doc """
  Updates the admin email using the given token.

  If the token matches, the admin email is updated and the token is deleted.
  The confirmed_at date is also updated to the current time.
  """
  @spec update_admin_email(Admin.t(), String.t()) :: :ok | :error
  def update_admin_email(admin, token) do
    context = "change:#{admin.email}"

    with {:ok, query} <- AdminToken.verify_change_email_token_query(token, context),
         %AdminToken{sent_to: email} <- Repo.one(query),
         {:ok, _} <- Repo.transaction(admin_email_multi(admin, email, context)) do
      :ok
    else
      _ -> :error
    end
  end

  defp admin_email_multi(admin, email, context) do
    changeset =
      admin
      |> Admin.email_changeset(%{email: email})
      |> Admin.confirm_changeset()

    Ecto.Multi.new()
    |> Ecto.Multi.update(:admin, changeset)
    |> Ecto.Multi.delete_all(:tokens, AdminToken.by_admin_and_contexts_query(admin, [context]))
  end

  @doc ~S"""
  Delivers the update email instructions to the given admin.

  ## Examples

      iex> deliver_admin_update_email_instructions(admin, current_email, &url(~p"/admins/settings/confirm_email/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  @spec deliver_admin_update_email_instructions(Admin.t(), String.t(), (String.t() -> String.t())) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_admin_update_email_instructions(
        %Admin{} = admin,
        current_email,
        update_email_url_fun
      )
      when is_function(update_email_url_fun, 1) do
    {encoded_token, admin_token} = AdminToken.build_email_token(admin, "change:#{current_email}")

    Repo.insert!(admin_token)
    AdminNotifier.deliver_update_email_instructions(admin, update_email_url_fun.(encoded_token))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the admin password.

  ## Examples

      iex> change_admin_password(admin)
      %Ecto.Changeset{data: %Admin{}}

  """
  @spec change_admin_password(Admin.t(), map()) :: Ecto.Changeset.t(Admin.t())
  def change_admin_password(admin, attrs \\ %{}) do
    Admin.password_changeset(admin, attrs, hash_password: false)
  end

  @doc """
  Updates the admin password.

  ## Examples

      iex> update_admin_password(admin, "valid password", %{password: ...})
      {:ok, %Admin{}}

      iex> update_admin_password(admin, "invalid password", %{password: ...})
      {:error, %Ecto.Changeset{}}

  """
  @spec update_admin_password(Admin.t(), String.t(), map()) ::
          {:ok, Admin.t()} | {:error, Ecto.Changeset.t(Admin.t())}
  def update_admin_password(admin, password, attrs) do
    changeset =
      admin
      |> Admin.password_changeset(attrs)
      |> Admin.validate_current_password(password)

    Ecto.Multi.new()
    |> Ecto.Multi.update(:admin, changeset)
    |> Ecto.Multi.delete_all(:tokens, AdminToken.by_admin_and_contexts_query(admin, :all))
    |> Repo.transaction()
    |> case do
      {:ok, %{admin: admin}} -> {:ok, admin}
      {:error, :admin, changeset, _} -> {:error, changeset}
    end
  end

  ## Session

  @doc """
  Generates a session token.
  """
  @spec generate_admin_session_token(Admin.t()) :: binary()
  def generate_admin_session_token(admin) do
    {token, admin_token} = AdminToken.build_session_token(admin)
    Repo.insert!(admin_token)
    token
  end

  @doc """
  Gets the admin with the given signed token.
  """
  @spec get_admin_by_session_token(binary()) :: Admin.t() | nil
  def get_admin_by_session_token(token) do
    {:ok, query} = AdminToken.verify_session_token_query(token)
    Repo.one(query)
  end

  @doc """
  Deletes the signed token with the given context.
  """
  @spec delete_admin_session_token(binary()) :: :ok
  def delete_admin_session_token(token) do
    Repo.delete_all(AdminToken.by_token_and_context_query(token, "session"))
    :ok
  end

  ## Reset password

  @doc ~S"""
  Delivers the reset password email to the given admin.

  ## Examples

      iex> deliver_admin_reset_password_instructions(admin, &url(~p"/admins/reset_password/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  @spec deliver_admin_reset_password_instructions(Admin.t(), (String.t() -> String.t())) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_admin_reset_password_instructions(%Admin{} = admin, reset_password_url_fun)
      when is_function(reset_password_url_fun, 1) do
    {encoded_token, admin_token} = AdminToken.build_email_token(admin, "reset_password")
    Repo.insert!(admin_token)

    AdminNotifier.deliver_reset_password_instructions(
      admin,
      reset_password_url_fun.(encoded_token)
    )
  end

  @doc """
  Gets the admin by reset password token.

  ## Examples

      iex> get_admin_by_reset_password_token("validtoken")
      %Admin{}

      iex> get_admin_by_reset_password_token("invalidtoken")
      nil

  """
  @spec get_admin_by_reset_password_token(String.t()) :: Admin.t() | nil
  def get_admin_by_reset_password_token(token) do
    with {:ok, query} <- AdminToken.verify_email_token_query(token, "reset_password"),
         %Admin{} = admin <- Repo.one(query) do
      admin
    else
      _ -> nil
    end
  end

  @doc """
  Resets the admin password using the given reset token.

  Locks the admin row first, then re-runs token verification inside the same
  transaction as the password update, and deletes every token of the admin (sessions
  included). Returns `{:error, :invalid_token}` when the token is malformed, unknown,
  expired, already used, or invalidated by an email change.

  ## Examples

      iex> reset_admin_password(token, %{password: "new long password", password_confirmation: "new long password"})
      {:ok, %Admin{}}

      iex> reset_admin_password(token, %{password: "valid", password_confirmation: "not the same"})
      {:error, %Ecto.Changeset{}}

      iex> reset_admin_password("invalid", %{password: "new long password"})
      {:error, :invalid_token}

  """
  @spec reset_admin_password(String.t(), map()) ::
          {:ok, Admin.t()} | {:error, :invalid_token | Ecto.Changeset.t(Admin.t())}
  def reset_admin_password(token, attrs) when is_binary(token) and is_map(attrs) do
    case AdminToken.verify_email_token_query(token, "reset_password") do
      {:ok, discovery_query} ->
        Repo.transaction(fn -> reset_verified_admin_password(token, discovery_query, attrs) end)

      :error ->
        {:error, :invalid_token}
    end
  end

  defp reset_verified_admin_password(token, discovery_query, attrs) do
    # Lock the admin row first, then rebuild and run the verification query so expiry
    # and sent_to are evaluated after any lock wait.
    with %Admin{id: admin_id} <- Repo.one(discovery_query),
         %Admin{} = _locked_admin <- lock_admin_for_update(admin_id),
         {:ok, verified_query} <- AdminToken.verify_email_token_query(token, "reset_password"),
         %Admin{} = admin <- Repo.one(verified_query) do
      apply_admin_password_reset(admin, attrs)
    else
      _ -> Repo.rollback(:invalid_token)
    end
  end

  defp lock_admin_for_update(admin_id) do
    from(a in Admin, where: a.id == ^admin_id, lock: "FOR UPDATE")
    |> Repo.one()
  end

  defp apply_admin_password_reset(admin, attrs) do
    case admin |> Admin.password_changeset(attrs) |> Repo.update() do
      {:ok, updated_admin} ->
        Repo.delete_all(AdminToken.by_admin_and_contexts_query(updated_admin, :all))
        updated_admin

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end
end
