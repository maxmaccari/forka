defmodule Forka.RepoMigrationsTest do
  use Forka.DataCase, async: false

  alias Ecto.Migrator
  alias Forka.Repo

  @allow_null_email_version 20_261_214_174_134

  @tag sandbox: :auto
  test "allow_null_email_on_players migration is reversible" do
    migrations_path = Migrator.migrations_path(Repo)

    try do
      reverted = Migrator.run(Repo, migrations_path, :down, to: @allow_null_email_version)
      assert @allow_null_email_version in reverted

      assert_raise Postgrex.Error, ~r/null value in column "email"/, fn ->
        insert_null_email_player!()
      end

      assert [@allow_null_email_version] =
               Migrator.run(Repo, migrations_path, :up, to: @allow_null_email_version)

      %{rows: [[id]]} = insert_null_email_player!()
      Repo.query!("DELETE FROM players WHERE id = $1", [id])
    after
      Migrator.run(Repo, migrations_path, :up, all: true)
    end
  end

  test "MAX-111: game_words.finished_by_id has an index" do
    assert "game_words_finished_by_id_index" in game_words_indexes()
  end

  defp game_words_indexes do
    %{rows: rows} =
      Repo.query!("SELECT indexname::text FROM pg_indexes WHERE tablename = 'game_words'")

    List.flatten(rows)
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
