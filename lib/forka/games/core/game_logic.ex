defmodule Forka.Games.Core.GameLogic do
  alias Forka.Games.Core.GameState
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Guess
  alias Forka.Games.Schemas.Player
  alias Forka.Games.Schemas.Word

  import Forka.Games.Core.Helpers

  @moduledoc "Handles turn order, guesses, and concessions once a game starts."

  # This module handles the logic after the game is initialized

  @doc false
  @spec get_current_player(GameState.t()) :: Player.t() | Ecto.Association.NotLoaded.t() | nil
  def get_current_player(%GameState{status: :playing} = game) do
    case Map.get(game.game_players, game.current_game_player_index) do
      %GamePlayer{player: player, status: :alive} ->
        player

      %GamePlayer{status: status} when status != :alive ->
        case find_next_alive_game_player_index(game, game.current_game_player_index) do
          nil -> nil
          index -> game.game_players[index].player
        end

      nil ->
        nil
    end
  end

  @doc false
  def get_current_player(%GameState{game_players: players, current_game_player_index: index}) do
    case Map.get(players, index) do
      %GamePlayer{player: player} -> player
      nil -> nil
    end
  end

  @doc false
  @spec give_up_game(GameState.t(), Ecto.UUID.t()) ::
          {:ok, GameState.t()}
          | {:error,
             :not_a_participant | :game_archived | :game_not_playing | :player_already_out}
  def give_up_game(%GameState{status: :archived}, player_id) when is_binary(player_id),
    do: {:error, :game_archived}

  def give_up_game(%GameState{} = game_state, player_id) when is_binary(player_id) do
    case find_game_player_by_id(game_state, player_id) do
      nil ->
        {:error, :not_a_participant}

      {_idx, %GamePlayer{status: :dead}}
      when game_state.status in [:playing, :game_over] ->
        {:error, :player_already_out}

      {_idx, _game_player} when game_state.status != :playing ->
        {:error, :game_not_playing}

      {idx, %GamePlayer{status: status} = game_player}
      when status in [:alive, :out_for_word] ->
        updated_player = GamePlayer.give_up(game_player)

        new_game_state =
          %{
            game_state
            | game_players: Map.put(game_state.game_players, idx, updated_player)
          }
          |> increment_tick()
          |> push_event(:player_gave_up, updated_player.player)

        {:ok, ensure_current_or_next_alive_player(new_game_state)}
    end
  end

  @doc false
  @spec guess(GameState.t(), Ecto.UUID.t(), String.t(), pos_integer() | nil) ::
          {:ok, GameState.t()}
          | {:error,
             :not_a_participant
             | :not_player_turn
             | :game_archived
             | :game_not_playing
             | :word_changed
             | :letter_already_guessed}
  def guess(game_state, player_id, letter, word_number \\ nil)

  def guess(%GameState{status: :archived}, player_id, letter, _word_number)
      when is_binary(player_id) and is_binary(letter),
      do: {:error, :game_archived}

  def guess(%GameState{} = game_state, player_id, letter, word_number)
      when is_binary(player_id) and is_binary(letter) do
    cond do
      not participant?(game_state, player_id) ->
        {:error, :not_a_participant}

      game_state.status != :playing ->
        {:error, :game_not_playing}

      not current_word?(game_state, word_number) ->
        {:error, :word_changed}

      not current_player?(game_state, player_id) ->
        {:error, :not_player_turn}

      true ->
        process_guess(game_state, player_id, letter)
    end
  end

  defp current_word?(_game_state, nil), do: true

  defp current_word?(%GameState{current_game_word_index: index}, word_number)
       when is_integer(index) and is_integer(word_number),
       do: index + 1 == word_number

  defp current_word?(_game_state, _word_number), do: false

  defp current_player?(game, player_id) do
    case get_current_player(game) do
      %Player{id: ^player_id} -> true
      _ -> false
    end
  end

  defp ensure_current_or_next_alive_player(game) do
    case Map.get(game.game_players, game.current_game_player_index) do
      %GamePlayer{status: :alive} -> game
      _ -> handle_next_player(game)
    end
  end

  defp find_next_alive_game_player_index(%GameState{game_players: players}, current_index)
       when map_size(players) > 0 and is_integer(current_index) do
    player_count = map_size(players)

    Enum.find_value(1..player_count, fn offset ->
      index = Integer.mod(current_index + offset, player_count)

      case Map.get(players, index) do
        %GamePlayer{status: :alive} -> index
        _ -> nil
      end
    end)
  end

  defp find_next_alive_game_player_index(_game, _current_index), do: nil

  defp game_over(game_state) do
    %{
      game_state
      | current_game_word_index: nil,
        current_game_player_index: nil,
        current_word_opener_index: nil,
        status: :game_over
    }
    |> push_event(:game_over)
  end

  defp process_guess(game_state, player_id, letter) do
    game_word = current_word(game_state)

    case GameWord.guess(game_word, letter, player_id) do
      {:ok, new_game_word, guess} ->
        updated_game_state =
          game_state
          |> increment_tick()
          |> ensure_current_or_next_alive_player()
          |> push_event(:player_guessed, guess)
          |> handle_guess_result(new_game_word, guess)

        {:ok, updated_game_state}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp handle_guess_result(game_state, new_game_word, %Guess{correct?: true} = guess) do
    breakdown = word_score_breakdown(new_game_word, guess.letter)

    game_state
    |> handle_player_score(new_game_word, breakdown)
    |> update_game_state_with_guess(new_game_word)
    |> maybe_handle_word_completion(new_game_word, guess, breakdown)
  end

  defp handle_guess_result(game_state, new_game_word, %Guess{correct?: false}) do
    game_state
    |> update_game_state_with_guess(new_game_word)
    |> reduce_player_lives()
    |> handle_next_player()
  end

  defp maybe_handle_word_completion(game_state, game_word, %Guess{letter: letter}, breakdown) do
    if GameWord.finished?(game_word) do
      complete_word(game_state, game_word, letter, breakdown)
    else
      game_state
    end
  end

  defp complete_word(game_state, game_word, letter, breakdown) do
    if all_words_completed?(game_state) do
      payload = word_completed_payload(game_word, letter, breakdown, nil)

      game_state
      |> push_event(:word_completed, payload)
      |> finish_game()
    else
      advance_after_word_completed(game_state, game_word, letter, breakdown)
    end
  end

  defp advance_after_word_completed(game_state, game_word, letter, breakdown) do
    restored = restore_out_for_word_players(game_state)

    case find_next_word_opener_index(restored) do
      nil ->
        payload = word_completed_payload(game_word, letter, breakdown, nil)

        restored
        |> push_event(:word_completed, payload)
        |> game_over()

      next_index ->
        next_player = restored.game_players[next_index].player
        payload = word_completed_payload(game_word, letter, breakdown, next_player.id)

        restored
        |> push_event(:word_completed, payload)
        |> Map.put(:current_game_word_index, game_state.current_game_word_index + 1)
        |> Map.put(:current_game_player_index, next_index)
        |> Map.put(:current_word_opener_index, next_index)
        |> push_event(:moved_to_next_word, %{
          opener_id: next_player.id,
          opener_index: next_index
        })
        |> push_event(:next_player_turn, next_player)
    end
  end

  defp word_completed_payload(game_word, letter, breakdown, next_player_id) do
    %{
      player_id: game_word.finished_by_id,
      word: game_word.word.text,
      category: game_word.word.category,
      letter: letter,
      letter_count: breakdown.letter_count,
      letter_points: breakdown.letter_points,
      bonus_points: breakdown.bonus_points,
      total_points: breakdown.total_points,
      next_player_id: next_player_id
    }
  end

  defp handle_player_score(
         %GameState{game_players: game_players, current_game_player_index: player_index} =
           game_state,
         %GameWord{} = game_word,
         breakdown
       ) do
    %GamePlayer{} = game_player = Map.get(game_players, player_index)

    {updated_player, score} =
      if GameWord.finished?(game_word) do
        updated_game_player =
          game_player
          |> GamePlayer.add_score(breakdown.total_points)
          |> GamePlayer.reset_lives()

        {updated_game_player, breakdown.total_points}
      else
        {GamePlayer.add_score(game_player, breakdown.letter_points), breakdown.letter_points}
      end

    game_state
    |> update_game_player(player_index, updated_player)
    |> push_event(:player_scored, %{player_id: game_player.player.id, score: score})
  end

  defp word_score_breakdown(%GameWord{word: word}, letter) do
    letter_points = Word.letters_count_in_word(word, letter) * 10
    letter_count = Word.letters_count(word)
    bonus_points = letter_count * 10

    %{
      letter_count: letter_count,
      letter_points: letter_points,
      bonus_points: bonus_points,
      total_points: letter_points + bonus_points
    }
  end

  defp reduce_player_lives(
         %GameState{game_players: game_players, current_game_player_index: player_index} =
           game_state
       ) do
    %GamePlayer{} = player = Map.get(game_players, player_index)
    updated_player = GamePlayer.decrement_lives(player)

    %{game_state | game_players: Map.put(game_players, player_index, updated_player)}
    |> process_reduce_player_lives_event(updated_player)
  end

  defp process_reduce_player_lives_event(
         %GameState{} = game_state,
         %GamePlayer{status: :out_for_word, player: player}
       ) do
    push_event(game_state, :player_out_for_word, player)
  end

  defp process_reduce_player_lives_event(
         %GameState{} = game_state,
         %GamePlayer{player: player}
       ) do
    push_event(game_state, :player_lost_life, player)
  end

  defp handle_next_player(%GameState{} = game_state) do
    case find_next_alive_game_player_index(game_state, game_state.current_game_player_index) do
      nil ->
        resolve_no_alive_players(game_state)

      index ->
        %{game_state | current_game_player_index: index}
        |> push_event(:next_player_turn, game_state.game_players[index].player)
    end
  end

  @doc false
  @spec resolve_no_alive_players(GameState.t()) :: GameState.t()
  def resolve_no_alive_players(%GameState{} = game_state) do
    case find_next_word_opener_index(game_state) do
      nil ->
        game_over(game_state)

      next_index ->
        end_word_unsolved(game_state, next_index)
    end
  end

  defp end_word_unsolved(%GameState{} = game_state, next_index) do
    game_word = current_word(game_state)
    word_text = game_word && game_word.word && game_word.word.text
    category = game_word && game_word.word && game_word.word.category

    if all_words_completed?(game_state) do
      game_state
      |> push_event(:word_unsolved, %{
        word: word_text,
        category: category,
        next_player_id: nil
      })
      |> finish_game()
    else
      restored = restore_in_match_players(game_state)
      next_player = restored.game_players[next_index].player

      restored
      |> push_event(:word_unsolved, %{
        word: word_text,
        category: category,
        next_player_id: next_player.id
      })
      |> Map.put(:current_game_word_index, game_state.current_game_word_index + 1)
      |> Map.put(:current_game_player_index, next_index)
      |> Map.put(:current_word_opener_index, next_index)
      |> push_event(:moved_to_next_word, %{
        opener_id: next_player.id,
        opener_index: next_index
      })
      |> push_event(:next_player_turn, next_player)
    end
  end

  defp restore_in_match_players(%GameState{game_players: players} = game_state) do
    restored =
      Map.new(players, fn {idx, gp} ->
        if GamePlayer.in_match?(gp), do: {idx, GamePlayer.reset_lives(gp)}, else: {idx, gp}
      end)

    %{game_state | game_players: restored}
  end

  @doc false
  @spec current_word_opener_index(GameState.t()) :: non_neg_integer() | nil
  def current_word_opener_index(%GameState{current_word_opener_index: idx})
      when is_integer(idx) and idx >= 0,
      do: idx

  def current_word_opener_index(%GameState{game_players: players})
      when map_size(players) == 0,
      do: nil

  def current_word_opener_index(%GameState{events: events, game_players: players} = game_state) do
    case latest_word_opener_event(events) do
      %{payload: %{} = payload} ->
        opener_index_from_payload(payload, players)

      _other ->
        Integer.mod(game_state.current_game_word_index || 0, map_size(players))
    end
  end

  defp opener_index_from_payload(payload, players) do
    opener_id = event_field(payload, :opener_id, "opener_id")
    opener_index = event_field(payload, :opener_index, "opener_index")

    find_opener_seat_by_id(players, opener_id) ||
      normalized_opener_index(opener_index, map_size(players))
  end

  defp find_opener_seat_by_id(players, opener_id) when is_binary(opener_id) do
    Enum.find_value(players, fn {idx, gp} ->
      if gp.player.id == opener_id, do: idx
    end)
  end

  defp find_opener_seat_by_id(_players, _opener_id), do: nil

  defp normalized_opener_index(opener_index, count) when is_integer(opener_index),
    do: Integer.mod(opener_index, count)

  defp normalized_opener_index(_opener_index, _count), do: 0

  defp find_next_word_opener_index(%GameState{} = game_state) do
    find_next_in_match_game_player_index(game_state, current_word_opener_index(game_state))
  end

  defp find_next_in_match_game_player_index(%GameState{game_players: players}, nil)
       when map_size(players) > 0 do
    players
    |> Enum.sort_by(fn {idx, _gp} -> idx end)
    |> Enum.find_value(fn {idx, gp} ->
      if GamePlayer.in_match?(gp), do: idx
    end)
  end

  defp find_next_in_match_game_player_index(%GameState{game_players: players}, current_index)
       when map_size(players) > 0 and is_integer(current_index) do
    player_count = map_size(players)

    Enum.find_value(1..player_count, fn offset ->
      index = Integer.mod(current_index + offset, player_count)

      if in_match_seat?(players, index), do: index
    end)
  end

  defp find_next_in_match_game_player_index(_game, _current_index), do: nil

  defp in_match_seat?(players, index) do
    case Map.get(players, index) do
      %GamePlayer{} = gp -> GamePlayer.in_match?(gp)
      nil -> false
    end
  end

  defp update_game_state_with_guess(game_state, new_game_word) do
    %{
      game_state
      | game_words:
          Map.put(game_state.game_words, game_state.current_game_word_index, new_game_word)
    }
  end

  defp update_game_player(game_state, player_index, updated_player) do
    %{game_state | game_players: Map.put(game_state.game_players, player_index, updated_player)}
  end

  defp current_word(%GameState{game_words: game_words, current_game_word_index: word_index}) do
    Map.get(game_words, word_index)
  end

  defp all_words_completed?(%GameState{
         game_words: game_words,
         current_game_word_index: word_index
       })
       when is_integer(word_index) do
    word_index + 1 >= map_size(game_words)
  end

  defp all_words_completed?(_game_state), do: true

  defp finish_game(game_state) do
    %{game_state | status: :finished}
    |> push_event(:game_finished)
  end

  defp restore_out_for_word_players(%GameState{game_players: players} = game_state) do
    restored =
      Map.new(players, fn
        {idx, %GamePlayer{status: :out_for_word} = gp} ->
          {idx, GamePlayer.reset_lives(gp)}

        {idx, gp} ->
          {idx, gp}
      end)

    %{game_state | game_players: restored}
  end
end
