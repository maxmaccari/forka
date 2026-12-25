defmodule ForkaWeb.SoundsTest do
  use ForkaWeb.ConnCase, async: true

  @files ~w(hit.mp3 miss.mp3 snap.mp3 win.mp3)

  defp folder, do: Application.app_dir(:forka, "priv/static/sounds")

  test "AC-07: LICENSE.txt gives the source and licence of every sound shipped" do
    shipped = folder() |> Path.join("*.mp3") |> Path.wildcard() |> Enum.map(&Path.basename/1)
    assert Enum.sort(shipped) == @files

    # file | original, pack and author | source URL | licence
    entry = ~r/^(\w+\.mp3) \| \S+\.ogg, .+ by Kenney \| https:\/\/\S+ \| CC0 1\.0$/m
    licence = File.read!(Path.join(folder(), "LICENSE.txt"))
    assert Regex.scan(entry, licence, capture: :all_but_first) == Enum.map(@files, &[&1])
  end

  for file <- @files do
    test "AC-02: #{file} is served as audio", %{conn: conn} do
      conn = get(conn, "/sounds/#{unquote(file)}")

      assert response(conn, 200) != ""
      assert get_resp_header(conn, "content-type") == ["audio/mpeg"]
    end
  end
end
