defmodule Forka.Words.ImportFile do
  @moduledoc """
  Internal to `Forka.Words`; call the Context instead. Reads the CSV file of a word import:
  the file's own rules, and those of each row that need no other row and no database.

  One line is one row: a quoted field can't hold a line break.
  """

  alias Forka.Words.Category
  alias Forka.WordText

  @columns ~w(category language name hint)
  @languages ~w(pt en)
  @max_category 255
  @max_hint 120
  # Room for the longest category and clue. A longer word would not fit its database index, and
  # the CSV parser's time grows with the square of the line.
  @max_line_bytes 2_500
  # What a refused row shows of its own text.
  @max_raw 200

  @typedoc "Why the whole file is refused."
  @type file_error :: :not_utf8 | {:missing_columns, [String.t()]}

  @typedoc "What is wrong with a row by itself."
  @type row_error ::
          :line_long
          | :quotes
          | :extra_fields
          | :category_blank
          | :category_short
          | :category_long
          | :language
          | :hint_long
          | WordText.broken_rule()

  @type row :: %{
          line: pos_integer(),
          raw: String.t(),
          category: %{name: String.t(), language: String.t()},
          name: String.t(),
          hint: String.t() | nil,
          error: row_error() | nil
        }

  @doc "Reads the file's rows, each with its line number and the first thing wrong with it."
  @spec parse(binary()) :: {:ok, [row()]} | {:error, file_error()}
  def parse(content) when is_binary(content) do
    # Postgres can't store a NUL, which is valid UTF-8 and common in UTF-16 files.
    if String.valid?(content) and not String.contains?(content, <<0>>),
      do: content |> lines() |> parse_lines(),
      else: {:error, :not_utf8}
  end

  defp lines(content) do
    content
    |> String.replace_prefix("\uFEFF", "")
    |> String.normalize(:nfc)
    |> String.split(["\r\n", "\n", "\r"])
    |> Enum.with_index(1)
    |> Enum.reject(fn {text, _line} -> String.trim(text) == "" end)
  end

  defp parse_lines([]), do: {:error, {:missing_columns, @columns}}

  defp parse_lines([{header, _line} | lines]) do
    header = header |> fields() |> Enum.map(&String.downcase/1)

    case @columns -- header do
      [] -> {:ok, Enum.map(lines, &row(&1, header))}
      missing -> {:error, {:missing_columns, missing}}
    end
  end

  # A line that is too long or has an unclosed quote gives no fields.
  defp fields(text) when byte_size(text) > @max_line_bytes, do: []

  defp fields(text) do
    case Enum.to_list(CSV.decode([text], field_transform: &String.trim/1)) do
      [ok: fields] -> fields
      _error -> []
    end
  end

  defp row({raw, line}, header) do
    fields = fields(raw)
    [category, language, name, hint] = Enum.map(@columns, &field(fields, header, &1))

    row = %{
      line: line,
      raw: String.slice(raw, 0, @max_raw),
      category: %{name: category, language: String.downcase(language)},
      name: name,
      hint: if(hint != "", do: hint)
    }

    Map.put(row, :error, shape_error(raw, fields, header) || row_error(row))
  end

  defp field(fields, header, column),
    do: Enum.at(fields, Enum.find_index(header, &(&1 == column))) || ""

  defp shape_error(raw, _fields, _header) when byte_size(raw) > @max_line_bytes, do: :line_long
  defp shape_error(_raw, [], _header), do: :quotes

  defp shape_error(_raw, fields, header) do
    if fields |> Enum.drop(length(header)) |> Enum.any?(&(&1 != "")), do: :extra_fields
  end

  defp row_error(%{category: %{language: language}}) when language not in @languages,
    do: :language

  defp row_error(%{category: category, name: name, hint: hint}) do
    with nil <- category_error(category),
         {:ok, _text} <- WordText.check_text(name) do
      if hint && characters(hint) > @max_hint, do: :hint_long
    else
      {:error, rule} -> rule
      error -> error
    end
  end

  defp category_error(%{name: ""}), do: :category_blank

  defp category_error(%{name: name} = category) do
    cond do
      characters(name) > @max_category -> :category_long
      not Category.changeset(%Category{}, category).valid? -> :category_short
      true -> nil
    end
  end

  # Postgres counts code points, not what a person sees as one letter.
  defp characters(text), do: text |> String.codepoints() |> length()
end
