defmodule ForkaWeb.HealthController do
  use ForkaWeb, :controller

  def show(conn, _params) do
    if Forka.Health.database_up?() do
      send_resp(conn, 200, "ok")
    else
      send_resp(conn, 503, "database unavailable")
    end
  end
end
