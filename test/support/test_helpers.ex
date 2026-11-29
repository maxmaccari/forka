defmodule Forka.TestHelpers do
  @moduledoc """
  This module defines test helpers.
  """
  alias Forka.Games

  import ExUnit.Assertions

  def extract_token_from_email(fun) do
    {:ok, captured_email} = fun.(&"[TOKEN]#{&1}[TOKEN]")
    [_, token | _] = String.split(captured_email.text_body, "[TOKEN]")
    token
  end

  def build_games_player(username) do
    %Games.Schemas.Player{
      id: UUID.uuid4(),
      username: username
    }
  end

  # Helper function to assert on the last events from the current tick
  def assert_last_events(game, expected_events) do
    current_tick = game.tick

    # Get events from the current tick
    current_tick_events =
      game.events
      |> Enum.filter(fn event -> event.tick == current_tick end)
      |> Enum.map(fn event -> Map.take(event, [:type, :payload]) end)

    # Assert that the expected events match the actual events
    assert Enum.count(current_tick_events) == Enum.count(expected_events)

    Enum.zip(current_tick_events, expected_events)
    |> Enum.all?(fn {actual, expected} ->
      Enum.all?(expected, fn {key, value} ->
        Map.get(actual, key) == value
      end)
    end)
  end

  # Helper function to clear the message inbox
  def flush_messages do
    receive do
      _ -> flush_messages()
    after
      0 -> :ok
    end
  end

  @doc """
  Fixes seat order and/or word ordering for `Games.start_game/2` in `async: false` tests
  and clears the override on test exit. Insert the exact pool size the match needs so
  every word is sampled before `:order_words` sorts them.
  """
  def fix_match_draw(opts) when is_list(opts) do
    draw =
      []
      |> maybe_put_shuffler(Keyword.get(opts, :player_order))
      |> maybe_put_word_order(Keyword.get(opts, :word_order))

    Application.put_env(:forka, :match_draw, draw)
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:forka, :match_draw) end)
    :ok
  end

  defp maybe_put_shuffler(draw, nil), do: draw

  defp maybe_put_shuffler(draw, ordered_ids) when is_list(ordered_ids) do
    Keyword.put(draw, :shuffle_players, fn _ids -> ordered_ids end)
  end

  defp maybe_put_word_order(draw, nil), do: draw

  defp maybe_put_word_order(draw, preferred_texts) when is_list(preferred_texts) do
    rank =
      preferred_texts
      |> Enum.map(&Forka.WordText.normalize_text/1)
      |> Enum.with_index()
      |> Map.new()

    order_fn = fn words ->
      Enum.sort_by(words, fn word ->
        key = Forka.WordText.normalize_text(word.text)
        {Map.get(rank, key, map_size(rank)), key}
      end)
    end

    Keyword.put(draw, :order_words, order_fn)
  end
end
