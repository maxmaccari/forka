defmodule Forka.Players.Player do
  @moduledoc "A player account and its authentication fields."

  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "players" do
    field :email, :string
    field :username, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :current_password, :string, virtual: true, redact: true
    field :confirmed_at, :utc_datetime
    field :deleted_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          email: String.t() | nil,
          username: String.t() | nil,
          password: String.t() | nil,
          hashed_password: String.t() | nil,
          current_password: String.t() | nil,
          confirmed_at: DateTime.t() | nil,
          deleted_at: DateTime.t() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @doc """
  A player changeset for registration.

  It is important to validate the length of both email and password.
  Otherwise databases may truncate the email without warnings, which
  could lead to unpredictable or insecure behaviour. Long passwords may
  also be very expensive to hash for certain algorithms.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.

    * `:validate_email` - Validates the uniqueness of the email, in case
      you don't want to validate the uniqueness of the email (like when
      using this changeset for validations on a LiveView form before
      submitting the form), this option can be set to `false`.
      Defaults to `true`.
  """
  @spec registration_changeset(t(), map(), keyword()) :: Ecto.Changeset.t(t())
  def registration_changeset(player, attrs, opts \\ []) do
    player
    |> cast(attrs, [:email, :username, :password])
    |> validate_email(opts)
    |> validate_username(opts)
    |> validate_password(opts)
  end

  @tombstone_domain "@deleted.invalid"

  @doc """
  Marks the player deleted at `now` and frees their email for a new account: it becomes
  `deleted-<id>@deleted.invalid`. The username stays: it is the name the player leaves in
  Rooms and Matches, and its unique index keeps a new player from taking it (ADR 0003).
  """
  @spec delete_changeset(t(), DateTime.t()) :: Ecto.Changeset.t(t())
  def delete_changeset(%__MODULE__{id: id} = player, %DateTime{} = now) when is_binary(id) do
    player
    |> change(deleted_at: now, email: tombstone_email(id))
    |> unique_constraint(:email)
  end

  @doc "Returns the deterministic tombstone email used when soft-deleting `player_id`."
  @spec tombstone_email(Ecto.UUID.t()) :: String.t()
  def tombstone_email(player_id) when is_binary(player_id),
    do: "deleted-#{player_id}#{@tombstone_domain}"

  defp validate_email(changeset, opts) do
    changeset
    |> validate_required([:email])
    |> validate_format(:email, ~r/^[^\s]+@[^\s]+$/, message: "must have the @ sign and no spaces")
    |> validate_length(:email, max: 160, count: :graphemes)
    |> validate_reserved_email_domain()
    |> maybe_validate_unique_email(opts)
  end

  defp validate_reserved_email_domain(changeset) do
    validate_change(changeset, :email, fn :email, email ->
      if String.ends_with?(String.downcase(email), @tombstone_domain) do
        [email: "uses a reserved domain"]
      else
        []
      end
    end)
  end

  defp validate_username(changeset, opts) do
    changeset
    |> validate_required([:username])
    |> validate_length(:username, min: 3, max: 20)
    |> validate_format(:username, ~r/^[a-zA-Z0-9_]+$/,
      message: "only letters, numbers, and underscores allowed"
    )
    |> maybe_validate_unique_username(opts)
  end

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 72, count: :graphemes)
    # Examples of additional password validation:
    # |> validate_format(:password, ~r/[a-z]/, message: "at least one lower case character")
    # |> validate_format(:password, ~r/[A-Z]/, message: "at least one upper case character")
    # |> validate_format(:password, ~r/[!?@#$%^&*_0-9]/, message: "at least one digit or punctuation character")
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      # If using Bcrypt, then further validate it is at most 72 bytes long
      |> validate_length(:password, max: 72, count: :bytes)
      # Hashing could be done with `Ecto.Changeset.prepare_changes/2`, but that
      # would keep the database transaction open longer and hurt performance.
      |> put_change(:hashed_password, Bcrypt.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  defp maybe_validate_unique_email(changeset, opts) do
    if Keyword.get(opts, :validate_email, true) do
      changeset
      |> unsafe_validate_unique(:email, Forka.Repo)
      |> unique_constraint(:email)
    else
      changeset
    end
  end

  defp maybe_validate_unique_username(changeset, opts) do
    if Keyword.get(opts, :validate_username, true) do
      changeset
      |> unsafe_validate_unique(:username, Forka.Repo)
      |> unique_constraint(:username)
    else
      changeset
    end
  end

  @doc """
  A player changeset for changing the email.

  It requires the email to change otherwise an error is added.
  """
  @spec email_changeset(t(), map(), keyword()) :: Ecto.Changeset.t(t())
  def email_changeset(player, attrs, opts \\ []) do
    player
    |> cast(attrs, [:email])
    |> validate_email(opts)
    |> case do
      %{changes: %{email: _}} = changeset -> changeset
      %{} = changeset -> add_error(changeset, :email, "did not change")
    end
  end

  @doc """
  A player changeset for changing the password.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.
  """
  @spec password_changeset(t(), map(), keyword()) :: Ecto.Changeset.t(t())
  def password_changeset(player, attrs, opts \\ []) do
    player
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  @doc """
  Confirms the account by setting `confirmed_at`.
  """
  @spec confirm_changeset(t() | Ecto.Changeset.t(t())) :: Ecto.Changeset.t(t())
  def confirm_changeset(player) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    change(player, confirmed_at: now)
  end

  @doc """
  Verifies the password.

  If there is no player or the player doesn't have a password, we call
  `Bcrypt.no_user_verify/0` to avoid timing attacks.
  """
  @spec valid_password?(t() | nil, String.t() | nil) :: boolean()
  def valid_password?(%Forka.Players.Player{hashed_password: hashed_password}, password)
      when is_binary(hashed_password) and byte_size(password) > 0 do
    Bcrypt.verify_pass(password, hashed_password)
  end

  def valid_password?(_, _) do
    Bcrypt.no_user_verify()
    false
  end

  @doc """
  Validates the current password otherwise adds an error to the changeset.
  """
  @spec validate_current_password(Ecto.Changeset.t(t()), String.t()) :: Ecto.Changeset.t(t())
  def validate_current_password(changeset, password) do
    changeset = cast(changeset, %{current_password: password}, [:current_password])

    if valid_password?(changeset.data, password) do
      changeset
    else
      add_error(changeset, :current_password, "is not valid")
    end
  end
end
