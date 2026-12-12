defmodule Forka.Games.Repository do
  @moduledoc "Loads and persists game state, players, and dictionary words for the Games context."

  import Ecto.Query

  alias Forka.Games.Core.GameState
  alias Forka.Games.RoomCode
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.Player
  alias Forka.Games.Schemas.Word
  alias Forka.Games.Schemas.WordOptions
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
  Gets a player by ID.

  ## Parameters

    * `id` - The UUID of the player to retrieve

  ## Examples

      iex> get_player("123e4567-e89b-12d3-a456-426614174000")
      %Player{}

      iex> get_player("nonexistent-uuid")
      nil

  ## Returns

  The Player struct if found, nil otherwise.
  """
  @spec get_player(Ecto.UUID.t()) :: Player.t() | nil
  def get_player(id) do
    Repo.get(Player, id)
  end

  @doc "Returns the subset of `player_ids` that still exist in persistence."
  @spec existing_player_ids([Ecto.UUID.t()]) :: [Ecto.UUID.t()]
  def existing_player_ids([]), do: []

  def existing_player_ids(player_ids) when is_list(player_ids) do
    ids = Enum.uniq(player_ids)

    from(p in Player, where: p.id in ^ids, select: p.id)
    |> Repo.all()
  end

  @doc "Returns distinct IDs of non-archived games where `player_id` is the owner or a seated player."
  @spec list_active_game_ids_for_player(Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def list_active_game_ids_for_player(player_id) when is_binary(player_id) do
    from(g in Game,
      left_join: gp in GamePlayer,
      on: gp.game_id == g.id and gp.player_id == ^player_id,
      where: g.status != :archived and (g.owner_id == ^player_id or not is_nil(gp.id)),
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
  Returns `true` when `game_id` exists in persistence, is not `:archived`, and still
  references `player_id` as its owner or a seated player.
  """
  @spec player_active_in_game?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def player_active_in_game?(game_id, player_id)
      when is_binary(game_id) and is_binary(player_id) do
    from(g in Game,
      left_join: gp in GamePlayer,
      on: gp.game_id == g.id and gp.player_id == ^player_id,
      where:
        g.id == ^game_id and g.status != :archived and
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
  @game_preloads [{:game_players, :player}, :game_words, :owner, :events]
  @spec get_game_state(Ecto.UUID.t()) :: {:ok, GameState.t()} | {:error, :not_found}
  def get_game_state(id) when is_binary(id) do
    Repo.get(Game, id)
    |> Repo.preload(@game_preloads)
    |> case do
      nil -> {:error, :not_found}
      game -> {:ok, Game.to_game_state(game)}
    end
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
          |> Game.to_game_state()

        {:ok, new_game_state}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc """
  Atomically locks `id` in persistence, loads its state, evaluates `reconcile_fun`
  against the currently existing player IDs, and persists the reconciled state when changed.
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
    Repo.transaction(fn -> reconcile_locked_game(id, reconcile_fun) end)
    |> handle_reconcile_result()
  end

  defp reconcile_locked_game(id, reconcile_fun) do
    case fetch_locked_game(id) do
      nil -> Repo.rollback(:not_found)
      %Game{status: :archived} = archived -> {:unchanged, Game.to_game_state(archived)}
      %Game{} = game -> apply_reconcile_fun(game, reconcile_fun)
    end
  end

  defp apply_reconcile_fun(%Game{} = game, reconcile_fun) do
    loaded_state = Game.to_game_state(game)
    existing_ids = loaded_state |> referenced_player_ids() |> existing_player_ids()

    case reconcile_fun.(loaded_state, existing_ids) do
      :unchanged -> {:unchanged, loaded_state}
      {:changed, updated_state} -> persist_reconciled_game(game, loaded_state, updated_state)
    end
  end

  defp persist_reconciled_game(game, loaded_state, updated_state) do
    case game |> Game.state_changeset(updated_state) |> Repo.update() do
      {:ok, saved_game} ->
        saved_state = saved_game |> Repo.preload(@game_preloads) |> Game.to_game_state()
        {:reconciled, saved_game, loaded_state, saved_state}

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp handle_reconcile_result({:ok, {:unchanged, state}}), do: {:ok, :unchanged, state}

  defp handle_reconcile_result({:ok, {:reconciled, saved_game, previous_state, saved_state}}) do
    broadcast_backoffice!(saved_game, "backpex:updated")
    {:ok, :reconciled, previous_state, saved_state}
  end

  defp handle_reconcile_result({:error, reason}), do: {:error, reason}

  defp fetch_locked_game(id) do
    from(g in Game, where: g.id == ^id, lock: "FOR UPDATE")
    |> Repo.one()
    |> Repo.preload(@game_preloads)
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
