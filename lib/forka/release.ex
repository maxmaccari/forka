defmodule Forka.Release do
  @moduledoc """
  Tasks run by the production release before the server starts.

  Render's free plan has no pre-deploy command and no shell, so `bin/start`
  calls `setup/0` on every boot. Each step is safe to run more than once.
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Forka.Backoffice
  alias Forka.Backoffice.Admin
  alias Forka.Repo
  alias Forka.Words
  alias Forka.Words.Word
  alias Forka.WordText

  @app :forka

  @doc "Migrates the database, loads the words (`load_words/1`) and creates the first admin."
  @spec setup() :: :ok
  def setup do
    migrate()

    {:ok, _, _} =
      Ecto.Migrator.with_repo(Repo, fn _repo ->
        load_words(System.get_env("PUBLISH_WORDS"))
        ensure_admin()
      end)

    :ok
  end

  @doc "Runs all pending migrations."
  @spec migrate() :: :ok
  def migrate do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(Repo, &Ecto.Migrator.run(&1, :up, all: true))
    :ok
  end

  @doc """
  Loads the words of `priv/repo/seeds/`. `publish` is the `PUBLISH_WORDS` variable: `"true"`
  makes the catalog equal to the files (`publish_sources/1`), and raises, changing nothing,
  when a file is empty, has a row from another language, or breaks a rule. Anything else only
  seeds a database with no words.
  """
  @spec load_words(String.t() | nil) :: :seeded | :already_seeded | :replaced | :unchanged
  def load_words("true") do
    ~w(pt en)
    |> Enum.map(fn language -> {catalog_file(language), language, catalog_rows(language)} end)
    |> publish_sources()
  end

  def load_words(_not_asked), do: seed_words()

  @doc """
  Validates each `{file, expected_language, rows}` catalog source and replaces the stored
  catalog atomically via `Forka.Words.replace_words/1`.

  Every source must be non-empty and contain only rows matching its expected language. Raises
  with the offending file names and reasons, leaving the catalog unchanged, on any error.
  """
  @spec publish_sources([{String.t(), String.t(), [map()]}]) :: :replaced | :unchanged
  def publish_sources(sources) when is_list(sources) do
    with [] <- source_errors(sources),
         rows = Enum.flat_map(sources, fn {_file, _language, file_rows} -> file_rows end),
         {:ok, result} <- Words.replace_words(rows) do
      Logger.info("PUBLISH_WORDS: catalog #{result}, #{length(rows)} words in the files")
      result
    else
      [_ | _] = errors ->
        raise format_publish_error(errors)

      {:error, errors} ->
        raise format_publish_error(tag_with_files(errors, sources))
    end
  end

  defp source_errors([]), do: [{"catalog", :empty_file}]

  defp source_errors(sources) do
    Enum.flat_map(sources, fn
      {file, _expected, []} -> [{file, :empty_file}]
      {file, expected, rows} -> source_row_errors(file, expected, rows)
    end)
  end

  defp source_row_errors(file, expected, rows) do
    Enum.flat_map(rows, fn row ->
      case row_value(row, "language", :language) do
        ^expected ->
          []

        actual ->
          [
            {file,
             {:wrong_language, expected, actual, row_value(row, "name", :name),
              row_value(row, "category", :category)}}
          ]
      end
    end)
  end

  defp tag_with_files(errors, sources) do
    files_by_language = Map.new(sources, fn {file, language, _rows} -> {language, file} end)

    Enum.map(errors, fn error ->
      {Map.get(files_by_language, error.language, "catalog"), error}
    end)
  end

  defp format_publish_error(errors) do
    details = Enum.map_join(errors, "; ", &format_source_error/1)
    "PUBLISH_WORDS: catalog not changed: #{details}"
  end

  defp format_source_error({file, :empty_file}), do: "#{file}: file is empty"

  defp format_source_error({file, {:wrong_language, expected, actual, name, category}}) do
    "#{file}: expected language #{inspect(expected)}, got #{inspect(actual)} " <>
      "for #{inspect(name)} (category #{inspect(category)})"
  end

  defp format_source_error({file, %{reason: :invalid_category} = err}) do
    "#{file}: invalid category #{inspect(err.category)} " <>
      "(language #{inspect(err.language)}) for #{inspect(err.name)}"
  end

  defp format_source_error({file, %{reason: :category_casing} = err}) do
    "#{file}: conflicting category spelling #{inspect(err.category)} " <>
      "(language #{inspect(err.language)}) for #{inspect(err.name)}"
  end

  defp format_source_error({file, %{reason: reason} = err}) do
    "#{file}: #{inspect(err.name)} (category #{inspect(err.category)}, " <>
      "language #{inspect(err.language)}): #{WordText.rule_message(reason)}"
  end

  defp row_value(row, string_key, atom_key) do
    case Map.fetch(row, string_key) do
      {:ok, value} -> value
      :error -> Map.get(row, atom_key)
    end
  end

  defp catalog_file(language), do: "words-#{language}.csv"

  # The path is one of two files fixed inside the release, never user input.
  # sobelow_skip ["Traversal.FileModule"]
  defp catalog_rows(language) do
    @app
    |> Application.app_dir("priv/repo/seeds/#{catalog_file(language)}")
    |> File.stream!()
    |> Stream.reject(&(String.trim(&1) == ""))
    |> CSV.decode!(headers: true)
    |> Enum.to_list()
  end

  # The path is fixed inside the release, never user input.
  # sobelow_skip ["RCE.CodeModule"]
  defp seed_words do
    if Repo.exists?(from(w in Word, select: 1)) do
      :already_seeded
    else
      @app |> Application.app_dir("priv/repo/seeds.exs") |> Code.eval_file()
      :seeded
    end
  end

  # Creates the admin from ADMIN_EMAIL and ADMIN_PASSWORD when it does not
  # exist yet. Remove both variables from Render after the first deploy.
  defp ensure_admin do
    with email when is_binary(email) and email != "" <- System.get_env("ADMIN_EMAIL"),
         password when is_binary(password) and password != "" <-
           System.get_env("ADMIN_PASSWORD"),
         nil <- Repo.get_by(Admin, email: email) do
      {:ok, _admin} = Backoffice.register_confirmed_admin(%{email: email, password: password})
      :created
    else
      _ -> :skipped
    end
  end

  defp load_app do
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
