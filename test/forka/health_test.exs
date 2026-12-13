defmodule Forka.HealthTest do
  use Forka.DataCase, async: true

  alias Forka.Health

  test "database_up?/0 is true when the database answers" do
    assert Health.database_up?()
  end
end
