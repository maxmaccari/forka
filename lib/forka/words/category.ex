defmodule Forka.Words.Category do
  @moduledoc "Groups dictionary words by name and language."

  use Ecto.Schema
  import Ecto.Changeset

  alias Forka.Words.Word

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "categories" do
    field :name, :string
    field :language, :string, default: "en"

    field :words_order, {:array, :string}, virtual: true
    field :words_delete, {:array, :string}, virtual: true
    has_many :words, Word, on_replace: :delete, on_delete: :delete_all

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          name: String.t() | nil,
          language: String.t() | nil,
          words_order: [String.t()] | nil,
          words_delete: [String.t()] | nil,
          words: [Word.t()] | Ecto.Association.NotLoaded.t(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @doc false
  @spec changeset(t(), map(), keyword()) :: Ecto.Changeset.t(t())
  def changeset(category, attrs, _metadata \\ []) do
    category
    |> cast(attrs, [:name, :language])
    |> validate_required([:name])
    |> unique_constraint([:name, :language], name: :categories_lower_name_language_index)
    |> validate_length(:name,
      min: 2,
      count: :graphemes,
      message: "must have at least 2 characters"
    )
    |> validate_format(:language, ~r/^[a-z]{2}(-[A-Z]{2})?$/,
      message:
        "must be a valid ISO language code (two lowercase letters, optionally followed by a hyphen and two uppercase letters for region)"
    )
    |> cast_assoc(:words,
      sort_param: :words_order,
      drop_param: :words_delete,
      with: &Word.changeset/2
    )
  end
end
