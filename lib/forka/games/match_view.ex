defmodule Forka.Games.MatchView do
  @moduledoc """
  Participant-scoped read model for an active or finished match.

  Never carries unguessed word text; exposes only masked letter slots,
  word metadata (the current word's category and hint), drawn turn order,
  and whose turn it is. Never carries the hint of a word that is not in play.
  """

  alias Forka.Games.Core.GameState
  alias Forka.Games.Core.TurnTimer
  alias Forka.Games.GameSummary
  alias Forka.Games.GameSummary.WordSummary
  alias Forka.Scope

  @type player_status :: :alive | :out_for_word | :dead

  @type word_clue :: %{category: String.t() | nil, hint: String.t() | nil}

  @type player_entry :: %{
          id: Ecto.UUID.t(),
          username: String.t(),
          score: non_neg_integer(),
          lives: non_neg_integer(),
          status: player_status()
        }

  @typedoc "A player as a screen shows it: the raw entry plus whether no screen of theirs is open."
  @type view_player :: %{
          id: Ecto.UUID.t(),
          username: String.t(),
          score: non_neg_integer(),
          lives: non_neg_integer(),
          status: player_status(),
          offline?: boolean()
        }

  @type elimination :: %{
          tick: non_neg_integer(),
          player_id: Ecto.UUID.t(),
          username: String.t(),
          score: non_neg_integer()
        }

  @type standing_entry :: %{
          rank: pos_integer(),
          player_index: pos_integer(),
          id: Ecto.UUID.t(),
          username: String.t(),
          score: non_neg_integer(),
          lives: non_neg_integer(),
          status: player_status(),
          completed_words_count: non_neg_integer(),
          correct_letters_count: non_neg_integer(),
          words_sat_out_count: non_neg_integer(),
          elimination_reason: :rope_snapped | :gave_up | nil,
          eliminated_on_word: pos_integer() | nil
        }

  @typedoc "The last missed turn: who, and whether they were offline (MAX-102)."
  @type missed_turn :: %{
          tick: non_neg_integer(),
          player_id: Ecto.UUID.t(),
          username: String.t(),
          score: non_neg_integer(),
          offline?: boolean()
        }

  @typedoc "The turn countdown: the room's limit, or 30 s for an offline player's countdown in a room with no limit; `nil` on the view when the room has no limit and no offline countdown or skip to show."
  @type turn_timer :: %{
          seconds: pos_integer(),
          deadline_at: DateTime.t() | nil,
          timeout: missed_turn() | nil
        }

  @type completed_word :: %{
          position: pos_integer(),
          text: String.t(),
          category: String.t() | nil,
          closer_id: Ecto.UUID.t() | nil,
          closer_username: String.t() | nil,
          closer_player_index: pos_integer() | nil
        }

  @type move_entry :: %{
          tick: pos_integer(),
          kind: :correct | :wrong,
          player_id: Ecto.UUID.t(),
          username: String.t(),
          player_index: pos_integer(),
          letter: String.t(),
          points: non_neg_integer(),
          snapped?: boolean()
        }

  @type next_order_entry :: %{
          id: Ecto.UUID.t(),
          username: String.t(),
          position: pos_integer()
        }

  @type word_completion :: %{
          tick: non_neg_integer(),
          word: String.t(),
          letters: [{:found, String.t()}],
          category: String.t() | nil,
          letter: String.t(),
          letter_count: non_neg_integer(),
          letter_points: non_neg_integer(),
          bonus_points: non_neg_integer(),
          total_points: non_neg_integer(),
          closer_id: Ecto.UUID.t(),
          closer_username: String.t(),
          closer_position: pos_integer(),
          closer_score: non_neg_integer(),
          rope_renewed?: boolean(),
          tries_restored: %{optional(Ecto.UUID.t()) => pos_integer()},
          next_player_id: Ecto.UUID.t() | nil,
          next_player_username: String.t() | nil,
          next_player_position: pos_integer() | nil,
          next_order: [next_order_entry()],
          next_word_number: pos_integer() | nil,
          total_words: non_neg_integer(),
          final_word?: boolean()
        }

  @type word_unsolved :: %{
          tick: non_neg_integer(),
          word: String.t(),
          letters: [{:found, String.t()}],
          category: String.t() | nil,
          next_player_id: Ecto.UUID.t() | nil,
          next_player_username: String.t() | nil,
          next_player_position: pos_integer() | nil,
          next_word_number: pos_integer() | nil,
          total_words: non_neg_integer(),
          final_word?: boolean()
        }

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          name: String.t(),
          status: GameState.status(),
          owner_id: Ecto.UUID.t() | nil,
          owner_username: String.t(),
          is_owner?: boolean(),
          max_players: integer(),
          player_count: non_neg_integer(),
          players: [view_player()],
          category_names: [String.t()],
          total_words: non_neg_integer(),
          word_number: pos_integer() | nil,
          current_word_letters: [{:found, String.t()} | :hidden],
          current_word_clue: word_clue(),
          current_word_letter_count: non_neg_integer(),
          current_player_id: Ecto.UUID.t() | nil,
          current_player_username: String.t() | nil,
          your_turn?: boolean(),
          viewer_lives: non_neg_integer() | nil,
          viewer_status: player_status() | nil,
          viewer_score: non_neg_integer() | nil,
          guesses: %{String.t() => :correct | :wrong},
          last_revealed_letter: String.t() | nil,
          word_completion: word_completion() | nil,
          word_unsolved: word_unsolved() | nil,
          elimination: elimination() | nil,
          give_up: elimination() | nil,
          moves: [move_entry()],
          standings: [standing_entry()],
          completed_words: [completed_word()],
          turn_timer: turn_timer() | nil
        }

  @empty_clue %{category: nil, hint: nil}

  defstruct [
    :id,
    :name,
    :status,
    :max_players,
    :player_count,
    :players,
    :category_names,
    :total_words,
    :word_number,
    :current_word_letters,
    :current_word_letter_count,
    :current_player_id,
    :current_player_username,
    :your_turn?,
    :viewer_lives,
    :viewer_status,
    owner_id: nil,
    owner_username: "",
    is_owner?: false,
    viewer_score: nil,
    guesses: %{},
    last_revealed_letter: nil,
    word_completion: nil,
    word_unsolved: nil,
    elimination: nil,
    give_up: nil,
    moves: [],
    standings: [],
    completed_words: [],
    turn_timer: nil,
    current_word_clue: %{category: nil, hint: nil}
  ]

  @doc "Projects a `%MatchView{}` from a `%GameSummary{}` for a seated viewer scope."
  @spec from_game_summary(Scope.t(), Ecto.UUID.t(), GameSummary.t(), [String.t()]) :: t()
  def from_game_summary(
        %Scope{} = scope,
        game_id,
        %GameSummary{} = summary,
        category_names
      )
      when is_list(category_names) do
    viewer_id = viewer_id(scope, game_id)

    viewer =
      summary.players
      |> players_from_map()
      |> Enum.find(&(&1.id == viewer_id))

    summary_payload(game_id, summary, category_names, summary.total_words || 0)
    |> build_view(viewer_id, viewer)
  end

  @doc "Builds a match-safe PubSub payload from a `%GameState{}`. Never carries unguessed word text or the hint of a word not in play."
  @spec payload(GameState.t(), [String.t()]) :: map()
  def payload(%GameState{} = state, category_names) when is_list(category_names) do
    summary = GameSummary.from_game_state(state)
    summary_payload(state.id, summary, category_names, summary.total_words)
  end

  @doc "Projects a `%MatchView{}` from a `:match_updated` PubSub payload for a seated viewer scope."
  @spec from_payload(Scope.t(), map()) :: {:ok, t()} | {:error, :not_a_participant}
  def from_payload(%Scope{} = scope, %{id: game_id} = payload) do
    viewer_id = viewer_id(scope, game_id)

    case viewer_id && Enum.find(payload.players, &(&1.id == viewer_id)) do
      nil -> {:error, :not_a_participant}
      viewer -> {:ok, build_view(payload, viewer_id, viewer)}
    end
  end

  @doc """
  Marks the players whose ids are in `offline_ids` offline and every other player online.
  The set comes from `Forka.Games.offline_players/2`; nothing else in the view changes.
  """
  @spec put_offline(t(), MapSet.t(Ecto.UUID.t())) :: t()
  def put_offline(%__MODULE__{players: players} = view, %MapSet{} = offline_ids) do
    players = Enum.map(players, &Map.put(&1, :offline?, MapSet.member?(offline_ids, &1.id)))
    %{view | players: players}
  end

  @doc """
  Returns the offline countdown a screen shows when the match is in play and the player on
  turn is offline in this view (`put_offline/2`): their name and the next player in turn
  order who can take a turn, `nil` when nobody else can. Otherwise `nil`.
  """
  @spec offline_turn(t()) :: %{name: String.t(), next: String.t() | nil} | nil
  def offline_turn(%__MODULE__{status: :playing, current_player_id: current_id, players: players})
      when is_binary(current_id) and is_list(players) do
    case Enum.split_while(players, &(&1.id != current_id)) do
      {before, [%{offline?: true} = current | rest]} ->
        next = Enum.find(rest ++ before, &(Map.get(&1, :status) == :alive))
        %{name: current.username, next: next && next.username}

      _online_or_missing ->
        nil
    end
  end

  def offline_turn(%__MODULE__{}), do: nil

  @doc """
  Returns the length, in seconds, the countdown ring counts down from: 30 s (or the room's
  limit when shorter) on an offline player's turn, the room's limit otherwise, `nil` without
  a countdown.
  """
  @spec countdown_seconds(t()) :: pos_integer() | nil
  def countdown_seconds(%__MODULE__{turn_timer: %{seconds: seconds}} = view) do
    case offline_turn(view) do
      nil -> seconds
      _offline -> min(seconds, TurnTimer.offline_seconds())
    end
  end

  def countdown_seconds(%__MODULE__{}), do: nil

  defp viewer_id(%Scope{} = scope, game_id) do
    case Scope.room_actor_id(scope, game_id) do
      {:ok, actor_id} -> actor_id
      {:error, :unauthorized} -> nil
    end
  end

  defp summary_payload(game_id, summary, category_names, total_words) do
    players = players_from_map(summary.players)
    word_summary = summary.current_word_summary
    word_number = compute_word_number(summary.game_status, total_words, summary.remaining_words)
    completed_words = completed_words_from_summary(summary.completed_words, players)

    standings =
      compute_standings(players, summary.completed_words, summary.eliminations, %{
        correct_letters: summary.correct_letters,
        sit_outs: summary.sit_outs
      })

    word_unsolved = word_unsolved_from_summary(summary, players, word_number, total_words)

    %{
      id: game_id,
      name: summary.name,
      status: summary.game_status,
      owner_id: summary.owner && summary.owner.id,
      owner_username: (summary.owner && summary.owner.username) || "",
      max_players: summary.max_players,
      player_count: length(players),
      players: players,
      category_names: category_names,
      total_words: total_words,
      word_number: word_number,
      current_word_letters: summary.current_word_letters || [],
      current_word_clue: word_clue(word_summary),
      current_word_letter_count: (word_summary && word_summary.letters) || 0,
      current_player_id: summary.current_player_id,
      guesses: guesses_from_summary(summary.guesses),
      last_revealed_letter: last_revealed_letter(summary.guesses),
      word_completion: word_completion_from_summary(summary, players, word_number, total_words),
      word_unsolved: word_unsolved,
      elimination:
        if(is_nil(word_unsolved),
          do: player_event_from_summary(summary, players, :player_out_for_word),
          else: nil
        ),
      give_up: player_event_from_summary(summary, players, :player_gave_up),
      moves: moves_from_summary(summary, players),
      standings: standings,
      completed_words: completed_words,
      turn_timer: turn_timer_from_summary(summary, players)
    }
  end

  defp turn_timer_from_summary(%GameSummary{turn_seconds: seconds} = summary, players)
       when is_integer(seconds) do
    %{
      seconds: seconds,
      deadline_at: summary.turn_deadline_at,
      timeout: missed_turn_from_summary(summary, players)
    }
  end

  # No limit: only an offline player's countdown, or the skip that ended it, has a timer.
  defp turn_timer_from_summary(%GameSummary{} = summary, players) do
    case {summary.turn_deadline_at, missed_turn_from_summary(summary, players)} do
      {nil, nil} ->
        nil

      {deadline, timeout} ->
        %{seconds: TurnTimer.offline_seconds(), deadline_at: deadline, timeout: timeout}
    end
  end

  defp missed_turn_from_summary(%GameSummary{} = summary, players) do
    case player_event_from_summary(summary, players, :turn_timed_out) do
      nil -> nil
      missed -> Map.put(missed, :offline?, offline_skip?(summary.last_events))
    end
  end

  defp offline_skip?(events) when is_list(events) do
    Enum.any?(events, fn
      %{type: :turn_timed_out, payload: %{} = payload} ->
        event_field(payload, :reason, "reason") == "offline"

      _event ->
        false
    end)
  end

  defp word_clue(%WordSummary{category: category, hint: hint}),
    do: %{category: category, hint: blank_to_nil(hint)}

  defp word_clue(nil), do: @empty_clue

  defp blank_to_nil(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_text), do: nil

  defp build_view(payload, viewer_id, viewer) do
    current_id = payload.current_player_id
    viewer_status = viewer && viewer.status
    owner_id = Map.get(payload, :owner_id)

    %__MODULE__{
      id: payload.id,
      name: payload.name,
      status: payload.status,
      owner_id: owner_id,
      owner_username: Map.get(payload, :owner_username, ""),
      is_owner?: not is_nil(owner_id) and owner_id == viewer_id,
      max_players: payload.max_players,
      player_count: payload.player_count,
      # Presence, not the persisted payload, says who is offline (MAX-40): start online.
      players: Enum.map(payload.players, &Map.put(&1, :offline?, false)),
      category_names: payload.category_names,
      total_words: payload.total_words,
      word_number: payload.word_number,
      current_word_letters: payload.current_word_letters,
      current_word_clue: Map.get(payload, :current_word_clue, @empty_clue),
      current_word_letter_count: payload.current_word_letter_count,
      current_player_id: current_id,
      current_player_username: find_username(payload.players, current_id),
      your_turn?:
        payload.status == :playing and viewer_status == :alive and not is_nil(current_id) and
          current_id == viewer_id,
      viewer_lives: viewer && viewer.lives,
      viewer_status: viewer_status,
      viewer_score: viewer && viewer.score,
      guesses: payload.guesses,
      last_revealed_letter: payload.last_revealed_letter,
      word_completion: payload.word_completion,
      word_unsolved: Map.get(payload, :word_unsolved),
      elimination: payload.elimination,
      give_up: payload.give_up,
      moves: payload.moves,
      standings: payload.standings,
      completed_words: payload.completed_words,
      turn_timer: Map.get(payload, :turn_timer)
    }
  end

  @doc "Computes competition-ranked standings (1, 1, 3) ordered by score descending, ties by drawn seat order."
  @spec compute_standings(
          [player_entry()],
          [GameSummary.completed_word()],
          map(),
          %{optional(:correct_letters) => map(), optional(:sit_outs) => map()}
        ) :: [standing_entry()]
  def compute_standings(players, completed_words \\ [], eliminations \\ %{}, stats \\ %{})
      when is_list(players) and is_list(completed_words) and is_map(eliminations) and
             is_map(stats) do
    closed_counts = closed_word_counts(completed_words)

    indexed =
      players
      |> Enum.with_index(1)
      |> Enum.sort_by(fn {player, seat_index} -> {-player.score, seat_index} end)

    {entries, _prev_score, _prev_rank} =
      Enum.reduce(Enum.with_index(indexed, 1), {[], nil, 1}, fn
        {{player, seat_index}, pos}, {acc, prev_score, prev_rank} ->
          rank = if player.score == prev_score, do: prev_rank, else: pos

          entry =
            build_standing_entry(player, seat_index, rank, closed_counts, eliminations, stats)

          {[entry | acc], player.score, rank}
      end)

    Enum.reverse(entries)
  end

  defp closed_word_counts(completed_words) do
    completed_words
    |> Enum.reject(&is_nil(&1.finished_by_id))
    |> Enum.frequencies_by(& &1.finished_by_id)
  end

  defp build_standing_entry(player, seat_index, rank, closed_counts, eliminations, stats) do
    elim = if player.status == :dead, do: Map.get(eliminations, player.id), else: nil
    correct_letters = Map.get(stats, :correct_letters, %{})
    sit_outs = Map.get(stats, :sit_outs, %{})

    %{
      rank: rank,
      player_index: seat_index,
      id: player.id,
      username: player.username,
      score: player.score,
      lives: player.lives,
      status: player.status,
      completed_words_count: Map.get(closed_counts, player.id, 0),
      correct_letters_count: Map.get(correct_letters, player.id, 0),
      words_sat_out_count: Map.get(sit_outs, player.id, 0),
      elimination_reason: elim && elim.reason,
      eliminated_on_word: elim && elim.word_number
    }
  end

  @doc "Returns all players ordered by score descending (ties broken by drawn seat order) with competition ranks."
  @spec standings(t()) :: [standing_entry()]
  def standings(%__MODULE__{standings: [_ | _] = standings}), do: standings

  def standings(%__MODULE__{players: players}) when is_list(players),
    do: compute_standings(players, [], %{})

  @doc "Returns the top-ranked standing entries (one entry for a sole leader, multiple on a tie)."
  @spec leaders(t()) :: [standing_entry()]
  def leaders(%__MODULE__{} = match) do
    case standings(match) do
      [] -> []
      entries -> Enum.filter(entries, &(&1.rank == 1))
    end
  end

  @doc """
  Returns how many tries `player_id` got back for the letters they found in the completed
  word: 0 for the closer, for a player who got none and for a completion without the data.
  """
  @spec tries_restored(word_completion(), Ecto.UUID.t() | nil) :: non_neg_integer()
  def tries_restored(%{tries_restored: %{} = by_player}, player_id),
    do: Map.get(by_player, player_id, 0)

  @doc "Returns true when the Match is on its final word."
  @spec last_word?(t()) :: boolean()
  def last_word?(%__MODULE__{word_number: n, total_words: n}) when is_integer(n) and n > 0,
    do: true

  def last_word?(%__MODULE__{}), do: false

  defp player_event_from_summary(
         %GameSummary{game_status: status, last_events: events},
         players,
         event_type
       )
       when status in [:playing, :finished] and is_list(events) do
    with %{tick: tick, payload: %{} = payload} <- Enum.find(events, &(&1.type == event_type)),
         player_id when is_binary(player_id) <- event_field(payload, :player_id, "player_id"),
         {player, _pos} <- find_player_with_position(players, player_id) do
      %{
        tick: tick,
        player_id: player.id,
        username: player.username,
        score: player.score
      }
    else
      _other -> nil
    end
  end

  defp player_event_from_summary(_summary, _players, _event_type), do: nil

  defp word_completion_from_summary(summary, players, word_number, total_words) do
    case find_event(summary.last_events, :word_completed) do
      nil ->
        nil

      event ->
        build_word_completion(event, players, summary.game_status, word_number, total_words)
    end
  end

  defp build_word_completion(
         %{tick: tick, payload: %{} = payload},
         players,
         status,
         word_number,
         total_words
       ) do
    with {:ok, fields} <- extract_completion_fields(payload),
         {closer, closer_position} <- find_player_with_position(players, fields.player_id) do
      final_word? = status == :finished
      next_player_id = event_field(payload, :next_player_id, "next_player_id")
      {next_username, next_position} = resolve_next_starter(players, next_player_id, final_word?)

      %{
        tick: tick,
        word: fields.word,
        letters: fields.word |> String.graphemes() |> Enum.map(&{:found, &1}),
        category: event_field(payload, :category, "category"),
        letter: String.upcase(fields.letter),
        letter_count: fields.letter_count,
        letter_points: fields.letter_points,
        bonus_points: fields.bonus_points,
        total_points: fields.total_points,
        closer_id: fields.player_id,
        closer_username: closer.username,
        closer_position: closer_position,
        closer_score: closer.score,
        rope_renewed?: true,
        # Events saved before MAX-80 don't have it: nobody got tries back.
        tries_restored: event_field(payload, :tries_restored, "tries_restored") || %{},
        next_player_id: if(final_word?, do: nil, else: next_player_id),
        next_player_username: next_username,
        next_player_position: next_position,
        next_order: build_next_order(players, next_player_id, final_word?),
        next_word_number: if(final_word?, do: nil, else: word_number),
        total_words: total_words,
        final_word?: final_word?
      }
    else
      _other -> nil
    end
  end

  defp build_word_completion(_event, _players, _status, _word_number, _total_words), do: nil

  defp word_unsolved_from_summary(summary, players, word_number, total_words) do
    case find_event(summary.last_events, :word_unsolved) do
      nil -> nil
      event -> build_word_unsolved(event, players, summary.game_status, word_number, total_words)
    end
  end

  defp find_event(events, type) when is_list(events), do: Enum.find(events, &(&1.type == type))
  defp find_event(_events, _type), do: nil

  defp build_word_unsolved(
         %{tick: tick, payload: %{} = payload},
         players,
         status,
         word_number,
         total_words
       ) do
    word = event_field(payload, :word, "word")

    if is_binary(word) do
      final_word? = status == :finished
      next_player_id = event_field(payload, :next_player_id, "next_player_id")
      {next_username, next_position} = resolve_next_starter(players, next_player_id, final_word?)

      %{
        tick: tick,
        word: word,
        letters: word |> String.graphemes() |> Enum.map(&{:found, &1}),
        category: event_field(payload, :category, "category"),
        next_player_id: if(final_word?, do: nil, else: next_player_id),
        next_player_username: next_username,
        next_player_position: next_position,
        next_word_number: if(final_word?, do: nil, else: word_number),
        total_words: total_words,
        final_word?: final_word?
      }
    end
  end

  defp build_word_unsolved(_event, _players, _status, _word_number, _total_words), do: nil

  defp resolve_next_starter(_players, _next_id, true), do: {nil, nil}

  defp resolve_next_starter(players, next_id, false) when is_binary(next_id) do
    case find_player_with_position(players, next_id) do
      {player, pos} -> {player.username, pos}
      nil -> {nil, nil}
    end
  end

  defp resolve_next_starter(_players, _next_id, false), do: {nil, nil}

  defp build_next_order(_players, _next_id, true), do: []

  defp build_next_order(players, next_id, false) when is_binary(next_id) do
    eligible =
      players
      |> Enum.with_index(1)
      |> Enum.reject(fn {player, _pos} -> player.status == :dead end)
      |> Enum.map(fn {player, pos} ->
        %{id: player.id, username: player.username, position: pos}
      end)

    case Enum.find_index(eligible, &(&1.id == next_id)) do
      nil ->
        eligible

      idx ->
        {before, from_opener} = Enum.split(eligible, idx)
        from_opener ++ before
    end
  end

  defp build_next_order(_players, _next_id, false), do: []

  @completion_text_fields ~w(player_id word letter)a
  @completion_number_fields ~w(letter_count letter_points bonus_points total_points)a

  defp extract_completion_fields(payload) do
    text = Map.new(@completion_text_fields, &{&1, event_field(payload, &1, Atom.to_string(&1))})

    numbers =
      Map.new(@completion_number_fields, &{&1, event_field(payload, &1, Atom.to_string(&1))})

    if Enum.all?(Map.values(text), &is_binary/1) and Enum.all?(Map.values(numbers), &is_integer/1),
      do: {:ok, Map.merge(text, numbers)},
      else: :error
  end

  defp event_field(payload, atom_key, string_key) do
    Map.get(payload, atom_key, Map.get(payload, string_key))
  end

  defp find_player_with_position(players, player_id) do
    players
    |> Enum.with_index(1)
    |> Enum.find(fn {player, _pos} -> player.id == player_id end)
  end

  defp players_from_map(players_map) do
    players_map
    |> Enum.sort_by(fn {pos, _gp} -> pos end)
    |> Enum.map(fn {_pos, gp} ->
      %{
        id: gp.player.id,
        username: gp.player.username,
        score: gp.score || 0,
        lives: gp.lives || 0,
        status: gp.status || :alive
      }
    end)
  end

  defp compute_word_number(:playing, total, remaining)
       when is_integer(total) and is_integer(remaining) and total >= remaining do
    total - remaining + 1
  end

  defp compute_word_number(_status, _total, _remaining), do: nil

  defp find_username(_players, nil), do: nil
  defp find_username(players, id), do: Enum.find_value(players, &if(&1.id == id, do: &1.username))

  defp guesses_from_summary(guesses) when is_list(guesses) do
    Map.new(guesses, fn guess ->
      state = if guess.correct?, do: :correct, else: :wrong
      {String.upcase(guess.letter), state}
    end)
  end

  defp guesses_from_summary(_other), do: %{}

  defp last_revealed_letter([%{correct?: true, letter: letter} | _]) when is_binary(letter),
    do: String.upcase(letter)

  defp last_revealed_letter(_guesses), do: nil

  defp moves_from_summary(%GameSummary{match_events: events}, players) when is_list(events) do
    players_by_id =
      players
      |> Enum.with_index(1)
      |> Map.new(fn {player, pos} -> {player.id, {player, pos}} end)

    events
    |> Enum.filter(&is_integer(&1.tick))
    |> Enum.group_by(& &1.tick)
    |> Enum.sort_by(&elem(&1, 0), :desc)
    |> Enum.flat_map(fn {tick, tick_events} ->
      case move_from_tick(tick, tick_events, players_by_id) do
        nil -> []
        move -> [move]
      end
    end)
  end

  defp moves_from_summary(_summary, _players), do: []

  defp move_from_tick(tick, tick_events, players_by_id) do
    with %{payload: %{} = payload} <- Enum.find(tick_events, &(&1.type == :player_guessed)),
         {:ok, guess} <- extract_guess_fields(payload),
         {player, player_index} <- Map.get(players_by_id, guess.player_id) do
      %{
        tick: tick,
        kind: if(guess.correct?, do: :correct, else: :wrong),
        player_id: player.id,
        username: player.username,
        player_index: player_index,
        letter: String.upcase(guess.letter),
        points: if(guess.correct?, do: score_points_for_tick(tick_events), else: 0),
        snapped?: Enum.any?(tick_events, &(&1.type == :player_out_for_word))
      }
    else
      _other -> nil
    end
  end

  defp extract_guess_fields(payload) do
    with player_id when is_binary(player_id) <- event_field(payload, :player_id, "player_id"),
         letter when is_binary(letter) <- event_field(payload, :letter, "letter"),
         correct? when is_boolean(correct?) <- event_field(payload, :correct?, "correct?") do
      {:ok, %{player_id: player_id, letter: letter, correct?: correct?}}
    else
      _other -> :error
    end
  end

  defp score_points_for_tick(tick_events) do
    case Enum.find(tick_events, &(&1.type == :player_scored)) do
      %{payload: %{} = payload} ->
        case event_field(payload, :score, "score") do
          points when is_integer(points) and points >= 0 -> points
          _other -> 0
        end

      _other ->
        0
    end
  end

  defp completed_words_from_summary(completed_words, players) when is_list(completed_words) do
    players_by_id =
      players
      |> Enum.with_index(1)
      |> Map.new(fn {player, pos} -> {player.id, {player.username, pos}} end)

    Enum.map(completed_words, fn word ->
      {closer_username, closer_player_index} =
        case word.finished_by_id && Map.get(players_by_id, word.finished_by_id) do
          {username, pos} -> {username, pos}
          nil -> {nil, nil}
        end

      %{
        position: word.position,
        text: word.text,
        category: word.category,
        closer_id: closer_username && word.finished_by_id,
        closer_username: closer_username,
        closer_player_index: closer_player_index
      }
    end)
  end

  defp completed_words_from_summary(_other, _players), do: []
end
