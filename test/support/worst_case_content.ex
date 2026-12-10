defmodule Forka.WorstCaseContent do
  @moduledoc """
  Forka's worst-case valid content for layout checks (see
  `ForkaWeb.E2E.NoSideScroll`): the longest text each field accepts, so a screen
  that fits it fits every real player's data.

  Limits come from the schemas: room name max 60 (`Forka.Games.Schemas.Game`),
  username max 20 (`Forka.Players.Player`). A category name has no length rule, so
  `longest_category/0` is the longest one a player has met on a phone.
  """

  import ExUnit.Assertions
  import Forka.Factory

  alias Forka.Games
  alias Forka.Scope

  @room_name_max 60
  @username_max 20
  @filler_words ~w(vento nuvem céu mar sol lua rio fogo terra chuva ar pedra)

  @doc "A room name at the maximum length (60), one unbreakable word, with the widest letter."
  @spec long_room_name() :: String.t()
  def long_room_name, do: String.duplicate("W", @room_name_max)

  @doc """
  A username at the maximum length (20), widest letter. Pass an index `0..9` for
  distinct names in the same room.
  """
  @spec long_username(0..9) :: String.t()
  def long_username(index \\ 0),
    do: String.duplicate("W", @username_max - 1) <> Integer.to_string(index)

  @doc "A long category name made of several words, as the admin may enter."
  @spec longest_category() :: String.t()
  def longest_category, do: "Ciências da Computação e Engenharia de Software"

  @doc "A fixed word of 10 letters."
  @spec word_10() :: String.t()
  def word_10, do: "computação"

  @doc "A fixed word of 11 letters."
  @spec word_11() :: String.t()
  def word_11, do: "programação"

  @doc "A long hint whose first word (46 letters) has no break point."
  @spec long_hint() :: String.t()
  def long_hint,
    do: "Pneumoultramicroscopicossilicovulcanoconiótico é a palavra mais longa do português"

  @doc "Asserts the page is rendered in the pt-BR interface (the player default)."
  @spec assert_pt_br(term()) :: term()
  def assert_pt_br(session) do
    PhoenixTest.Playwright.evaluate(
      session,
      "() => document.documentElement.lang",
      [is_function: true],
      fn lang -> assert lang == "pt-BR", "expected the pt-BR interface, got #{inspect(lang)}" end
    )
  end

  @doc """
  Creates a room in the lobby with worst-case content: a 60-character room name,
  the longest category, and `players` players (2 to 6) with 20-character
  usernames. The owner is the first player; `word` is the first word of the Match.
  Fixes the draw so players keep this order and `word` comes first.
  `opts[:hints]` maps a word to its hint (`nil` for none); other words get "Dica secreta".
  """
  @spec stage_lobby(String.t(), 2..6, keyword()) :: %{
          game: struct(),
          owner: struct(),
          guests: [struct()]
        }
  def stage_lobby(word, players \\ 2, opts \\ []) do
    hints = Keyword.get(opts, :hints, %{})
    [owner | guests] = for i <- 0..(players - 1), do: insert(:player, username: long_username(i))
    cat = insert(:category, name: longest_category(), language: "pt")
    words = [word | Enum.take(@filler_words, players * 2 - 1)]

    for text <- words,
        do: insert(:word, text: text, category: cat, hint: Map.get(hints, text, "Dica secreta"))

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: long_room_name(),
        max_players: players,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    for guest <- guests, do: {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    Forka.TestHelpers.fix_match_draw(
      player_order: Enum.map([owner | guests], & &1.id),
      word_order: words
    )

    %{game: game, owner: owner, guests: guests}
  end

  @doc "Like `stage_lobby/3`, then the owner starts the Match (the draw has happened)."
  @spec stage_started_match(String.t(), 2..6, keyword()) :: %{
          game: struct(),
          owner: struct(),
          guests: [struct()]
        }
  def stage_started_match(word, players \\ 2, opts \\ []) do
    %{game: game, owner: owner} = staged = stage_lobby(word, players, opts)
    :ok = Games.start_game(Scope.for_player(owner), game.id)
    staged
  end
end
