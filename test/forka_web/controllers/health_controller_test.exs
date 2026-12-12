defmodule ForkaWeb.HealthControllerTest do
  use ForkaWeb.ConnCase, async: true

  test "GET /health answers ok when the database is up", %{conn: conn} do
    conn = get(conn, ~p"/health")

    assert response(conn, 200) == "ok"
  end
end
