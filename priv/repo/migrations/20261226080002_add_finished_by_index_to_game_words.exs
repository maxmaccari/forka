defmodule Forka.Repo.Migrations.AddFinishedByIndexToGameWords do
  use Ecto.Migration

  def change do
    create index(:game_words, [:finished_by_id])
  end
end
