defmodule Forka.Repo.Migrations.AddTurnDeadlineAtToGames do
  use Ecto.Migration

  def change do
    alter table(:games) do
      add :turn_deadline_at, :utc_datetime
    end
  end
end
