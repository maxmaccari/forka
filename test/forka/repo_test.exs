defmodule Forka.RepoTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  @url "postgresql://neon_user:s3cr3t@db.example.com/forka"

  # The options the Repo starts with, built the way Ecto builds them at boot.
  defp options(url) do
    {:ok, options} = Ecto.Repo.Supervisor.init_config(:runtime, Forka.Repo, :forka, url: url)
    options
  end

  for {value, mode} <- [{"prefer", :prefer}, {"require", :require}, {"disable", :disable}] do
    test "channel_binding=#{value} in the URL reaches Postgrex as #{inspect(mode)}" do
      url = @url <> "?sslmode=require&channel_binding=#{unquote(value)}"

      assert Keyword.get_values(options(url), :channel_binding) == [unquote(mode)]
    end
  end

  test "Postgrex takes the options from a Neon connection string" do
    # Nothing listens on port 1, so a refused connection means the options passed.
    url = "postgresql://u:p@localhost:1/forka?sslmode=require&channel_binding=require"

    assert {:error, %DBConnection.ConnectionError{}} =
             Postgrex.Protocol.connect([types: Postgrex.DefaultTypes] ++ options(url))
  end

  test "the last channel_binding wins, as in libpq" do
    url = @url <> "?channel_binding=disable&channel_binding=require"

    assert options(url)[:channel_binding] == :require
  end

  test "a URL without channel_binding leaves it unset" do
    options = options(@url <> "?pool_size=3&sslmode=require")

    refute Keyword.has_key?(options, :channel_binding)
    assert options[:pool_size] == 3
    assert options[:password] == "s3cr3t"
  end

  for value <- ["required", "REQUIRE", ""] do
    test "channel_binding=#{inspect(value)} fails without printing the URL or password" do
      url = @url <> "?channel_binding=#{unquote(value)}"

      error = assert_raise ArgumentError, fn -> options(url) end

      assert error.message ==
               "the database URL has an unknown channel_binding: use prefer, require or disable"
    end
  end

  property "channel_binding changes no other option" do
    check all password <- string(:printable, min_length: 1),
              pool_size <- integer(1..100) do
      url =
        "postgresql://neon_user:#{URI.encode_www_form(password)}@db.example.com:6543/forka" <>
          "?pool_size=#{pool_size}&sslmode=require"

      with_binding = options(url <> "&channel_binding=require")

      assert Enum.sort(Keyword.delete(with_binding, :channel_binding)) == Enum.sort(options(url))
    end
  end
end
