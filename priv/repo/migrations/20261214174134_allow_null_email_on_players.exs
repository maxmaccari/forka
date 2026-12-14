defmodule Forka.Repo.Migrations.AllowNullEmailOnPlayers do
  use Ecto.Migration

  def change do
    execute(
      "ALTER TABLE players ALTER COLUMN email DROP NOT NULL",
      "ALTER TABLE players ALTER COLUMN email SET NOT NULL"
    )
  end
end
