defmodule Forka.Games.GameSummary do
  @moduledoc """
  This module provides a summary representation of a game state, containing only non-sensitive information
  that can be safely shared with players.

  Each GameSummary has:
  - A map of players in the game
  - The ID of the current player's turn
  - List of guesses made for the current word
  - Number of remaining words to guess
  - A WordSummary of the current word being guessed
  - Display state of the current word's letters
  - Current game status (:lobby or :playing)

  This module is used to safely share game state information with players without revealing
  sensitive details like the actual words being guessed.
  """

  alias Forka.Games.Core
  alias Forka.Games.Core.GameState
  alias Forka.Games.GameSummary.WordSummary
  alias Forka.Games.Schemas.{Event, GamePlayer, GameWord, Guess, Player, WordOptions}

  @move_event_types [:player_guessed, :player_scored]

  @type t :: %__MODULE__{
          players: %{non_neg_integer() => GamePlayer.t()},
          current_player_id: Ecto.UUID.t() | nil,
          owner: Player.t() | Ecto.Association.NotLoaded.t() | nil,
          guesses: [Guess.t()],
          remaining_words: non_neg_integer() | nil,
          total_words: non_neg_integer() | nil,
          current_word_summary: WordSummary.t() | nil,
          current_word_letters: [{:found, String.t()} | :hidden] | nil,
          game_status: GameState.status() | nil,
          last_events: [Event.t()] | Ecto.Association.NotLoaded.t(),
          match_events: [Event.t()],
          word_options: WordOptions.t() | keyword() | nil,
          max_players: integer() | nil,
          name: String.t() | nil
        }

  defstruct players: %{},
            current_player_id: nil,
            owner: nil,
            guesses: [],
            remaining_words: nil,
            total_words: nil,
            current_word_summary: nil,
            current_word_letters: nil,
            game_status: nil,
            last_events: [],
            match_events: [],
            word_options: nil,
            max_players: nil,
            name: nil

  @doc """
  Creates a GameSummary from a GameState.

  ## Parameters
    - game_state: A GameState struct in either :lobby or :playing status

  ## Returns
  A GameSummary struct containing the current game state information that is safe to share with players.
  When in :lobby status, only includes basic game information.
  When in :playing status, includes additional game progress information.
  """
  @spec from_game_state(GameState.t(), keyword()) :: t()
  def from_game_state(game_state, opts \\ [])

  def from_game_state(
        %GameState{
          game_players: game_players,
          owner: owner,
          game_words: game_words,
          current_game_word_index: word_index,
          status: :playing,
          events: events,
          tick: tick,
          word_options: word_options,
          max_players: max_players,
          name: name
        } = game_state,
        opts
      ) do
    current_player = Core.get_current_player(game_state)

    %GameWord{guesses: guesses, word: word} = game_word = Map.get(game_words, word_index)
    remaining_words = map_size(game_words) - word_index
    current_word_letters = GameWord.display_word_letters(game_word)

    %__MODULE__{
      players: game_players,
      owner: owner,
      current_player_id: current_player && current_player.id,
      guesses: guesses,
      remaining_words: remaining_words,
      total_words: map_size(game_words),
      current_word_summary: WordSummary.from_word(word),
      current_word_letters: current_word_letters,
      game_status: :playing,
      last_events: get_last_events(events, tick, opts),
      match_events: get_match_events(events, :playing),
      word_options: word_options,
      max_players: max_players,
      name: name
    }
  end

  def from_game_state(
        %GameState{
          status: status,
          game_players: game_players,
          game_words: game_words,
          owner: owner,
          events: events,
          tick: tick,
          word_options: word_options,
          max_players: max_players,
          name: name
        },
        opts
      ) do
    %__MODULE__{
      players: game_players,
      owner: owner,
      total_words: map_size(game_words),
      game_status: status,
      last_events: get_last_events(events, tick, opts),
      match_events: get_match_events(events, status),
      word_options: word_options,
      max_players: max_players,
      name: name
    }
  end

  defp get_last_events(events, tick, opts) do
    cond do
      Keyword.get(opts, :load_all_events, false) -> events
      tick == 0 -> []
      true -> Enum.filter(events, fn event -> event.tick == tick end)
    end
  end

  defp get_match_events(events, status)
       when status in [:playing, :finished, :game_over] and is_list(events) do
    start_tick = latest_game_started_tick(events)

    Enum.filter(events, fn event ->
      event.type in @move_event_types and
        (is_nil(start_tick) or (is_integer(event.tick) and event.tick > start_tick))
    end)
  end

  defp get_match_events(_events, _status), do: []

  defp latest_game_started_tick(events) do
    events
    |> Enum.filter(&(&1.type == :game_started and is_integer(&1.tick)))
    |> Enum.map(& &1.tick)
    |> Enum.max(fn -> nil end)
  end
end
