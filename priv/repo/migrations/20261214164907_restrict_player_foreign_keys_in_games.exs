defmodule Forka.Repo.Migrations.RestrictPlayerForeignKeysInGames do
  use Ecto.Migration

  # Deleting a player is a soft delete (ADR 0003), so a players row Games still references
  # is never removed. These keys only restrict now (docs/architecture.md §7): a delete can
  # no longer clear a Room's owner, drop a Match seat or clear who closed a word. No row
  # changes; every reference keeps its value. Rollback restores the old actions.
  def change do
    alter table(:games) do
      modify :owner_id, references(:players, type: :binary_id, on_delete: :restrict),
        from: references(:players, type: :binary_id, on_delete: :nilify_all)
    end

    alter table(:game_players) do
      modify :player_id, references(:players, type: :binary_id, on_delete: :restrict),
        from: references(:players, type: :binary_id, on_delete: :delete_all)
    end

    alter table(:game_words) do
      modify :finished_by_id, references(:players, type: :binary_id, on_delete: :restrict),
        from: references(:players, type: :binary_id, on_delete: :nilify_all)
    end
  end
end
