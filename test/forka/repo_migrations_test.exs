defmodule Forka.RepoMigrationsTest do
  use Forka.DataCase, async: false

  alias Ecto.Migrator
  alias Forka.Repo

  @allow_null_email_version 20_261_214_174_134

  @tag sandbox: :auto
  test "allow_null_email_on_players migration is reversible" do
    migrations_path = Migrator.migrations_path(Repo)

    try do
      assert [@allow_null_email_version] =
               Migrator.run(Repo, migrations_path, :down, step: 1)

      assert_raise Postgrex.Error, ~r/null value in column "email"/, fn ->
        insert_null_email_player!()
      end

      assert [@allow_null_email_version] =
               Migrator.run(Repo, migrations_path, :up, step: 1)

      %{rows: [[id]]} = insert_null_email_player!()
      Repo.query!("DELETE FROM players WHERE id = $1", [id])
    after
      Migrator.run(Repo, migrations_path, :up, all: true)
    end
  end

  defp insert_null_email_player! do
    now = DateTime.utc_now(:second)
    id = Ecto.UUID.bingenerate()

    Repo.query!(
      "INSERT INTO players (id, email, username, hashed_password, inserted_at, updated_at) VALUES ($1, NULL, $2, $3, $4, $4) RETURNING id",
      [id, "mig_#{System.unique_integer([:positive])}", "hash", now]
    )
  end
end
