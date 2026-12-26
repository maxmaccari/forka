defmodule Forka.Repo.Migrations.DropBaseWordIdFromGameWords do
  use Ecto.Migration

  # Nothing reads this column, and dropped values cannot be brought back. So the migration
  # refuses to run while any row has one: the boot stops, the data stays, and Render keeps
  # the running version (MAX-111). Rollback restores the column empty, with
  # on_delete: :restrict to follow the cross-context foreign key rule.
  def up do
    refuse_while_used(repo().query!("SELECT count(base_word_id) FROM game_words").rows)

    # PostgreSQL drops the column's index and foreign key with it.
    alter table(:game_words) do
      remove :base_word_id
    end
  end

  def down do
    alter table(:game_words) do
      add :base_word_id, references(:words, type: :binary_id, on_delete: :restrict)
    end

    create index(:game_words, [:base_word_id])
  end

  defp refuse_while_used([[0]]), do: :ok

  defp refuse_while_used([[count]]) do
    raise "#{count} game_words row(s) have a base_word_id; nothing was dropped. " <>
            "Ask the owner what to do with them (MAX-111)."
  end
end
