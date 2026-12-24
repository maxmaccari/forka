defmodule Forka.Words.ImportReport do
  @moduledoc """
  What a word import will do (`Forka.Words.preview_import/2`) or did
  (`Forka.Words.import_file/3`): the rows counted, in total and by category and language, and
  every row left out with its lines and reason.
  """

  alias Forka.Words.ImportFile

  defstruct new: 0, duplicate: 0, invalid: 0, groups: [], left_out: []

  @typedoc "`total` counts the category's words that can be drawn, with the new ones."
  @type group :: %{
          category: String.t(),
          language: String.t(),
          new: non_neg_integer(),
          duplicate: non_neg_integer(),
          invalid: non_neg_integer(),
          total: non_neg_integer(),
          new_category?: boolean()
        }

  @type left_out :: %{
          line: pos_integer(),
          last_line: pos_integer(),
          raw: String.t(),
          language: String.t(),
          reason: :duplicate | ImportFile.row_error()
        }

  @type t :: %__MODULE__{
          new: non_neg_integer(),
          duplicate: non_neg_integer(),
          invalid: non_neg_integer(),
          groups: [group()],
          left_out: [left_out()]
        }

  @doc """
  Builds the report from each row with its outcome, in the file's order. `stored` maps the key
  (`key_fun`) of every category that already exists to its name and word count.
  """
  @spec new(
          [{:new | :duplicate | ImportFile.row_error(), ImportFile.row()}],
          %{optional(key) => {String.t(), non_neg_integer()}},
          (map() -> key)
        ) :: t()
        when key: term()
  def new(judged, stored, key_fun) do
    counts = count(judged)

    groups =
      judged
      |> Enum.group_by(fn {_outcome, row} -> key_fun.(row.category) end)
      |> Enum.map(fn {key, rows} -> group(rows, stored[key]) end)
      |> Enum.sort_by(&{-&1.new, &1.category, &1.language})

    left_out =
      for {outcome, row} <- judged, outcome != :new do
        row
        |> Map.take([:line, :last_line, :raw])
        |> Map.merge(%{language: row.category.language, reason: outcome})
      end

    struct!(__MODULE__, Map.merge(counts, %{groups: groups, left_out: left_out}))
  end

  defp group([{_outcome, %{category: category}} | _] = rows, stored) do
    {name, stored_words} = stored || {category.name, 0}
    counts = count(rows)

    Map.merge(counts, %{
      category: name,
      language: category.language,
      total: stored_words + counts.new,
      new_category?: is_nil(stored) and counts.new > 0
    })
  end

  defp count(judged) do
    Enum.reduce(judged, %{new: 0, duplicate: 0, invalid: 0}, fn
      {outcome, _row}, counts when outcome in [:new, :duplicate] ->
        Map.update!(counts, outcome, &(&1 + 1))

      {_error, _row}, counts ->
        Map.update!(counts, :invalid, &(&1 + 1))
    end)
  end
end
