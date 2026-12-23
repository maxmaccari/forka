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
  makes the catalog equal to the files (`Forka.Words.replace_words/1`), and raises, changing
  nothing, when the files break a rule. Anything else only seeds a database with no words.
  """
  @spec load_words(String.t() | nil) :: :seeded | :already_seeded | :replaced | :unchanged
  def load_words("true") do
    rows = Enum.flat_map(~w(pt en), &catalog_rows/1)

    case Words.replace_words(rows) do
      {:ok, result} ->
        Logger.info("PUBLISH_WORDS: catalog #{result}, #{length(rows)} words in the files")
        result

      {:error, left_out} ->
        raise "PUBLISH_WORDS: catalog not changed, the files break a rule: #{inspect(left_out)}"
    end
  end

  def load_words(_not_asked), do: seed_words()

  # The path is one of two files fixed inside the release, never user input.
  # sobelow_skip ["Traversal.FileModule"]
  defp catalog_rows(language) do
    @app
    |> Application.app_dir("priv/repo/seeds/words-#{language}.csv")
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
