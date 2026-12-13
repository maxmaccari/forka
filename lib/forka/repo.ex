defmodule Forka.Repo do
  use Ecto.Repo,
    otp_app: :forka,
    adapter: Ecto.Adapters.Postgres

  @channel_bindings %{"prefer" => :prefer, "require" => :require, "disable" => :disable}

  # Ecto copies the query parameters of the database URL into the options as strings,
  # and they win over the config. Postgrex only takes channel_binding as an atom, and
  # Neon's connection strings carry it, so it moves from the URL to the config here,
  # before Ecto reads the URL.
  @impl true
  def init(_context, config), do: {:ok, move_channel_binding(config)}

  defp move_channel_binding(config) do
    uri = URI.parse(config[:url] || "")
    params = String.split(uri.query || "", "&", trim: true)

    case Enum.split_with(params, &channel_binding?/1) do
      {[], _others} ->
        config

      {bindings, others} ->
        url = URI.to_string(%{uri | query: Enum.join(others, "&")})

        Keyword.merge(config, url: url, channel_binding: channel_binding!(List.last(bindings)))
    end
  end

  defp channel_binding?(param) do
    [key | _value] = String.split(param, "=", parts: 2)
    URI.decode_www_form(key) == "channel_binding"
  end

  # The message leaves out the URL and the value, so a password never reaches the logs.
  defp channel_binding!(param) do
    with [_key, value] <- String.split(param, "=", parts: 2),
         {:ok, mode} <- Map.fetch(@channel_bindings, value) do
      mode
    else
      _unknown ->
        raise ArgumentError,
              "the database URL has an unknown channel_binding: use prefer, require or disable"
    end
  end
end
