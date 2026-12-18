defmodule Forka.Games.Repository do
  @moduledoc "Loads and persists game state and dictionary words for the Games context. Player names come from Forka.Players.list_players_by_ids/1, read outside any transaction."

  import Ecto.Query

  alias Forka.Games.Core.GameState
  alias Forka.Games.RoomCode
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.Player
  alias Forka.Games.Schemas.Word
  alias Forka.Games.Schemas.WordOptions
  alias Forka.Players
  alias Forka.Repo
  alias Forka.Words
  alias Phoenix.PubSub

  @pubsub Forka.PubSub
  @topic "games"
  @code_attempts 5

  @doc """
  Returns a list of random words from the database.

  ## Parameters

    * `count` - The number of words to return (default: 5)
    * `opts` - Additional options:
      * `:language` - Filter words by category language (e.g., "en", "pt")
      * `:category_ids` - Filter words by specific category IDs (list)

  ## Examples

      iex> get_random_words(3)
      [%{text: "dog", hint: "Barks", category: "Animals", language: "en"}, ...]

      iex> get_random_words(5, language: "en")
      [%{text: "blue", hint: "Color of the sky", category: "Colors", language: "en"}, ...]

      iex> get_random_words(2, category_ids: ["uuid1", "uuid2"])
      [%{text: "cat", hint: "Meows", category: "Animals", language: "en"}, ...]

  ## Returns

  A list of Word structs with text, hint, category, and language fields.
  Returns fewer words than requested if not enough words match the filters.
  """
  @spec get_random_words(non_neg_integer(), WordOptions.t() | keyword() | map() | nil) :: [
          Word.t()
        ]
  def get_random_words(count \\ 5, word_options \\ %WordOptions{}) do
    %WordOptions{language: language, category_ids: category_ids} =
      WordOptions.normalize(word_options)

    Words.sample_distinct_playable_words(count,
      language: language,
      category_ids: category_ids
    )
    |> Enum.map(&Word.from_map/1)
  end

  @doc """
  Counts distinct playable dictionary words available for the given `word_options`.
  """
  @spec count_available_words(WordOptions.t() | keyword() | map() | nil) :: non_neg_integer()
  def count_available_words(word_options \\ %WordOptions{}) do
    %WordOptions{language: language, category_ids: category_ids} =
      WordOptions.normalize(word_options)

    Words.count_distinct_playable_words(
      language: language,
      category_ids: category_ids
    )
  end

  @doc """
  Returns the participant of the account player `id`, read through
  `Forka.Players.list_players_by_ids/1`, or `nil` when no such player exists or the account
  was deleted.
  """
  @spec get_player(Ecto.UUID.t()) :: Player.t() | nil
  def get_player(id) when is_binary(id) do
    case Players.list_players_by_ids([id]) do
      [%{deleted?: false, username: username}] -> %Player{id: id, username: username}
      _missing_or_deleted -> nil
    end
  end

  @doc "Returns the subset of `player_ids` whose accounts exist and are not deleted."
  @spec existing_player_ids([Ecto.UUID.t()]) :: [Ecto.UUID.t()]
  def existing_player_ids([]), do: []

  def existing_player_ids(player_ids) when is_list(player_ids) do
    player_ids
    |> Enum.uniq()
    |> Players.list_players_by_ids()
    |> Enum.reject(& &1.deleted?)
    |> Enum.map(& &1.id)
  end

  @doc "Returns distinct IDs of :lobby and :playing games where player_id is the owner or a seated player."
  @spec list_active_game_ids_for_player(Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def list_active_game_ids_for_player(player_id) when is_binary(player_id) do
    from(g in Game,
      left_join: gp in GamePlayer,
      on: gp.game_id == g.id and gp.player_id == ^player_id,
      where: g.status in [:lobby, :playing] and (g.owner_id == ^player_id or not is_nil(gp.id)),
      distinct: g.id,
      select: g.id
    )
    |> Repo.all()
  end

  @doc """
  Returns the ID of the newest `:lobby` or `:playing` game where `player_id` holds a seat,
  or `nil`. Pass `except: game_id` to ignore that game.
  """
  @spec seated_game_id(Ecto.UUID.t(), keyword()) :: Ecto.UUID.t() | nil
  def seated_game_id(player_id, opts \\ []) when is_binary(player_id) and is_list(opts) do
    query =
      from(gp in GamePlayer,
        join: g in Game,
        on: g.id == gp.game_id,
        where: gp.player_id == ^player_id and g.status in [:lobby, :playing],
        order_by: [desc: g.inserted_at, desc: g.id],
        limit: 1,
        select: g.id
      )

    case Keyword.get(opts, :except) do
      nil -> Repo.one(query)
      game_id -> query |> where([_gp, g], g.id != ^game_id) |> Repo.one()
    end
  end

  @doc """
  Returns the newest `:finished` or `:game_over` game since `since` where `player_id` is a
  non-owner seat, or `nil`.
  """
  @spec awaiting_rematch_game_id(Ecto.UUID.t(), DateTime.t()) :: Ecto.UUID.t() | nil
  def awaiting_rematch_game_id(player_id, %DateTime{} = since) when is_binary(player_id) do
    from(gp in GamePlayer,
      join: g in Game,
      on: g.id == gp.game_id,
      where:
        gp.player_id == ^player_id and (is_nil(g.owner_id) or g.owner_id != ^player_id) and
          g.status in [:finished, :game_over] and g.updated_at >= ^since,
      order_by: [desc: g.updated_at, desc: g.id],
      limit: 1,
      select: g.id
    )
    |> Repo.one()
  end

  @doc """
  Returns a map of `player_id => active_game_id` for each player in `player_ids` who holds a
  seat in another `:lobby` or `:playing` game (excluding `except_game_id`).
  """
  @spec seated_game_ids_for_players([Ecto.UUID.t()], Ecto.UUID.t()) ::
          %{Ecto.UUID.t() => Ecto.UUID.t()}
  def seated_game_ids_for_players([], except_game_id) when is_binary(except_game_id), do: %{}

  def seated_game_ids_for_players(player_ids, except_game_id)
      when is_list(player_ids) and is_binary(except_game_id) do
    ids = Enum.uniq(player_ids)

    from(gp in GamePlayer,
      join: g in Game,
      on: g.id == gp.game_id,
      where:
        gp.player_id in ^ids and
          g.id != ^except_game_id and
          g.status in [:lobby, :playing],
      order_by: [desc: g.inserted_at, desc: g.id],
      select: {gp.player_id, g.id}
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn {player_id, game_id}, acc ->
      Map.put_new(acc, player_id, game_id)
    end)
  end

  @doc """
  Returns `true` when `game_id` exists in persistence, is in the lobby or in play, and still
  references `player_id` as its owner or a seated player.
  """
  @spec player_active_in_game?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def player_active_in_game?(game_id, player_id)
      when is_binary(game_id) and is_binary(player_id) do
    from(g in Game,
      left_join: gp in GamePlayer,
      on: gp.game_id == g.id and gp.player_id == ^player_id,
      where:
        g.id == ^game_id and g.status in [:lobby, :playing] and
          (g.owner_id == ^player_id or not is_nil(gp.id))
    )
    |> Repo.exists?()
  end

  @doc """
  Returns the room actor id of the guest who holds `browser_hash` in the non-archived room
  `game_id`, or `nil`.
  """
  @spec guest_actor_id(Ecto.UUID.t(), binary()) :: Ecto.UUID.t() | nil
  def guest_actor_id(game_id, browser_hash) when is_binary(game_id) and is_binary(browser_hash) do
    from(gp in GamePlayer,
      join: g in Game,
      on: g.id == gp.game_id,
      where:
        gp.game_id == ^game_id and gp.guest_browser_hash == ^browser_hash and
          g.status != :archived,
      select: gp.guest_id
    )
    |> Repo.one()
  end

  @doc "Returns `true` when `actor_id` is a guest seated in the non-archived room `game_id`."
  @spec guest_member?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def guest_member?(game_id, actor_id) when is_binary(game_id) and is_binary(actor_id) do
    from(gp in GamePlayer,
      join: g in Game,
      on: g.id == gp.game_id,
      where: gp.game_id == ^game_id and gp.guest_id == ^actor_id and g.status != :archived
    )
    |> Repo.exists?()
  end

  @doc """
  Returns true when `actor_id` holds a seat in the room, as an account (`player_id`) or as
  a guest (`guest_id`), and the room is not archived.
  """
  @spec seated_in_room?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def seated_in_room?(game_id, actor_id) when is_binary(game_id) and is_binary(actor_id) do
    from(gp in GamePlayer,
      join: g in Game,
      on: g.id == gp.game_id,
      where:
        gp.game_id == ^game_id and g.status != :archived and
          (gp.player_id == ^actor_id or gp.guest_id == ^actor_id)
    )
    |> Repo.exists?()
  end

  @doc """
  Inserts a new game into the database with the given owner ID and parameters.

  ## Parameters

    * `owner_id` - The UUID of the player who will own the game
    * `params` - A map of parameters for the game (name, max_players, etc.)
    * `opts` - `:allowed_category_ids`, `:auto_join_owner`, and `:code_generator`: a zero-arity
      function that draws a room code, called once per attempt; a taken code draws again, five
      attempts at most (default: `Forka.Games.RoomCode.generate/0`)

  ## Examples

      iex> insert_game("123e4567-e89b-12d3-a456-426614174000", %{name: "My Game", max_players: 4})
      {:ok, %Game{}}

      iex> insert_game("123e4567-e89b-12d3-a456-426614174000", %{name: ""})
      {:error, changeset}

  ## Returns

  A tuple containing either:
  - `{:ok, game}` with the inserted game if successful
  - `{:error, changeset}` with the changeset containing errors if unsuccessful
  """
  @spec insert_game(Ecto.UUID.t(), map(), keyword()) ::
          {:ok, Game.t()} | {:error, Ecto.Changeset.t(Game.t())}
  def insert_game(owner_id, params, opts \\ []) when is_binary(owner_id) and is_map(params) do
    {generate_code, opts} = Keyword.pop(opts, :code_generator, &RoomCode.generate/0)
    opts = Keyword.put_new(opts, :auto_join_owner, true)

    insert_with_fresh_code(owner_id, params, opts, generate_code, @code_attempts)
  end

  # Each attempt draws its own code. Inside a caller's transaction the insert runs in a
  # savepoint, so a clash on the code rolls back only that attempt and the next one runs.
  defp insert_with_fresh_code(owner_id, params, opts, generate_code, attempts_left) do
    %Game{owner_id: owner_id, code: generate_code.()}
    |> Game.insert_changeset(params, opts)
    |> Repo.insert(insert_mode())
    |> case do
      {:ok, game} ->
        broadcast_backoffice!(game, "backpex:created")
        {:ok, game}

      {:error, changeset} ->
        if attempts_left > 1 and code_taken?(changeset) do
          insert_with_fresh_code(owner_id, params, opts, generate_code, attempts_left - 1)
        else
          {:error, changeset}
        end
    end
  end

  defp insert_mode, do: if(Repo.in_transaction?(), do: [mode: :savepoint], else: [])

  defp code_taken?(%Ecto.Changeset{errors: errors}) do
    case Keyword.get(errors, :code) do
      {_message, details} -> Keyword.get(details, :constraint) == :unique
      nil -> false
    end
  end

  @doc "Returns the id of the game whose code is `code` (already normalized), or `nil`."
  @spec game_id_by_code(String.t()) :: Ecto.UUID.t() | nil
  def game_id_by_code(code) when is_binary(code) do
    from(g in Game, where: g.code == ^code, select: g.id)
    |> Repo.one()
  end

  @doc """
  Returns the persisted status for the game with the given ID without preloading associations.
  """
  @spec get_game_status(Ecto.UUID.t()) :: {:ok, GameState.status()} | {:error, :not_found}
  def get_game_status(id) when is_binary(id) do
    from(g in Game, where: g.id == ^id, select: g.status)
    |> Repo.one()
    |> case do
      nil -> {:error, :not_found}
      status -> {:ok, status}
    end
  end

  @doc """
  Gets a game state from the database by its ID.

  This function retrieves a game by ID, preloads its associations,
  and converts it to a GameState struct.

  ## Parameters

    * `id` - The UUID of the game to retrieve

  ## Examples

      iex> get_game_state("123e4567-e89b-12d3-a456-426614174000")
      {:ok, %GameState{}}

      iex> get_game_state("nonexistent-uuid")
      {:error, :not_found}

  ## Returns

  A tuple containing either:
  - `{:ok, game_state}` with the game state if found
  - `{:error, :not_found}` if the game does not exist
  """
  @game_preloads [:game_players, :game_words, :events]
  @spec get_game_state(Ecto.UUID.t()) :: {:ok, GameState.t()} | {:error, :not_found}
  def get_game_state(id) when is_binary(id) do
    case Repo.get(Game, id) do
      nil -> {:error, :not_found}
      game -> {:ok, game |> Repo.preload(@game_preloads) |> put_players() |> Game.to_game_state()}
    end
  end

  @doc """
  Fills `owner` and each account seat's `player` of `game` (its seats preloaded) from
  `Forka.Players.list_players_by_ids/1`. A deleted player keeps their username. A guest
  seat is left to `GamePlayer.restore_player/1`. It calls another Context, so never call it
  inside a transaction.
  """
  @spec put_players(Game.t()) :: Game.t()
  def put_players(%Game{} = game) do
    put_players(game, game |> account_ids() |> Players.list_players_by_ids())
  end

  defp put_players(%Game{} = game, players) do
    by_id = Map.new(players, &{&1.id, %Player{id: &1.id, username: &1.username}})

    %{
      game
      | owner: participant(by_id, game.owner_id),
        game_players: Enum.map(game.game_players, &put_seat_player(&1, by_id))
    }
  end

  defp put_seat_player(%GamePlayer{player_id: id} = seat, by_id) when is_binary(id),
    do: %{seat | player: participant(by_id, id)}

  defp put_seat_player(%GamePlayer{} = seat, _by_id), do: seat

  defp participant(_by_id, nil), do: nil
  defp participant(by_id, id), do: Map.get(by_id, id, %Player{id: id})

  defp account_ids(%Game{owner_id: owner_id, game_players: seats}) do
    [owner_id | Enum.map(seats, & &1.player_id)]
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  @doc """
  Persists the game state and broadcasts the saved game to the back office. Returns
  `{:error, :not_found}` when the game's row no longer exists.
  """
  @spec save_game_state(GameState.t()) ::
          {:ok, GameState.t()} | {:error, :not_found | Ecto.Changeset.t(Game.t())}
  def save_game_state(%GameState{id: id} = game_state) do
    case Repo.get(Game, id) do
      nil -> {:error, :not_found}
      %Game{} = game -> update_game_row(game, game_state)
    end
  end

  defp update_game_row(%Game{} = game, %GameState{} = game_state) do
    game
    |> Repo.preload(@game_preloads)
    |> Game.state_changeset(game_state)
    |> Repo.update()
    |> case do
      {:ok, game} ->
        broadcast_backoffice!(game, "backpex:updated")

        new_game_state =
          game
          |> Repo.preload(@game_preloads)
          |> put_players()
          |> Game.to_game_state()

        {:ok, new_game_state}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc """
  Locks `id` in persistence, loads its state, evaluates `reconcile_fun` against the ids of
  the players it references whose accounts exist and are not deleted, and persists the
  reconciled state when changed.

  The players are read through `Forka.Players.list_players_by_ids/1` before the
  transaction opens, never inside it. An id that read did not see (a seat taken between
  the read and the lock) counts as existing.
  """
  @spec reconcile_game_state(
          Ecto.UUID.t(),
          (GameState.t(), [Ecto.UUID.t()] -> :unchanged | {:changed, GameState.t()})
        ) ::
          {:ok, :unchanged, GameState.t()}
          | {:ok, :reconciled, GameState.t(), GameState.t()}
          | {:error, :not_found | Ecto.Changeset.t(Game.t())}
  def reconcile_game_state(id, reconcile_fun)
      when is_binary(id) and is_function(reconcile_fun, 2) do
    players = id |> referenced_account_ids() |> Players.list_players_by_ids()

    Repo.transaction(fn -> reconcile_locked_game(id, players, reconcile_fun) end)
    |> handle_reconcile_result(players)
  end

  defp reconcile_locked_game(id, players, reconcile_fun) do
    case fetch_locked_game(id) do
      nil -> Repo.rollback(:not_found)
      %Game{status: :archived} = archived -> {:unchanged, archived}
      %Game{} = game -> apply_reconcile_fun(game, players, reconcile_fun)
    end
  end

  defp apply_reconcile_fun(%Game{} = game, players, reconcile_fun) do
    loaded_state = game |> put_players(players) |> Game.to_game_state()

    case reconcile_fun.(loaded_state, existing_ids(loaded_state, players)) do
      :unchanged -> {:unchanged, game}
      {:changed, updated_state} -> persist_reconciled_game(game, loaded_state, updated_state)
    end
  end

  defp persist_reconciled_game(game, loaded_state, updated_state) do
    case game |> Game.state_changeset(updated_state) |> Repo.update() do
      {:ok, saved_game} -> {:reconciled, saved_game, loaded_state}
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp handle_reconcile_result({:ok, {:unchanged, game}}, players),
    do: {:ok, :unchanged, game |> put_players(players) |> Game.to_game_state()}

  defp handle_reconcile_result({:ok, {:reconciled, saved_game, previous_state}}, players) do
    broadcast_backoffice!(saved_game, "backpex:updated")

    saved_state =
      saved_game
      |> Repo.preload(@game_preloads)
      |> put_players(players)
      |> Game.to_game_state()

    {:ok, :reconciled, previous_state, saved_state}
  end

  defp handle_reconcile_result({:error, reason}, _players), do: {:error, reason}

  defp fetch_locked_game(id) do
    from(g in Game, where: g.id == ^id, lock: "FOR UPDATE")
    |> Repo.one()
    |> Repo.preload(@game_preloads)
  end

  defp referenced_account_ids(game_id) do
    from(g in Game,
      left_join: gp in GamePlayer,
      on: gp.game_id == g.id,
      where: g.id == ^game_id,
      select: [g.owner_id, gp.player_id]
    )
    |> Repo.all()
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp existing_ids(%GameState{} = state, players) do
    deleted = for %{id: id, deleted?: true} <- players, into: MapSet.new(), do: id
    state |> referenced_player_ids() |> Enum.reject(&MapSet.member?(deleted, &1))
  end

  defp referenced_player_ids(%GameState{owner: owner, game_players: game_players}) do
    seated_ids = for {_idx, %{player: %{guest?: false} = p}} <- game_players, do: p.id

    case owner do
      %{id: owner_id, guest?: false} when is_binary(owner_id) -> [owner_id | seated_ids]
      _ -> seated_ids
    end
  end

  # The seats stay out of the broadcast: guest seats carry their browser key hash.
  defp broadcast_backoffice!(game, tagger) do
    PubSub.broadcast!(@pubsub, @topic, {tagger, %{game | game_players: %Game{}.game_players}})
  end
end
