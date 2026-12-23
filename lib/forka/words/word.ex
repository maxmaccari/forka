defmodule Forka.Words.Word do
  @moduledoc "An entry in the game dictionary with a category and an optional hint."

  use Ecto.Schema
  import Ecto.Changeset

  alias Forka.Words.Category
  alias Forka.WordText

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "words" do
    field :text, :string
    field :hint, :string

    belongs_to :category, Category

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          text: String.t() | nil,
          hint: String.t() | nil,
          category_id: Ecto.UUID.t() | nil,
          category: Category.t() | Ecto.Association.NotLoaded.t(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @doc false
  @spec changeset(t(), map(), keyword()) :: Ecto.Changeset.t(t())
  def changeset(word, attrs, _metadata \\ []) do
    word
    |> word_changeset(attrs)
    |> validate_written_text()
    |> assoc_constraint(:category)
  end

  @doc false
  @spec admin_changeset(t(), map(), keyword()) :: Ecto.Changeset.t(t())
  def admin_changeset(word, attrs, _metadata) do
    word
    |> word_changeset(attrs)
    |> validate_text()
    |> validate_required([:category_id])
    |> foreign_key_constraint(:category_id)
  end

  defp word_changeset(word, attrs) do
    word
    |> cast(attrs, [:text, :hint, :category_id])
    |> validate_required([:text])
    |> unique_constraint([:text, :category_id])
  end

  # The category form sends every row back; one with no change is not written, so not checked.
  defp validate_written_text(%{changes: changes} = changeset) when changes == %{}, do: changeset
  defp validate_written_text(changeset), do: validate_text(changeset)

  defp validate_text(changeset) do
    case WordText.check_text(get_field(changeset, :text)) do
      {:ok, text} -> put_change(changeset, :text, text)
      # `validate_required/2` has already added this error.
      {:error, :blank} -> changeset
      {:error, rule} -> add_error(changeset, :text, WordText.rule_message(rule))
    end
  end

  @doc "Adds an error when the word is one of the `taken` keys (`WordText.normalize_text/1`)."
  @spec validate_not_taken(Ecto.Changeset.t(t()), MapSet.t(String.t())) :: Ecto.Changeset.t(t())
  def validate_not_taken(changeset, taken) do
    if MapSet.member?(taken, WordText.normalize_text(get_field(changeset, :text))),
      do: add_error(changeset, :text, WordText.rule_message(:duplicate)),
      else: changeset
  end
end
