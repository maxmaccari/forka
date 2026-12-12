defmodule Forka.Repo.Migrations.AddTurnSecondsToGames do
  use Ecto.Migration

  # Existing rooms get NULL (no limit), so no match in play at deploy starts timing out.
  def change do
    alter table(:games) do
      add :turn_seconds, :integer, null: true
    end

    create constraint(:games, :turn_seconds_must_be_a_listed_limit,
             check: "turn_seconds IS NULL OR turn_seconds IN (30, 60, 90)"
           )
  end
end
