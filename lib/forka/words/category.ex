defmodule Forka.Words.Category do
  @moduledoc "Groups dictionary words by name and language."

  use Ecto.Schema
  import Ecto.Changeset

  alias Forka.Words.Word
  alias Forka.WordText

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

  @doc """
  Checks that the category's words appear once in its language. `taken` holds the keys
  (`WordText.distinct_keys/1`) of the language's words in other categories.

  A new or edited row gets the error; a change of language names the other rows it breaks.
  """
  @spec validate_words_once(Ecto.Changeset.t(t()), MapSet.t(String.t())) ::
          Ecto.Changeset.t(t())
  def validate_words_once(changeset, taken) do
    rows = changeset |> get_assoc(:words) |> Enum.reject(&(&1.action in [:replace, :delete]))
    kept = for row <- rows, row.changes == %{}, do: get_field(row, :text)

    changeset
    |> validate_kept_words(kept, taken)
    |> validate_written_rows(MapSet.union(taken, WordText.distinct_keys(kept)))
  end

  defp validate_kept_words(changeset, kept, taken) do
    if changed?(changeset, :language) do
      case kept_clashes(kept, taken) do
        [] ->
          changeset

        clashes ->
          words = Enum.join(clashes, ", ")
          add_error(changeset, :language, "already has these words: %{words}", words: words)
      end
    else
      changeset
    end
  end

  defp kept_clashes(kept, taken) do
    {clashes, _seen} =
      Enum.reduce(kept, {[], taken}, fn text, {clashes, seen} ->
        keys = WordText.distinct_keys([text])

        if MapSet.disjoint?(seen, keys),
          do: {clashes, MapSet.union(seen, keys)},
          else: {[text | clashes], seen}
      end)

    Enum.reverse(clashes)
  end

  defp validate_written_rows(%{changes: %{words: rows} = changes} = changeset, taken) do
    {rows, _taken} = Enum.map_reduce(rows, taken, &validate_row/2)
    valid? = changeset.valid? and Enum.all?(rows, & &1.valid?)
    %{changeset | changes: %{changes | words: rows}, valid?: valid?}
  end

  defp validate_written_rows(changeset, _taken), do: changeset

  defp validate_row(%{action: action, changes: changes, valid?: valid?} = row, taken)
       when action in [:replace, :delete] or changes == %{} or not valid?,
       do: {row, taken}

  defp validate_row(row, taken) do
    keys = WordText.distinct_keys([get_field(row, :text)])
    {Word.validate_not_taken(row, taken), MapSet.union(taken, keys)}
  end
end
