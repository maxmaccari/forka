defmodule ForkaWeb.NoConfirmationRoutesTest do
  use ExUnit.Case, async: true

  # MAX-100 (D-5): sign-up confirmation is gone, so no route resends or confirms it.
  for {verb, path} <- [
        {"GET", "/players/confirm"},
        {"GET", "/players/confirm/sometoken"},
        {"POST", "/players/confirm"},
        {"GET", "/admin/confirm"},
        {"GET", "/admin/confirm/sometoken"},
        {"POST", "/admin/confirm"}
      ] do
    test "AC-05: #{verb} #{path} is not routed" do
      assert Phoenix.Router.route_info(ForkaWeb.Router, unquote(verb), unquote(path), "localhost") ==
               :error
    end
  end
end
