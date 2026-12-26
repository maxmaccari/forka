defmodule Forka.RepoMigrationsTest do
  use Forka.DataCase, async: false

  alias Ecto.Migrator
  alias Forka.Games.Repository
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Word
  alias Forka.Repo

  @allow_null_email_version 20_261_214_174_134
  @drop_base_word_id_version 20_261_226_082_602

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

  @tag sandbox: :auto
  test "MAX-111: dropping base_word_id refuses while a row has a value, and is reversible" do
    migrations_path = Migrator.migrations_path(Repo)
    word = insert(:word)
    owner = insert(:player)
    snapshot = %GameWord{word: Word.new("sol", "Clima"), position: 0}
    game = insert(:game, owner: owner, status: :finished, game_words: [snapshot])
    raw_game_id = Ecto.UUID.dump!(game.id)
    raw_word_id = Ecto.UUID.dump!(word.id)

    try do
      reverted = Migrator.run(Repo, migrations_path, :down, to: @drop_base_word_id_version)
      assert @drop_base_word_id_version in reverted
      assert "game_words_base_word_id_index" in game_words_indexes()
      assert game_words_base_word_id_on_delete() == "r"

      Repo.query!("UPDATE game_words SET base_word_id = $1 WHERE game_id = $2", [
        raw_word_id,
        raw_game_id
      ])

      assert_raise RuntimeError, ~r/1 game_words row\(s\) have a base_word_id/, fn ->
        Migrator.run(Repo, migrations_path, :up, to: @drop_base_word_id_version)
      end

      # Refused: the value is still there, and the migration is still pending.
      assert %{rows: [[^raw_word_id]]} =
               Repo.query!("SELECT base_word_id FROM game_words WHERE game_id = $1", [raw_game_id])

      Repo.query!("UPDATE game_words SET base_word_id = NULL WHERE game_id = $1", [raw_game_id])

      assert [@drop_base_word_id_version] =
               Migrator.run(Repo, migrations_path, :up, to: @drop_base_word_id_version)

      refute "base_word_id" in game_words_columns()

      # The match still loads with its word.
      assert {:ok, state} = Repository.get_game_state(game.id)
      assert state.game_words[0].word.text == "sol"
    after
      Repo.delete!(game)
      # The word goes with its category.
      Repo.delete!(word.category)
      Repo.delete!(owner)
      Migrator.run(Repo, migrations_path, :up, all: true)
    end
  end

  test "MAX-111: game_words.finished_by_id has an index" do
    assert "game_words_finished_by_id_index" in game_words_indexes()
  end

  defp game_words_base_word_id_on_delete do
    %{rows: [[action]]} =
      Repo.query!("""
      SELECT confdeltype::text
      FROM pg_constraint
      WHERE conrelid = 'game_words'::regclass
        AND conname = 'game_words_base_word_id_fkey'
      """)

    action
  end

  defp game_words_columns do
    %{rows: rows} =
      Repo.query!(
        "SELECT column_name::text FROM information_schema.columns WHERE table_name = 'game_words'"
      )

    List.flatten(rows)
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
