defmodule Forka.Repo.Migrations.AddDeletedAtToPlayers do
  use Ecto.Migration

  # Deleting a player is a soft delete (ADR 0003): the row stays, so Rooms and Matches keep
  # the player's name. Existing rows stay active: the column starts NULL.
  def change do
    alter table(:players) do
      add :deleted_at, :utc_datetime
    end
  end
end
