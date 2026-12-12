defmodule Forka.Repo.Migrations.AddGuestSeatsToGames do
  use Ecto.Migration

  def change do
    execute(
      "ALTER TABLE game_players ALTER COLUMN player_id DROP NOT NULL",
      "ALTER TABLE game_players ALTER COLUMN player_id SET NOT NULL"
    )

    alter table(:game_players) do
      add :guest_id, :binary_id
      add :guest_name, :string
      add :guest_browser_hash, :binary
    end

    create constraint(:game_players, :game_players_one_identity,
             check: """
             (player_id IS NOT NULL AND guest_id IS NULL AND guest_name IS NULL AND guest_browser_hash IS NULL)
             OR
             (player_id IS NULL AND guest_id IS NOT NULL AND guest_name IS NOT NULL
               AND guest_browser_hash IS NOT NULL AND octet_length(guest_browser_hash) = 32)
             """
           )

    create unique_index(:game_players, [:guest_id], where: "guest_id IS NOT NULL")

    create unique_index(:game_players, [:game_id, :guest_browser_hash],
             where: "guest_browser_hash IS NOT NULL"
           )

    alter table(:games), do: add(:owner_guest_id, :binary_id)

    create constraint(:games, :games_at_most_one_owner,
             check: "owner_id IS NULL OR owner_guest_id IS NULL"
           )

    alter table(:game_words), do: add(:finished_by_guest_id, :binary_id)

    create constraint(:game_words, :game_words_at_most_one_finisher,
             check: "finished_by_id IS NULL OR finished_by_guest_id IS NULL"
           )
  end
end
