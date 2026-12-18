defmodule Forka.Games.Core do
  @moduledoc "Applies the rules of a game to its in-memory state."

  alias Forka.Games.Core.GameLogic
  alias Forka.Games.Core.GameState
  alias Forka.Games.Core.TurnTimer
  alias Forka.Games.GameSummary
  alias Forka.Games.GuestName
  alias Forka.Games.RoomSettings
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.{Player, Word, WordOptions}

  import Forka.Games.Core.Helpers,
    only: [
      authorize_owner: 2,
      find_game_player_by_id: 2,
      increment_tick: 1,
      participant?: 2,
      push_event: 2,
      push_event: 3,
      push_event_at: 4
    ]

  @min_players_allowed 2
  @max_players_allowed 6
  @words_per_player 2

  @type start_error ::
          :game_not_ready
          | :too_many_players
          | :game_archived
          | :game_already_initialized
          | {:insufficient_words, %{available: non_neg_integer(), required: pos_integer()}}

  @doc """
  Creates a new game state with the given name and maximum number of players.

  ## Parameters
    - owner: The player who created the game
    - name: The name of the game (string)
    - max_players: Maximum number of players allowed (integer)
    - opts: Optional parameters:
      - word_options: Options for word selection:
        - language: Language for the game words (default: "en")
        - category_ids: List of category IDs to filter words (default: [])

  ## Returns
  A new GameState struct with:
  - A unique UUID as id
  - The provided name and max_players
  - Default empty values for game_words and game_players
  - Initial :lobby status
  - No current word or player selected
  - Specified options for words (defaults to language: "en")

  ## Examples
      iex> GameState.new(owner, "Fun Game", 4)
      %Forka.Games.GameState{
        id: "550e8400-e29b-41d4-a716-446655440000",
        name: "Fun Game",
        max_players: 4,
        status: :lobby,
        game_words: %{},
        game_players: %{},
        current_game_word_index: nil,
        current_game_player_index: nil,
        word_options: [language: "en"]
      }

      iex> GameState.new(owner, "Jogo Divertido", 4, word_options: [language: "pt", category_ids: ["uuid1", "uuid2"]])
      %Forka.Games.GameState{
        id: "550e8400-e29b-41d4-a716-446655440000",
        name: "Jogo Divertido",
        max_players: 4,
        status: :lobby,
        game_words: %{},
        game_players: %{},
        current_game_word_index: nil,
        current_game_player_index: nil,
        word_options: [language: "pt", category_ids: ["uuid1", "uuid2"]]
      }
  """
  @dialyzer {:no_opaque, new: 3, new: 4}
  @spec new(Player.t(), String.t(), integer(), keyword()) :: GameState.t()
  def new(%Player{} = owner, name, max_players, opts \\ [])
      when is_binary(name) and is_integer(max_players) do
    word_options = Keyword.get(opts, :word_options, language: "en")

    %GameState{
      id: UUID.uuid4(),
      name: name,
      owner: owner,
      max_players: max_players,
      word_options: word_options
    }
  end

  @doc """
  Adds a player to the game state while in lobby state.

  ## Parameters
    - game_state: The GameState struct
    - player: The Player struct to be added

  ## Returns
  - `{:ok, game_state}` if player was successfully added
  - `{:error, :maximum_players}` if game state already has maximum number of players
  - `{:error, :game_already_started}` if game state is not in lobby state
  - `{:error, :game_archived}` if game state is archived

  The player is converted to a GamePlayer and added to the game state's game_players map.
  """
  @spec join_game(GameState.t(), Player.t()) ::
          {:ok, GameState.t()}
          | {:error, :maximum_players | :game_archived | :game_already_started}
  def join_game(%GameState{status: :lobby} = game_state, %Player{} = player),
    do: seat_player(game_state, GamePlayer.new(player))

  def join_game(%GameState{status: :archived}, %Player{}), do: {:error, :game_archived}

  def join_game(_game_state, %Player{}), do: {:error, :game_already_started}

  @doc """
  Evaluates joining a room for a player, distinguishing a new join from an existing participant.
  """
  @spec join_room(GameState.t(), Player.t()) ::
          {:ok, :joined | :already_joined | :returning_participant, GameState.t()}
          | {:error, :maximum_players | :game_already_started | :game_ended | :game_archived}
  def join_room(%GameState{status: :archived}, %Player{}), do: {:error, :game_archived}

  def join_room(
        %GameState{status: :lobby} = game_state,
        %Player{} = player
      ) do
    if participant?(game_state, player.id) do
      {:ok, :already_joined, game_state}
    else
      case join_game(game_state, player) do
        {:ok, updated} -> {:ok, :joined, updated}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def join_room(
        %GameState{status: status} = game_state,
        %Player{} = player
      )
      when status in [:playing, :finished, :game_over] do
    if participant?(game_state, player.id) do
      {:ok, :returning_participant, game_state}
    else
      case status do
        :playing -> {:error, :game_already_started}
        _ended -> {:error, :game_ended}
      end
    end
  end

  defp seat_player(%GameState{game_players: game_players} = game_state, %GamePlayer{} = seat) do
    new_game_players = add_game_player_to_map(game_players, seat)

    if map_size(new_game_players) <= game_state.max_players do
      new_game_state =
        %{game_state | game_players: new_game_players}
        |> increment_tick()
        |> push_event(:player_joined, seat.player)

      {:ok, new_game_state}
    else
      {:error, :maximum_players}
    end
  end

  defp add_game_player_to_map(%{} = game_players, %GamePlayer{} = seat) do
    (Map.values(game_players) ++ [seat])
    |> Enum.uniq_by(& &1.player.id)
    |> indexed_map()
  end

  @doc """
  Admits a guest to the room, or returns the guest who already holds `browser_hash`.

  `name` is the result of `Forka.Games.GuestName.parse/1`. A new guest needs a lobby with a
  free seat, and sees those refusals before a name refusal; a returning claim resumes its
  seat in any phase, unchanged. Archived rooms refuse everyone. Returns the guest's room
  actor id and the new state.
  """
  @spec join_guest(
          GameState.t(),
          binary(),
          Ecto.UUID.t(),
          {:ok, String.t()} | {:error, :invalid_guest_name}
        ) ::
          {:ok, Ecto.UUID.t(), GameState.t()}
          | {:error,
             :game_archived
             | :game_already_started
             | :game_ended
             | :maximum_players
             | :invalid_guest_name
             | :guest_name_taken}
  def join_guest(%GameState{status: :archived}, _hash, _guest_id, _name),
    do: {:error, :game_archived}

  def join_guest(%GameState{} = game_state, hash, guest_id, name)
      when is_binary(hash) and is_binary(guest_id) do
    case find_guest_seat(game_state, hash) do
      %GamePlayer{guest_id: existing_id} -> {:ok, existing_id, game_state}
      nil -> admit_guest(game_state, hash, guest_id, name)
    end
  end

  defp admit_guest(%GameState{status: :lobby} = game_state, hash, guest_id, name) do
    with :ok <- ensure_open_seat(game_state),
         {:ok, display_name} <- name,
         :ok <- ensure_name_free(game_state, display_name),
         {:ok, seated} <-
           seat_player(game_state, GamePlayer.new_guest(guest_id, display_name, hash)) do
      {:ok, guest_id, seated}
    end
  end

  defp admit_guest(%GameState{status: :playing}, _hash, _guest_id, _name),
    do: {:error, :game_already_started}

  defp admit_guest(%GameState{}, _hash, _guest_id, _name), do: {:error, :game_ended}

  defp find_guest_seat(%GameState{game_players: game_players}, hash) do
    Enum.find_value(game_players, fn
      {_pos, %GamePlayer{guest_browser_hash: ^hash} = seat} -> seat
      _entry -> nil
    end)
  end

  defp ensure_open_seat(%GameState{game_players: game_players, max_players: max_players}) do
    if map_size(game_players) < max_players, do: :ok, else: {:error, :maximum_players}
  end

  defp ensure_name_free(%GameState{game_players: game_players}, display_name) do
    wanted = GuestName.key(display_name)

    if Enum.any?(game_players, fn {_pos, gp} -> GuestName.key(gp.player.username) == wanted end),
      do: {:error, :guest_name_taken},
      else: :ok
  end

  @type leave_consequence :: :archive | {:handoff, Ecto.UUID.t()}

  @doc """
  Removes a participating player from the game state while in lobby state.

  When the leaving player is the current owner and other players remain,
  ownership transfers automatically to the remaining account with the lowest seat
  position, or to the lowest guest seat when only guests remain. When the last player leaves, the room is archived on the same tick.

  ## Parameters
    - game_state: The GameState struct
    - player_id: The ID of the participating player to remove
    - opts: Optional keyword list:
      - `:confirm` (`:archive | {:handoff, Ecto.UUID.t()} | false`): when `opts` is
        non-empty, leaving as the current owner succeeds only when `:confirm` matches
        the actual consequence (`:archive` or `{:handoff, target_player_id}`); otherwise
        returns `{:error, :confirmation_required}` without mutating state

  ## Returns
    - `{:ok, game_state}` if the player was successfully removed
    - `{:error, :game_archived}` if the game state is archived
    - `{:error, :not_a_participant}` if the player is not seated in the game
    - `{:error, :game_already_started}` if the game state is not in lobby state
    - `{:error, :confirmation_required}` if owner confirmation is missing or mismatches
  """
  @spec leave_game(GameState.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, GameState.t()}
          | {:error,
             :game_archived
             | :not_a_participant
             | :game_already_started
             | :confirmation_required}
  def leave_game(game_state, player_id, opts \\ [])

  def leave_game(%GameState{status: :archived}, player_id, opts)
      when is_binary(player_id) and is_list(opts),
      do: {:error, :game_archived}

  def leave_game(%GameState{} = game_state, player_id, opts)
      when is_binary(player_id) and is_list(opts) do
    case find_game_player_by_id(game_state, player_id) do
      nil ->
        {:error, :not_a_participant}

      {_idx, %{player: left_player}} when game_state.status == :lobby ->
        handle_lobby_leave(game_state, player_id, left_player, opts)

      {_idx, _game_player} ->
        {:error, :game_already_started}
    end
  end

  defp handle_lobby_leave(game_state, player_id, left_player, opts) do
    new_game_players = remove_game_player(game_state.game_players, player_id)

    if owner_leaving?(game_state, player_id) and
         not leave_confirmed?(owner_leave_consequence(new_game_players), opts) do
      {:error, :confirmation_required}
    else
      new_game_state =
        %{game_state | game_players: new_game_players}
        |> increment_tick()
        |> push_event(:player_left, left_player)
        |> handle_post_leave(left_player)

      {:ok, new_game_state}
    end
  end

  defp leave_confirmed?(_actual_consequence, []), do: true

  defp leave_confirmed?(actual_consequence, opts) do
    case Keyword.fetch(opts, :confirm) do
      {:ok, confirmed} -> confirmed == actual_consequence
      :error -> false
    end
  end

  defp owner_leave_consequence(remaining_players) do
    case next_owner(remaining_players) do
      nil -> :archive
      %{id: next_owner_id} -> {:handoff, next_owner_id}
    end
  end

  # The first account seat, else the first guest seat: a guest never takes the room while an
  # account remains.
  defp next_owner(game_players) do
    case Enum.min_by(game_players, fn {pos, gp} -> {gp.player.guest?, pos} end, fn -> nil end) do
      {_pos, %{player: player}} -> player
      nil -> nil
    end
  end

  defp owner_leaving?(%GameState{owner: %{id: owner_id}}, player_id), do: owner_id == player_id
  defp owner_leaving?(_game_state, _player_id), do: false

  defp remove_game_player(game_players, player_id) do
    game_players
    |> Enum.sort_by(fn {pos, _gp} -> pos end)
    |> Enum.map(fn {_pos, gp} -> gp end)
    |> Enum.reject(&(&1.player.id == player_id))
    |> indexed_map()
  end

  defp handle_post_leave(%GameState{game_players: game_players} = game_state, _left_player)
       when map_size(game_players) == 0 do
    do_archive(game_state)
  end

  defp handle_post_leave(
         %GameState{owner: %{id: owner_id}, game_players: game_players} = game_state,
         %{id: left_id}
       )
       when owner_id == left_id do
    new_owner = next_owner(game_players)

    %{game_state | owner: new_owner}
    |> push_event(:ownership_transferred_to, %{
      from_player_id: left_id,
      to_player_id: new_owner.id
    })
  end

  defp handle_post_leave(%GameState{} = game_state, _left_player), do: game_state

  @doc """
  Sets the words for the game state.

  ## Parameters
    - game_state: The GameState struct to update
    - words: List of words to add to the game state

  ## Returns
    - A GameState struct with game_words set if the game is in lobby state
    - The unchanged game_state if the game is not in lobby state
  """
  @spec set_words(GameState.t(), [Word.t()]) :: GameState.t()
  def set_words(%GameState{status: :lobby} = game_state, words) when is_list(words) do
    new_game_words =
      words
      |> Enum.filter(&Word.playable?/1)
      |> Enum.uniq_by(&Word.normalized_key/1)
      |> indexed_map(&GameWord.new/1)

    %{game_state | game_words: new_game_words}
    |> increment_tick()
    |> push_event(:words_set, %{count: map_size(new_game_words)})
  end

  def set_words(%GameState{} = game_state, words) when is_list(words),
    do: game_state

  @doc """
  Orders the seated players in a lobby game according to `ordered_player_ids`.

  Returns `game_state` unchanged when the game is not in `:lobby` or when
  `ordered_player_ids` does not contain every seated player exactly once.
  """
  @spec shuffle_players(GameState.t(), [Ecto.UUID.t()]) :: GameState.t()
  def shuffle_players(
        %GameState{game_players: game_players, status: :lobby} = game_state,
        ordered_player_ids
      )
      when is_list(ordered_player_ids) do
    by_id = Map.new(game_players, fn {_pos, gp} -> {gp.player.id, gp} end)

    ordered_players =
      ordered_player_ids
      |> Enum.uniq()
      |> Enum.flat_map(fn id ->
        case Map.fetch(by_id, id) do
          {:ok, gp} -> [gp]
          :error -> []
        end
      end)

    if length(ordered_player_ids) == map_size(game_players) and
         length(ordered_players) == map_size(game_players) do
      %{game_state | game_players: indexed_map(ordered_players)}
      |> increment_tick()
      |> push_event(:players_shuffled)
    else
      game_state
    end
  end

  def shuffle_players(%GameState{} = game_state, ordered_player_ids)
      when is_list(ordered_player_ids),
      do: game_state

  @doc "Checks whether `actor_id` is allowed to start `game_state`."
  @spec authorize_start(GameState.t(), Ecto.UUID.t()) ::
          :ok | {:error, :game_archived | :unauthorized | :game_already_initialized}
  def authorize_start(%GameState{status: :archived}, actor_id) when is_binary(actor_id),
    do: {:error, :game_archived}

  def authorize_start(%GameState{} = game_state, actor_id) when is_binary(actor_id) do
    with :ok <- authorize_owner(game_state, actor_id) do
      if game_state.status == :lobby do
        :ok
      else
        {:error, :game_already_initialized}
      end
    end
  end

  @doc """
  Validates whether `game_state` has `:lobby` status and a roster size within
  `min_players_allowed/0`..`min(max_players, max_players_allowed/0)`.
  """
  @spec validate_start_roster(GameState.t()) ::
          :ok
          | {:error,
             :game_archived | :game_already_initialized | :game_not_ready | :too_many_players}
  def validate_start_roster(%GameState{status: :archived}), do: {:error, :game_archived}

  def validate_start_roster(%GameState{status: status}) when status != :lobby,
    do: {:error, :game_already_initialized}

  def validate_start_roster(%GameState{game_players: game_players, max_players: max_players}) do
    player_count = map_size(game_players)
    effective_max = effective_max_players(max_players)

    cond do
      player_count < @min_players_allowed -> {:error, :game_not_ready}
      player_count > effective_max -> {:error, :too_many_players}
      true -> :ok
    end
  end

  @doc """
  Initializes a lobby game for `actor_id`, transitioning it to playing state.

  Requires `actor_id` to be the owner, `:lobby` status, between 2 and
  `min(max_players, 6)` players, and at least two distinct playable words per player.
  """
  @spec start_game(GameState.t(), Ecto.UUID.t()) ::
          {:ok, GameState.t()} | {:error, :unauthorized | start_error()}
  def start_game(%GameState{} = game_state, actor_id) when is_binary(actor_id) do
    with :ok <- authorize_start(game_state, actor_id),
         :ok <- validate_start_roster(game_state),
         :ok <- validate_start_words(game_state) do
      first_opener_id =
        case Map.get(game_state.game_players, 0) do
          %{player: %{id: id}} -> id
          _ -> nil
        end

      new_game_state =
        %{
          game_state
          | current_game_word_index: 0,
            current_game_player_index: 0,
            current_word_opener_index: 0,
            status: :playing
        }
        |> increment_tick()
        |> push_event(:game_started, %{opener_id: first_opener_id, opener_index: 0})

      {:ok, new_game_state}
    end
  end

  defp validate_start_words(%GameState{game_players: game_players, game_words: game_words}) do
    required = required_words_for_players(map_size(game_players))
    available = count_distinct_playable_game_words(game_words)

    if available >= required do
      :ok
    else
      {:error, {:insufficient_words, %{available: available, required: required}}}
    end
  end

  defp count_distinct_playable_game_words(game_words) when is_map(game_words) do
    game_words
    |> Map.values()
    |> Enum.map(& &1.word)
    |> Enum.filter(&Word.playable?/1)
    |> Enum.map(&Word.normalized_key/1)
    |> Enum.uniq()
    |> length()
  end

  defp effective_max_players(max_players)
       when is_integer(max_players) and max_players >= @min_players_allowed do
    min(max_players, @max_players_allowed)
  end

  defp effective_max_players(_max_players), do: @max_players_allowed

  defp indexed_map(enum, transform \\ & &1) do
    enum
    |> Enum.with_index()
    |> Map.new(fn {value, key} -> {key, transform.(value)} end)
  end

  @doc """
  Makes a guess for the current word in the game.

  This function processes a player's guess for the current word, updating the game state
  accordingly. It validates that it's the player's turn and the game is in a valid state
  for guessing.

  ## Parameters
    - game_state: The GameState struct representing the current state of the game
    - player_id: The ID of the player making the guess (not the Player struct)
    - letter: A single character string representing the letter being guessed
    - word_number: The 1-based number of the word the guess was made on; `nil` skips the check
    - now: The explicit `DateTime` timestamp supplied by the caller

  ## Returns
    - `{:ok, updated_game}`: If the guess is processed successfully
    - `{:error, reason}`: If the guess cannot be processed. Possible reasons:
      - `:not_a_participant`: The player attempting to guess is not seated in the game
      - `:not_player_turn`: The player attempting to guess is not the current player
      - `:game_not_playing`: The game is not in playing state
      - `:letter_already_guessed`: The letter has already been guessed for this word
      - `:word_changed`: The guess names a word that is no longer the current one
      - `:game_archived`: The game is archived and cannot be modified
  """
  @spec guess(GameState.t(), Ecto.UUID.t(), String.t(), DateTime.t()) ::
          {:ok, GameState.t()}
          | {:error,
             :not_a_participant
             | :not_player_turn
             | :game_archived
             | :game_not_playing
             | :word_changed
             | :letter_already_guessed}
  @spec guess(GameState.t(), Ecto.UUID.t(), String.t(), pos_integer() | nil, DateTime.t()) ::
          {:ok, GameState.t()}
          | {:error,
             :not_a_participant
             | :not_player_turn
             | :game_archived
             | :game_not_playing
             | :word_changed
             | :letter_already_guessed}
  defdelegate guess(game_state, player_id, letter, word_number \\ nil, now), to: GameLogic

  @doc """
  Makes a player give up in the game state, updating their status to :dead and setting lives to 0.

  ## Parameters
    - game_state: The GameState struct to update
    - player_id: The ID of the player that is giving up

  ## Returns
    - `{:ok, updated_game_state}` if player successfully gave up
    - `{:error, :not_a_participant}` if player is not seated in the game state
    - `{:error, :player_already_out}` if the player is already out
    - `{:error, :game_not_playing}` if the game is not in playing state
    - `{:error, :game_archived}` if the game is archived and cannot be modified
  """
  @spec give_up_game(GameState.t(), Ecto.UUID.t()) ::
          {:ok, GameState.t()}
          | {:error,
             :not_a_participant | :game_archived | :game_not_playing | :player_already_out}
  defdelegate give_up_game(game_state, player_id), to: GameLogic

  @doc "Sets, keeps, pauses or clears the running turn's deadline after a change. See `TurnTimer.refresh_deadline/3`."
  @spec refresh_turn_deadline(GameState.t(), GameState.t(), DateTime.t()) :: GameState.t()
  defdelegate refresh_turn_deadline(previous, updated, now), to: TurnTimer, as: :refresh_deadline

  @doc "Ends a turn whose countdown ran out. See `GameLogic.time_out_turn/3`."
  @spec time_out_turn(GameState.t(), DateTime.t() | nil, DateTime.t()) ::
          {:ok, GameState.t()} | {:error, :stale | :not_due}
  defdelegate time_out_turn(game_state, deadline, now), to: GameLogic

  @doc "Decides a guess against the running turn's deadline. See `GameLogic.guess_in_time/5`."
  @spec guess_in_time(GameState.t(), Ecto.UUID.t(), String.t(), pos_integer() | nil, DateTime.t()) ::
          {:ok, GameState.t()} | {:timed_out, GameState.t()} | {:error, atom()}
  defdelegate guess_in_time(game_state, player_id, letter, word_number, now), to: GameLogic

  @doc "Says what a loaded room does with its countdown. See `TurnTimer.check/2`."
  @spec check_turn_timer(GameState.t(), DateTime.t()) :: TurnTimer.check_result()
  defdelegate check_turn_timer(game_state, now), to: TurnTimer, as: :check

  @doc "True when the missed-turn streak reached the pause point. See `TurnTimer.pause_point?/1`."
  @spec turn_timer_paused?(GameState.t()) :: boolean()
  defdelegate turn_timer_paused?(game_state), to: TurnTimer, as: :pause_point?

  @doc "Marks offline the seated players not in `online_ids`. See `TurnTimer.put_offline/2`."
  @spec put_offline_players(GameState.t(), [Ecto.UUID.t()]) :: GameState.t()
  defdelegate put_offline_players(game_state, online_ids), to: TurnTimer, as: :put_offline

  @doc """
  Gets the current player in the game.

  ## Parameters
  - game_state: The current state of the game.

  ## Returns
  - current_player: The current player in the game.
  """
  @spec get_current_player(GameState.t()) :: Player.t() | Ecto.Association.NotLoaded.t() | nil
  defdelegate get_current_player(game_state), to: GameLogic

  @doc """
  Converts a GameState to a GameSummary.

  This function creates a safe representation of the game state that can be shared with players,
  containing only non-sensitive information. The GameSummary includes details like players,
  current player's turn, guesses made, remaining words, and game status, while hiding
  sensitive information like the actual words being guessed.

  ## Parameters
    - game_state: The GameState struct to convert

  ## Returns
    - A GameSummary struct containing shareable game information
  """
  @spec to_game_summary(GameState.t(), keyword()) :: GameSummary.t()
  def to_game_summary(%GameState{} = game_state, opts \\ []),
    do: GameSummary.from_game_state(game_state, opts)

  @doc """
  Archives a game, marking it as completed and no longer active.

  This function changes the game status to :archived, which indicates the game has ended
  and is no longer playable. This is useful when all players have given up or when
  the game has been completed.

  Once a game is archived, it cannot be modified in any way.

  ## Parameters
    - game_state: The GameState struct to archive

  ## Returns
    - {:ok, updated_game_state} if the game was successfully archived
    - {:error, :game_in_progress} if the game is still in playing status
  """
  @spec archive_game(GameState.t()) :: {:ok, GameState.t()} | {:error, :game_in_progress}
  def archive_game(%GameState{status: :playing} = _game_state) do
    {:error, :game_in_progress}
  end

  def archive_game(%GameState{} = game_state) do
    new_game_state =
      game_state
      |> increment_tick()
      |> do_archive()

    {:ok, new_game_state}
  end

  defp do_archive(%GameState{} = game_state) do
    %GameState{game_state | status: :archived}
    |> push_event(:game_archived)
  end

  @doc "Archives a non-playing, non-archived game when requested by its owner."
  @spec archive_game(GameState.t(), Ecto.UUID.t()) ::
          {:ok, GameState.t()} | {:error, :game_archived | :unauthorized | :game_in_progress}
  def archive_game(%GameState{status: :archived}, actor_id) when is_binary(actor_id),
    do: {:error, :game_archived}

  def archive_game(%GameState{} = game_state, actor_id) when is_binary(actor_id) do
    with :ok <- authorize_owner(game_state, actor_id) do
      archive_game(game_state)
    end
  end

  @doc "Checks whether `actor_id` is allowed to restart `game_state`."
  @spec authorize_restart(GameState.t(), Ecto.UUID.t()) ::
          :ok | {:error, :game_archived | :unauthorized | :game_in_progress}
  def authorize_restart(%GameState{status: :archived}, actor_id) when is_binary(actor_id),
    do: {:error, :game_archived}

  def authorize_restart(%GameState{} = game_state, actor_id) when is_binary(actor_id) do
    with :ok <- authorize_owner(game_state, actor_id) do
      if game_state.status == :playing, do: {:error, :game_in_progress}, else: :ok
    end
  end

  @doc """
  Restarts a non-playing, non-archived game back to lobby when requested by its owner,
  applying the one-room check against `seated_elsewhere` (`player_id => active_game_id`).
  `now` stamps every event the restart pushes: the rules never read the clock.

  Refuses with `{:error, {:already_seated, game_id}}` if the owner holds another active room.
  Drops any non-owner participant present in `seated_elsewhere`, compacts remaining seats,
  resets scores to `0` and ropes to `6` (`:alive`), clears words and indices, and pushes
  `:player_left` (for dropped players) plus `:game_restarted` on the new tick.
  """
  @spec restart_game(
          GameState.t(),
          Ecto.UUID.t(),
          %{Ecto.UUID.t() => Ecto.UUID.t()},
          DateTime.t()
        ) ::
          {:ok, GameState.t()}
          | {:error,
             :game_archived
             | :unauthorized
             | :game_in_progress
             | {:already_seated, Ecto.UUID.t()}}
  def restart_game(%GameState{} = game_state, actor_id, seated_elsewhere, %DateTime{} = now)
      when is_binary(actor_id) and is_map(seated_elsewhere) do
    with :ok <- authorize_restart(game_state, actor_id),
         :ok <- ensure_owner_free_seat(game_state.owner.id, seated_elsewhere) do
      do_restart_game(game_state, seated_elsewhere, now)
    end
  end

  defp ensure_owner_free_seat(owner_id, seated_elsewhere) do
    case Map.fetch(seated_elsewhere, owner_id) do
      {:ok, seat_id} -> {:error, {:already_seated, seat_id}}
      :error -> :ok
    end
  end

  defp do_restart_game(%GameState{} = game_state, seated_elsewhere, now) do
    {dropped_entries, kept_entries} =
      game_state.game_players
      |> Enum.sort_by(fn {pos, _gp} -> pos end)
      |> Enum.split_with(fn {_pos, gp} -> Map.has_key?(seated_elsewhere, gp.player.id) end)

    updated_players =
      kept_entries
      |> Enum.map(fn {_pos, gp} -> %{GamePlayer.reset_lives(gp) | score: 0} end)
      |> indexed_map()

    new_game_state =
      %GameState{
        game_state
        | status: :lobby,
          game_players: updated_players,
          current_game_player_index: nil,
          current_game_word_index: nil,
          current_word_opener_index: nil,
          game_words: %{}
      }
      |> increment_tick()
      |> push_dropped_player_events(dropped_entries, now)
      |> push_event_at(:game_restarted, nil, now)

    {:ok, new_game_state}
  end

  @doc """
  Transfers ownership to a participating player when requested by the current owner.

  By default, transfers are allowed in any non-archived phase. Pass `lobby_only: true`
  to restrict transfers to `:lobby` status, returning `{:error, :game_not_in_lobby}` once
  the match has started or ended.
  """
  @spec transfer_ownership_to_player(GameState.t(), Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, GameState.t()}
          | {:error,
             :game_archived
             | :unauthorized
             | :game_not_in_lobby
             | :already_owner
             | :ineligible_owner
             | :player_not_found}
  def transfer_ownership_to_player(game_state, actor_id, target_player_id, opts \\ [])

  def transfer_ownership_to_player(
        %GameState{status: :archived},
        actor_id,
        target_player_id,
        opts
      )
      when is_binary(actor_id) and is_binary(target_player_id) and is_list(opts),
      do: {:error, :game_archived}

  def transfer_ownership_to_player(
        %GameState{} = game_state,
        actor_id,
        target_player_id,
        opts
      )
      when is_binary(actor_id) and is_binary(target_player_id) and is_list(opts) do
    with :ok <- authorize_owner(game_state, actor_id),
         :ok <- validate_transfer_phase(game_state, opts) do
      do_transfer_ownership(game_state, target_player_id)
    end
  end

  defp validate_transfer_phase(%GameState{status: :lobby}, _opts), do: :ok

  defp validate_transfer_phase(%GameState{}, opts) do
    if Keyword.get(opts, :lobby_only, false) do
      {:error, :game_not_in_lobby}
    else
      :ok
    end
  end

  defp do_transfer_ownership(%GameState{owner: %{id: owner_id}}, target_player_id)
       when owner_id == target_player_id,
       do: {:error, :already_owner}

  defp do_transfer_ownership(%GameState{} = game_state, target_player_id) do
    case find_game_player_by_id(game_state, target_player_id) do
      nil ->
        {:error, :player_not_found}

      {_idx, %{player: %{guest?: true}}} ->
        {:error, :ineligible_owner}

      {_idx, %{player: new_owner}} ->
        new_game_state =
          %GameState{game_state | owner: new_owner}
          |> increment_tick()
          |> push_event(:ownership_transferred_to, %{
            from_player_id: game_state.owner.id,
            to_player_id: new_owner.id
          })

        {:ok, new_game_state}
    end
  end

  @doc "Checks whether `actor_id` is allowed to update settings on `game_state`."
  @spec authorize_settings_update(GameState.t(), Ecto.UUID.t()) ::
          :ok | {:error, :unauthorized | :game_not_in_lobby}
  def authorize_settings_update(%GameState{owner: %{id: owner_id}}, actor_id)
      when actor_id != owner_id,
      do: {:error, :unauthorized}

  def authorize_settings_update(%GameState{owner: nil}, _actor_id),
    do: {:error, :unauthorized}

  def authorize_settings_update(%GameState{status: status}, _actor_id)
      when status != :lobby,
      do: {:error, :game_not_in_lobby}

  def authorize_settings_update(%GameState{status: :lobby}, _actor_id), do: :ok

  @doc "Applies validated room settings to a lobby game state owned by `actor_id`."
  @spec update_settings(GameState.t(), Ecto.UUID.t(), RoomSettings.t()) ::
          {:ok, GameState.t()}
          | {:error,
             :unauthorized
             | :game_not_in_lobby
             | :invalid_name
             | :invalid_max_players
             | :invalid_turn_seconds
             | :invalid_word_options}
  def update_settings(%GameState{} = game_state, actor_id, %RoomSettings{} = settings)
      when is_binary(actor_id) do
    with :ok <- authorize_settings_update(game_state, actor_id),
         :ok <- validate_settings_invariants(game_state, settings) do
      updated_game_state =
        game_state
        |> put_name(settings.name)
        |> put_max_players(settings.max_players)
        |> put_word_options(settings.word_options)
        |> put_turn_seconds(settings.turn_seconds)
        |> increment_tick()
        |> push_event(:settings_updated, settings_event_payload(settings))

      {:ok, updated_game_state}
    end
  end

  defp validate_settings_invariants(game_state, settings) do
    with :ok <- validate_name(settings.name),
         :ok <- validate_max_players(settings.max_players, game_state.game_players),
         :ok <- validate_turn_seconds(settings.turn_seconds) do
      validate_word_options(settings.word_options)
    end
  end

  defp validate_turn_seconds(seconds) do
    if is_nil(seconds) or seconds in TurnTimer.limits(),
      do: :ok,
      else: {:error, :invalid_turn_seconds}
  end

  defp validate_name(name) when is_binary(name) do
    trimmed_len = name |> String.trim() |> String.length()

    if trimmed_len in 1..RoomSettings.max_name_length() do
      :ok
    else
      {:error, :invalid_name}
    end
  end

  defp validate_name(_name), do: {:error, :invalid_name}

  defp validate_max_players(max_players, game_players)
       when is_integer(max_players) and max_players in @min_players_allowed..@max_players_allowed do
    if max_players >= map_size(game_players), do: :ok, else: {:error, :invalid_max_players}
  end

  defp validate_max_players(_max_players, _game_players), do: {:error, :invalid_max_players}

  defp validate_word_options(%WordOptions{language: lang, category_ids: ids})
       when is_list(ids) do
    if lang in WordOptions.supported_languages(), do: :ok, else: {:error, :invalid_word_options}
  end

  defp validate_word_options(_word_options), do: {:error, :invalid_word_options}

  defp put_name(%GameState{} = game_state, name),
    do: %GameState{game_state | name: String.trim(name)}

  defp put_max_players(%GameState{} = game_state, max_players),
    do: %GameState{game_state | max_players: max_players}

  defp put_word_options(%GameState{} = game_state, %WordOptions{} = word_options),
    do: %GameState{game_state | word_options: word_options}

  defp put_turn_seconds(%GameState{} = game_state, seconds),
    do: %GameState{game_state | turn_seconds: seconds}

  defp settings_event_payload(%RoomSettings{} = settings) do
    %{
      name: String.trim(settings.name),
      max_players: settings.max_players,
      turn_seconds: settings.turn_seconds,
      word_options: %{
        language: settings.word_options.language,
        category_ids: settings.word_options.category_ids
      }
    }
  end

  @doc false
  @spec min_players_allowed() :: 2
  def min_players_allowed, do: @min_players_allowed

  @doc false
  @spec max_players_allowed() :: 6
  def max_players_allowed, do: @max_players_allowed

  @doc "Returns the number of distinct playable words required per player."
  @spec words_per_player() :: 2
  def words_per_player, do: @words_per_player

  @doc "Returns the minimum number of distinct playable words required to start a match."
  @spec required_words_for_players(non_neg_integer()) :: pos_integer()
  def required_words_for_players(player_count)
      when is_integer(player_count) and player_count >= 0 do
    max(player_count, @min_players_allowed) * @words_per_player
  end

  @doc """
  Reconciles a game state against the list of player IDs that still exist in persistence.

  In a `:lobby` or `:playing` room, drops seated players whose accounts were deleted,
  compacts remaining seats in seat order, archives the room whenever a removal or missing
  owner leaves zero seated players, and resolves an absent or deleted owner by promoting
  seat `0`. A `:finished` or `:game_over` room keeps every seat; only a missing owner is
  resolved. Returns `:unchanged` when no repair is needed or the room is already
  `:archived`.
  """
  @spec reconcile_missing_players(GameState.t(), [Ecto.UUID.t()]) ::
          :unchanged | {:changed, GameState.t()}
  def reconcile_missing_players(%GameState{status: :archived}, existing_player_ids)
      when is_list(existing_player_ids),
      do: :unchanged

  # A finished Match keeps its players (MAX-88): no seat is dropped, only a room with no
  # owner at all (old data) gets one.
  def reconcile_missing_players(%GameState{status: status} = game_state, existing_player_ids)
      when status in [:finished, :game_over] and is_list(existing_player_ids),
      do: do_reconcile_missing_players(game_state, referenced_player_ids(game_state))

  def reconcile_missing_players(%GameState{} = game_state, existing_player_ids)
      when is_list(existing_player_ids),
      do: do_reconcile_missing_players(game_state, existing_player_ids)

  defp do_reconcile_missing_players(%GameState{} = game_state, existing_player_ids) do
    existing_set = MapSet.new(existing_player_ids)
    {kept_entries, removed_entries} = split_seats(game_state, existing_set)
    owner_missing? = owner_missing?(game_state, existing_set, kept_entries)

    if removed_entries == [] and not owner_missing? do
      :unchanged
    else
      {:changed, apply_reconciliation(game_state, kept_entries, removed_entries, owner_missing?)}
    end
  end

  defp split_seats(%GameState{game_players: game_players}, existing_set) do
    game_players
    |> Enum.sort_by(fn {pos, _gp} -> pos end)
    |> Enum.split_with(fn {_pos, gp} ->
      gp.player.guest? or MapSet.member?(existing_set, gp.player.id)
    end)
  end

  defp owner_missing?(%GameState{owner: nil}, _existing_set, _kept_entries), do: true

  defp owner_missing?(%GameState{owner: %{guest?: true, id: id}}, _existing_set, kept_entries),
    do: not Enum.any?(kept_entries, fn {_pos, gp} -> gp.player.id == id end)

  defp owner_missing?(%GameState{owner: owner}, existing_set, _kept_entries),
    do: not MapSet.member?(existing_set, owner.id)

  defp apply_reconciliation(game_state, kept_entries, removed_entries, owner_missing?) do
    removed_ids = Enum.map(removed_entries, fn {_pos, gp} -> gp.player.id end)
    previous_owner_id = game_state.owner && game_state.owner.id
    turn_ctx = %{player_id: current_turn_player_id(game_state)}
    finisher_ids = removed_finisher_ids(removed_ids, owner_missing?, previous_owner_id)
    opener_cursor = remapped_word_opener(game_state, kept_entries)

    %{
      game_state
      | game_players: kept_entries |> Enum.map(&elem(&1, 1)) |> indexed_map(),
        current_word_opener_index:
          if(opener_cursor,
            do: opener_cursor.opener_index,
            else: game_state.current_word_opener_index
          )
    }
    |> clear_removed_word_finishers(finisher_ids)
    |> increment_tick()
    |> push_removed_player_events(removed_entries, opener_cursor)
    |> reconcile_owner_and_status(owner_missing?, previous_owner_id, turn_ctx)
  end

  defp remapped_word_opener(%GameState{status: :playing}, []), do: nil

  defp remapped_word_opener(
         %GameState{status: :playing, current_word_opener_index: old_opener_idx},
         [_ | _] = kept_entries
       )
       when is_integer(old_opener_idx) do
    count = Enum.count(kept_entries, fn {pos, _gp} -> pos <= old_opener_idx end)
    new_idx = Integer.mod(count - 1, length(kept_entries))
    {_old_pos, gp} = Enum.at(kept_entries, new_idx)
    %{opener_id: gp.player.id, opener_index: new_idx}
  end

  defp remapped_word_opener(%GameState{status: status}, _kept_entries)
       when status != :playing,
       do: nil

  defp removed_finisher_ids(removed_ids, true, previous_owner_id)
       when is_binary(previous_owner_id),
       do: Enum.uniq([previous_owner_id | removed_ids])

  defp removed_finisher_ids(removed_ids, _owner_missing?, _previous_owner_id), do: removed_ids

  @doc """
  Removes `player_id` from `game_state` from a room in the lobby or in play, reusing
  `reconcile_missing_players/2` for seat compaction, ownership handoff, archival when
  empty, word finishers, turn realignment, and game over.

  Returns `:unchanged` when the room is `:finished`, `:game_over` or `:archived`, or
  `player_id` is neither the owner nor seated in the room.
  """
  @spec remove_player(GameState.t(), Ecto.UUID.t()) :: :unchanged | {:changed, GameState.t()}
  def remove_player(%GameState{status: status}, player_id)
      when status in [:archived, :finished, :game_over] and is_binary(player_id),
      do: :unchanged

  def remove_player(%GameState{} = game_state, player_id) when is_binary(player_id) do
    remaining_ids =
      game_state
      |> referenced_player_ids()
      |> Enum.reject(&(&1 == player_id))

    reconcile_missing_players(game_state, remaining_ids)
  end

  defp referenced_player_ids(%GameState{owner: owner, game_players: game_players}) do
    seated_ids = for {_idx, %{player: %{guest?: false} = p}} <- game_players, do: p.id

    case owner do
      %{id: owner_id, guest?: false} when is_binary(owner_id) ->
        Enum.uniq([owner_id | seated_ids])

      _ ->
        Enum.uniq(seated_ids)
    end
  end

  # A player removed from a room in play no longer counts as a word's closer in that Match.
  defp clear_removed_word_finishers(%GameState{} = game_state, []), do: game_state

  defp clear_removed_word_finishers(%GameState{game_words: game_words} = game_state, removed_ids) do
    cleared =
      Map.new(game_words, fn {idx, game_word} ->
        if game_word.finished_by_id in removed_ids do
          {idx, %{game_word | finished_by_id: nil}}
        else
          {idx, game_word}
        end
      end)

    %{game_state | game_words: cleared}
  end

  defp push_dropped_player_events(game_state, dropped_entries, now) do
    Enum.reduce(
      dropped_entries,
      game_state,
      &push_event_at(&2, :player_left, elem(&1, 1).player, now)
    )
  end

  defp push_removed_player_events(game_state, removed_entries, nil) do
    Enum.reduce(removed_entries, game_state, fn {_pos, gp}, acc ->
      push_event(acc, :player_left, gp.player)
    end)
  end

  defp push_removed_player_events(
         game_state,
         removed_entries,
         %{opener_id: opener_id, opener_index: opener_index}
       ) do
    Enum.reduce(removed_entries, game_state, fn {_pos, gp}, acc ->
      push_event(acc, :player_left, %{
        player_id: gp.player.id,
        opener_id: opener_id,
        opener_index: opener_index
      })
    end)
  end

  defp reconcile_owner_and_status(
         %GameState{game_players: remaining_players} = game_state,
         owner_missing?,
         _previous_owner_id,
         _turn_ctx
       )
       when map_size(remaining_players) == 0 do
    %{
      game_state
      | owner: if(owner_missing?, do: nil, else: game_state.owner),
        current_game_word_index: nil,
        current_game_player_index: nil,
        current_word_opener_index: nil
    }
    |> do_archive()
  end

  defp reconcile_owner_and_status(
         %GameState{game_players: remaining_players} = game_state,
         true,
         previous_owner_id,
         turn_ctx
       ) do
    new_owner = next_owner(remaining_players)

    %{game_state | owner: new_owner}
    |> push_event(:ownership_transferred_to, %{
      from_player_id: previous_owner_id,
      to_player_id: new_owner.id
    })
    |> realign_playing_turn(turn_ctx)
  end

  defp reconcile_owner_and_status(
         %GameState{} = game_state,
         false,
         _previous_owner_id,
         turn_ctx
       ) do
    realign_playing_turn(game_state, turn_ctx)
  end

  defp current_turn_player_id(%GameState{
         status: :playing,
         game_players: players,
         current_game_player_index: idx
       })
       when is_integer(idx) do
    case Map.get(players, idx) do
      %{player: %{id: id}} -> id
      _ -> nil
    end
  end

  defp current_turn_player_id(_game_state), do: nil

  defp realign_playing_turn(
         %GameState{status: :playing} = game_state,
         %{player_id: previous_turn_player_id}
       ) do
    preserved_index =
      if is_binary(previous_turn_player_id) do
        case find_game_player_by_id(game_state, previous_turn_player_id) do
          {new_idx, %{status: :alive}} -> new_idx
          _ -> nil
        end
      end

    next_alive_index =
      preserved_index ||
        game_state.game_players
        |> Enum.sort_by(fn {idx, _gp} -> idx end)
        |> Enum.find_value(fn
          {idx, %{status: :alive}} -> idx
          _ -> nil
        end)

    case next_alive_index do
      nil ->
        GameLogic.resolve_no_alive_players(game_state)

      idx ->
        %{game_state | current_game_player_index: idx}
    end
  end

  defp realign_playing_turn(game_state, _turn_ctx), do: game_state
end
