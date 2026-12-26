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

  @move_event_types [:player_guessed, :player_scored, :player_out_for_word]

  @type completed_word :: %{
          position: pos_integer(),
          text: String.t(),
          category: String.t() | nil,
          finished_by_id: Ecto.UUID.t() | nil
        }

  @type elimination_info :: %{
          reason: :rope_snapped | :gave_up,
          word_number: pos_integer()
        }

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
          completed_words: [completed_word()],
          eliminations: %{Ecto.UUID.t() => elimination_info()},
          sit_outs: %{Ecto.UUID.t() => non_neg_integer()},
          correct_letters: %{Ecto.UUID.t() => non_neg_integer()},
          word_options: WordOptions.t() | keyword() | nil,
          max_players: integer() | nil,
          turn_seconds: pos_integer() | nil,
          turn_deadline_at: DateTime.t() | nil,
          name: String.t() | nil,
          code: String.t() | nil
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
            completed_words: [],
            eliminations: %{},
            sit_outs: %{},
            correct_letters: %{},
            word_options: nil,
            max_players: nil,
            turn_seconds: nil,
            turn_deadline_at: nil,
            name: nil,
            code: nil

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
          turn_seconds: turn_seconds,
          turn_deadline_at: turn_deadline_at,
          code: code,
          name: name
        } = game_state,
        opts
      ) do
    current_player = Core.get_current_player(game_state)

    %GameWord{guesses: guesses, word: word} = game_word = Map.get(game_words, word_index)
    remaining_words = map_size(game_words) - word_index
    current_word_letters = GameWord.display_word_letters(game_word)

    %__MODULE__{
      players: public_seats(game_players),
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
      turn_seconds: turn_seconds,
      turn_deadline_at: turn_deadline_at,
      code: code,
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
          turn_seconds: turn_seconds,
          turn_deadline_at: turn_deadline_at,
          code: code,
          name: name
        },
        opts
      ) do
    %__MODULE__{
      players: public_seats(game_players),
      owner: owner,
      total_words: map_size(game_words),
      game_status: status,
      last_events: get_last_events(events, tick, opts),
      match_events: get_match_events(events, status),
      completed_words: completed_words_from_state(game_words, status),
      eliminations: eliminations_from_events(events, status),
      sit_outs: sit_outs_from_events(events, status),
      correct_letters: correct_letters_from_state(game_words, status),
      word_options: word_options,
      max_players: max_players,
      turn_seconds: turn_seconds,
      turn_deadline_at: turn_deadline_at,
      code: code,
      name: name
    }
  end

  # A guest seat's browser key hash never leaves the room process.
  defp public_seats(game_players) do
    Map.new(game_players, fn {pos, gp} -> {pos, %{gp | guest_browser_hash: nil}} end)
  end

  defp get_last_events(events, tick, opts) do
    cond do
      Keyword.get(opts, :load_all_events, false) -> events
      tick == 0 -> []
      true -> Enum.filter(events, fn event -> event.tick == tick end)
    end
  end

  @doc "Returns true when the current match has at least one move after its latest start."
  @spec has_moves?([Event.t()] | Ecto.Association.NotLoaded.t(), GameState.status() | nil) ::
          boolean()
  def has_moves?(events, status), do: get_match_events(events, status) != []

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

  defp completed_words_from_state(game_words, status)
       when status in [:finished, :game_over] and is_map(game_words) do
    game_words
    |> Enum.sort_by(fn {pos, _gw} -> pos end)
    |> Enum.flat_map(fn {pos, %GameWord{} = gw} ->
      if not is_nil(gw.word) and GameWord.finished?(gw) do
        [
          %{
            position: pos + 1,
            text: gw.word.text,
            category: gw.word.category,
            finished_by_id: gw.finished_by_id
          }
        ]
      else
        []
      end
    end)
  end

  defp completed_words_from_state(_game_words, _status), do: []

  defp eliminations_from_events(events, status)
       when status in [:finished, :game_over] and is_list(events) do
    start_tick = latest_game_started_tick(events)

    events
    |> Enum.filter(fn event ->
      event.type in [:moved_to_next_word, :player_died, :player_gave_up] and
        is_integer(event.tick) and
        (is_nil(start_tick) or event.tick > start_tick)
    end)
    |> Enum.sort_by(fn event -> {event.tick, elimination_event_rank(event.type)} end, :asc)
    |> Enum.reduce({1, %{}}, fn event, {word_number, acc} ->
      case event.type do
        :moved_to_next_word ->
          {word_number + 1, acc}

        :player_died ->
          {word_number, put_elimination(acc, event.payload, :rope_snapped, word_number)}

        :player_gave_up ->
          {word_number, put_elimination(acc, event.payload, :gave_up, word_number)}
      end
    end)
    |> elem(1)
  end

  defp eliminations_from_events(_events, _status), do: %{}

  defp elimination_event_rank(:moved_to_next_word), do: 1
  defp elimination_event_rank(_type), do: 0

  defp put_elimination(acc, payload, reason, word_number) do
    case event_player_id(payload) do
      id when is_binary(id) -> Map.put(acc, id, %{reason: reason, word_number: word_number})
      _other -> acc
    end
  end

  defp sit_outs_from_events(events, status)
       when status in [:finished, :game_over] and is_list(events) do
    start_tick = latest_game_started_tick(events)

    events
    |> Enum.filter(fn event ->
      event.type == :player_out_for_word and is_integer(event.tick) and
        (is_nil(start_tick) or event.tick > start_tick)
    end)
    |> Enum.reduce(%{}, fn event, acc ->
      case event_player_id(event.payload) do
        id when is_binary(id) -> Map.update(acc, id, 1, &(&1 + 1))
        _other -> acc
      end
    end)
  end

  defp sit_outs_from_events(_events, _status), do: %{}

  defp correct_letters_from_state(game_words, status)
       when status in [:finished, :game_over] and is_map(game_words) do
    game_words
    |> Map.values()
    |> Enum.flat_map(fn
      %GameWord{guesses: guesses} when is_list(guesses) -> guesses
      _other -> []
    end)
    |> Enum.filter(&(&1.correct? == true and is_binary(&1.guessed_by_player_id)))
    |> Enum.frequencies_by(& &1.guessed_by_player_id)
  end

  defp correct_letters_from_state(_game_words, _status), do: %{}

  defp event_player_id(%{} = payload),
    do: Map.get(payload, :player_id, Map.get(payload, "player_id"))

  defp event_player_id(_payload), do: nil
end
