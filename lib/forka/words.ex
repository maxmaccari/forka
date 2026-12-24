defmodule Forka.Words do
  @moduledoc """
  The Words context.
  """

  import Ecto.Query, warn: false
  alias Forka.Repo

  alias Forka.Words.Category
  alias Forka.Words.Word
  alias Forka.WordText

  @typedoc "A word the loader left out: the row as it was given, and why."
  @type left_out :: %{
          name: String.t() | nil,
          category: String.t(),
          language: String.t(),
          reason: WordText.broken_rule() | :duplicate
        }

  @typedoc "A row rejected by `replace_words/1`, and why."
  @type replace_error :: %{
          name: term(),
          category: term(),
          language: term(),
          reason: WordText.broken_rule() | :duplicate | :invalid_category | :category_casing
        }

  @doc """
  Imports words from a list of maps.

  Each map should contain "category", "name" (word text), and optionally "hint".
  Keys can be provided as strings or atoms.
  A word goes to the category of its own language, which is created when missing.
  A word that breaks a rule (`WordText.check_text/1`) or that its language already has is
  left out and reported. One already stored in the same category is skipped, not reported.

  ## Examples

      iex> import_words([
      ...>   %{"category" => "Animal", "name" => "horse", "hint" => "Used as transportation", "language" => "en"}
      ...> ])
      {:ok, %{inserted: [%Word{}], left_out: []}}

      iex> import_words([
      ...>   %{category: "Animal", name: "cavalo", hint: "Usado como meio de transporte", language: "pt"}
      ...> ])
      {:ok, %{inserted: [%Word{}], left_out: []}}

  """
  @spec import_words([map()]) :: {:ok, %{inserted: [Word.t()], left_out: [left_out()]}}
  def import_words(words_data) when is_list(words_data) do
    rows = Enum.map(words_data, &import_row/1)
    {kept, left_out} = split_rows(rows, stored_words(Enum.map(rows, & &1.category.language)))
    category_ids = ensure_categories(kept)

    {_, words} =
      Repo.insert_all(Word, Enum.map(kept, &word_row(&1, category_ids)),
        on_conflict: :nothing,
        returning: true
      )

    {:ok, %{inserted: Repo.preload(words, :category), left_out: left_out}}
  end

  @doc """
  Replaces the whole catalog: afterwards it holds exactly the words and categories of
  `words_data` (rows as in `import_words/1`, with an explicit `language`), and nothing an admin
  added.

  A category with the same name and language keeps its id. A list the catalog already matches
  changes nothing. An empty list, or one with an invalid category, two spellings of one
  category name within a language, or a word `import_words/1` would leave out, is refused as
  a whole. It is one transaction: players read the old catalog or the new one.
  """
  @spec replace_words([map()]) :: {:ok, :replaced | :unchanged} | {:error, [replace_error()]}
  def replace_words(words_data) when is_list(words_data) do
    case words_data |> Enum.map(&replace_row/1) |> split_replace_rows() do
      {[_ | _] = rows, []} -> Repo.transact(fn -> {:ok, replace_catalog(rows)} end)
      {_rows, errors} -> {:error, errors}
    end
  end

  # The lock holds back other writers (an admin, a second boot); readers go on.
  defp replace_catalog(rows) do
    Repo.query!("LOCK TABLE categories, words IN SHARE ROW EXCLUSIVE MODE")
    if stored_catalog() == catalog(rows), do: :unchanged, else: write_catalog(rows)
  end

  defp write_catalog(rows) do
    Repo.delete_all(Word)
    delete_other_categories(rows)
    category_ids = ensure_categories(rows)
    Repo.insert_all(Word, Enum.map(rows, &word_row(&1, category_ids)))
    :replaced
  end

  defp delete_other_categories(rows) do
    kept = MapSet.new(rows, &{&1.category.language, &1.category.name})
    gone = for c <- list_categories(), {c.language, c.name} not in kept, do: c.id
    Repo.delete_all(from c in Category, where: c.id in ^gone)
  end

  # Both catalogs as sorted `{categories, words}` lists, so they compare with `==`.
  defp catalog(rows) do
    categories = for %{category: c} <- rows, uniq: true, do: {c.language, c.name}
    words = for %{category: c} = row <- rows, do: {c.language, c.name, row.text, row.hint}
    {Enum.sort(categories), Enum.sort(words)}
  end

  defp stored_catalog do
    query =
      from w in Word,
        join: c in assoc(w, :category),
        select: {c.language, c.name, w.text, w.hint}

    categories = for c <- list_categories(), do: {c.language, c.name}
    {Enum.sort(categories), Enum.sort(Repo.all(query))}
  end

  defp import_row(data) do
    %{
      name: data["name"] || data[:name],
      hint: data["hint"] || data[:hint],
      category: %{
        name: data["category"] || data[:category],
        language: data["language"] || data[:language] || "en"
      }
    }
  end

  defp replace_row(data) do
    %{
      name: row_value(data, "name", :name),
      hint: row_value(data, "hint", :hint),
      category: %{
        name: row_value(data, "category", :category),
        language: row_value(data, "language", :language)
      }
    }
  end

  defp row_value(data, string_key, atom_key) do
    case Map.fetch(data, string_key) do
      {:ok, value} -> value
      :error -> Map.get(data, atom_key)
    end
  end

  defp split_replace_rows(rows) do
    {kept, errors, _taken, _categories} =
      Enum.reduce(rows, {[], [], MapSet.new(), %{}}, &keep_or_reject_replace/2)

    {Enum.reverse(kept), Enum.reverse(errors)}
  end

  defp keep_or_reject_replace(row, {kept, errors, taken, categories}) do
    {categories, result} = validate_replace_row(row, taken, categories)

    case result do
      {:ok, row} -> {[row | kept], errors, MapSet.put(taken, word_key(row)), categories}
      {:error, reason} -> {kept, [left_out(row, reason) | errors], taken, categories}
    end
  end

  defp validate_replace_row(row, taken, categories) do
    with :ok <- validate_category(row.category),
         {categories, :ok} <- check_category_casing(row.category, categories) do
      {categories, judge_row(row, nil, taken)}
    else
      {:error, reason} -> {categories, {:error, reason}}
      {categories, {:error, reason}} -> {categories, {:error, reason}}
    end
  end

  defp validate_category(%{name: name, language: language})
       when is_binary(name) and is_binary(language) do
    if String.trim(language) != "" and
         Category.changeset(%Category{}, %{name: name, language: language}).valid?,
       do: :ok,
       else: {:error, :invalid_category}
  end

  defp validate_category(_category), do: {:error, :invalid_category}

  defp check_category_casing(category, categories) do
    key = category_key(category)

    case Map.fetch(categories, key) do
      :error -> {Map.put(categories, key, category.name), :ok}
      {:ok, existing} when existing == category.name -> {categories, :ok}
      {:ok, _existing} -> {categories, {:error, :category_casing}}
    end
  end

  # Decides each row in order, against the stored words and the rows kept before it.
  defp split_rows(rows, stored) do
    stored_keys = MapSet.new(stored, &{category_key(&1.category), &1.text})
    acc = {[], [], MapSet.new(stored, &word_key/1)}
    {kept, left_out, _taken} = Enum.reduce(rows, acc, &keep_or_leave(&1, &2, stored_keys))
    {Enum.reverse(kept), Enum.reverse(left_out)}
  end

  defp keep_or_leave(row, {kept, left_out, taken}, stored_keys) do
    case judge_row(row, stored_keys, taken) do
      {:ok, row} -> {[row | kept], left_out, MapSet.put(taken, word_key(row))}
      :stored -> {kept, left_out, taken}
      {:error, reason} -> {kept, [left_out(row, reason) | left_out], taken}
    end
  end

  defp judge_row(row, stored_keys, taken) do
    with {:ok, text} <- WordText.check_text(row.name) do
      row = Map.put(row, :text, text)

      cond do
        stored_keys != nil and MapSet.member?(stored_keys, {category_key(row.category), text}) ->
          :stored

        MapSet.member?(taken, word_key(row)) ->
          {:error, :duplicate}

        true ->
          {:ok, row}
      end
    end
  end

  defp left_out(%{name: name, category: category}, reason),
    do: %{name: name, category: category.name, language: category.language, reason: reason}

  defp category_key(%{name: name, language: language}),
    do: {String.downcase(language), String.downcase(name)}

  defp word_key(%{text: text, category: %{language: language}}),
    do: {String.downcase(language), WordText.normalize_text(text)}

  # The words of these languages that follow the rules, with their text cleaned.
  defp stored_words(languages) do
    query =
      from w in Word,
        join: c in assoc(w, :category),
        where: c.language in ^Enum.uniq(languages),
        preload: [category: c]

    for word <- Repo.all(query), {:ok, text} <- [WordText.check_text(word.text)] do
      %{word | text: text}
    end
  end

  # Inserts the missing categories and returns the id of every category by its key.
  defp ensure_categories(rows) do
    categories = rows |> Enum.map(& &1.category) |> Enum.uniq_by(&category_key/1)

    Repo.insert_all(Category, Enum.map(categories, &Map.merge(&1, new_row())),
      on_conflict: :nothing
    )

    Map.new(list_categories(), &{category_key(&1), &1.id})
  end

  defp word_row(%{text: text, hint: hint, category: category}, category_ids) do
    category_id = Map.fetch!(category_ids, category_key(category))
    Map.merge(new_row(), %{text: text, hint: hint, category_id: category_id})
  end

  defp new_row, do: %{id: Ecto.UUID.generate(), inserted_at: now(), updated_at: now()}

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  @doc "The admin word form's changeset, with the rule that a word appears once per language."
  @spec change_word(Word.t() | Ecto.Changeset.t(Word.t()), map(), keyword()) ::
          Ecto.Changeset.t(Word.t())
  def change_word(word, attrs, metadata \\ []) do
    changeset = Word.admin_changeset(word, attrs, metadata)

    with %{valid?: true} <- changeset,
         category_id = Ecto.Changeset.get_field(changeset, :category_id),
         %Category{language: language} <- Repo.get(Category, category_id) do
      taken = for w <- stored_words([language]), w.id != changeset.data.id, do: w.text
      Word.validate_not_taken(changeset, WordText.distinct_keys(taken))
    else
      _invalid_or_no_category -> changeset
    end
  end

  @doc "The admin category form's changeset; its rows follow the same rules as `change_word/3`."
  @spec change_category(Category.t() | Ecto.Changeset.t(Category.t()), map(), keyword()) ::
          Ecto.Changeset.t(Category.t())
  def change_category(category, attrs, metadata \\ []) do
    changeset = Category.changeset(category, attrs, metadata)
    language = Ecto.Changeset.get_field(changeset, :language)
    taken = for w <- stored_words([language]), w.category_id != changeset.data.id, do: w.text
    Category.validate_words_once(changeset, WordText.distinct_keys(taken))
  end

  @doc """
  Returns the list of categories.

  ## Examples

      iex> list_categories()
      [%Category{}, ...]

      iex> list_categories(language: "en")
      [%Category{language: "en"}, ...]
  """

  @spec list_categories(keyword()) :: [Category.t()]
  def list_categories(opts \\ []) do
    language = Keyword.get(opts, :language)

    case language do
      nil -> Repo.all(from c in Category, order_by: [asc: c.name])
      lang -> Repo.all(from c in Category, where: c.language == ^lang, order_by: [asc: c.name])
    end
  end

  @doc """
  Returns the subset of `ids` that exist as categories for the given `language`.

  Returns an empty list without querying the database when given an empty list.
  """
  @spec list_category_ids_for_language(String.t(), [Ecto.UUID.t()]) :: [Ecto.UUID.t()]
  def list_category_ids_for_language(_language, []), do: []

  def list_category_ids_for_language(language, ids)
      when is_binary(language) and is_list(ids) do
    ids = Enum.uniq(ids)

    Repo.all(
      from c in Category,
        where: c.language == ^language and c.id in ^ids,
        select: c.id
    )
  end

  @doc """
  Returns categories matching the given list of IDs, ordered alphabetically by name.

  Returns an empty list without querying the database when given an empty list.
  """
  @spec list_categories_by_ids([Ecto.UUID.t()]) :: [Category.t()]
  def list_categories_by_ids([]), do: []

  def list_categories_by_ids(ids) when is_list(ids) do
    ids = Enum.uniq(ids)

    Repo.all(
      from c in Category,
        where: c.id in ^ids,
        order_by: [asc: c.name]
    )
  end

  @doc """
  Counts distinct playable words matching the optional `:language` and `:category_ids` filters.

  Words that break a rule (`WordText.check_text/1`) are not counted, and the rest are
  deduplicated by `WordText.normalize_text/1` (case and accents folded).
  """
  @spec count_distinct_playable_words(keyword()) :: non_neg_integer()
  def count_distinct_playable_words(opts \\ []) when is_list(opts) do
    opts
    |> filtered_words_query()
    |> select([w, _c], w.text)
    |> Repo.all()
    |> WordText.distinct_keys()
    |> MapSet.size()
  end

  @doc """
  Samples up to `count` distinct playable dictionary entries matching the optional
  `:language` and `:category_ids` filters. Words that break a rule are never drawn.

  Returns fewer entries than `count` when the filtered pool has fewer distinct playable words.
  """
  @spec sample_distinct_playable_words(non_neg_integer(), keyword()) :: [
          %{
            text: String.t(),
            category: String.t(),
            hint: String.t() | nil,
            language: String.t()
          }
        ]
  def sample_distinct_playable_words(count, opts \\ [])

  def sample_distinct_playable_words(0, opts) when is_list(opts), do: []

  def sample_distinct_playable_words(count, opts)
      when is_integer(count) and count > 0 and is_list(opts) do
    opts
    |> filtered_words_query()
    |> select([w, c], %{
      text: w.text,
      category: c.name,
      hint: w.hint,
      language: c.language
    })
    |> Repo.all()
    |> Enum.filter(&match?({:ok, _text}, WordText.check_text(&1.text)))
    |> Enum.group_by(&WordText.normalize_text(&1.text))
    |> Map.values()
    |> Enum.take_random(count)
    |> Enum.map(&Enum.random/1)
  end

  defp filtered_words_query(opts) do
    language = Keyword.get(opts, :language)
    category_ids = Keyword.get(opts, :category_ids, [])

    query =
      from w in Word,
        join: c in assoc(w, :category)

    query =
      if is_binary(language) and String.trim(language) != "" do
        normalized_lang = language |> String.trim() |> String.downcase()
        from [w, c] in query, where: c.language == ^normalized_lang
      else
        query
      end

    if is_list(category_ids) and category_ids != [] do
      from [w, _c] in query, where: w.category_id in ^category_ids
    else
      query
    end
  end
end
