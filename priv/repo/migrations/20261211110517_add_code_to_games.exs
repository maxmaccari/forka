defmodule Forka.Repo.Migrations.AddCodeToGames do
  use Ecto.Migration

  # Every room, archived ones included, gets a short code it keeps while its row exists
  # (MAX-23). Existing rows get random codes from gen_random_uuid() bytes (core since
  # PostgreSQL 13), drawn again on a clash, before the column turns NOT NULL. The unique
  # index comes first so the clash check uses it; it allows the NULLs the backfill is
  # replacing. Released with the service stopped (see the MAX-23 plan, §9): down/0 is
  # only for a rollback before any player has seen a code; after that, fix forward.
  def up do
    # Fail fast instead of queueing behind a lock if anything still holds `games`.
    execute "SET LOCAL lock_timeout = '5s'"

    alter table(:games) do
      add :code, :string, size: 6
    end

    create unique_index(:games, [:code])

    execute """
    DO $$
    DECLARE
      alphabet CONSTANT text := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
      row_id uuid;
      bytes bytea;
      candidate text;
    BEGIN
      FOR row_id IN SELECT id FROM games WHERE code IS NULL LOOP
        LOOP
          bytes := decode(replace(gen_random_uuid()::text, '-', ''), 'hex');
          candidate := '';
          FOR i IN 0..5 LOOP
            candidate := candidate || substr(alphabet, (get_byte(bytes, i) % 32) + 1, 1);
          END LOOP;
          EXIT WHEN NOT EXISTS (SELECT 1 FROM games WHERE code = candidate);
        END LOOP;
        UPDATE games SET code = candidate WHERE id = row_id;
      END LOOP;
    END
    $$;
    """

    alter table(:games) do
      modify :code, :string, size: 6, null: false
    end

    create constraint(:games, :code_must_be_six_crockford_characters,
             check: "code ~ '^[0-9A-HJKMNP-TV-Z]{6}$'"
           )
  end

  def down do
    drop constraint(:games, :code_must_be_six_crockford_characters)
    drop index(:games, [:code])

    alter table(:games) do
      remove :code
    end
  end
end
