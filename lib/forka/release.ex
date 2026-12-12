defmodule Forka.Release do
  @moduledoc """
  Tasks run by the production release before the server starts.

  Render's free plan has no pre-deploy command and no shell, so `bin/start`
  calls `setup/0` on every boot. Each step is safe to run more than once.
  """

  import Ecto.Query, only: [from: 2]

  alias Forka.Backoffice
  alias Forka.Backoffice.Admin
  alias Forka.Repo
  alias Forka.Words.Word

  @app :forka

  @doc "Migrates the database, seeds the words once and creates the first admin."
  @spec setup() :: :ok
  def setup do
    migrate()

    {:ok, _, _} =
      Ecto.Migrator.with_repo(Repo, fn _repo ->
        seed_words()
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
