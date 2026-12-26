defmodule Forka.Games do
  @moduledoc """
  The Games context.

  Depends on: Forka.Words, Forka.Players.

  This module serves as the public interface for all game-related operations in the Forka application.
  It provides a complete API for managing games, including:

  - Room lifecycle (create, start, restart); an idle or emptied room archives itself
  - Player management (join, leave, transfer ownership)
  - Gameplay operations (make guesses, give up)
  - Scoped read models and live updates (room list, lobby, seat, match)
  - Room settings management

  All operations are handled through game servers, ensuring each game maintains its own
  isolated state and can handle concurrent player interactions safely.

  This is the only module that should be used by other contexts to interact with games.
  Internal implementation details are handled by other modules in the Games context.
  """

  import Ecto.Query

  alias Forka.Games.Clock
  alias Forka.Games.Core.TurnTimer
  alias Forka.Games.GameListNotifier
  alias Forka.Games.GameServer
  alias Forka.Games.GameSummary
  alias Forka.Games.GuestName
  alias Forka.Games.MatchView
  alias Forka.Games.Presence
  alias Forka.Games.Repository
  alias Forka.Games.RoomCode
  alias Forka.Games.RoomInvite
  alias Forka.Games.RoomListItem
  alias Forka.Games.RoomLobby
  alias Forka.Games.RoomSettings
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.WordOptions
  alias Forka.Players
  alias Forka.Players.Player, as: AuthPlayer
  alias Forka.Repo
  alias Forka.Scope
  alias Forka.Words
  alias Forka.WordText

  @directory_limit 60
  @room_search_max_length 60
  @room_search_max_input_bytes 8_192
  @rematch_window_seconds 86_400

  @doc """
  Returns the maximum number of rooms returned by the public directory query.
  """
  @spec directory_limit() :: pos_integer()
  def directory_limit, do: @directory_limit

  @doc """
  Lists a bounded page of rooms visible in the public live room directory along with
  whether additional older rooms exist beyond the page cap.

  `next_cursor` is the last room's place when older rooms exist, and `nil` when this page is
  the last one. Pass it back as `:after` to read the next page. A cursor stays valid when its
  room is archived, and rooms created in the same second are neither skipped nor repeated.

  `:search` keeps the rooms whose name contains the text, in any letter case. Accents count.
  The text goes through `normalize_room_search/1` first.

  Excludes `:archived` and ownerless games, orders them newest first, aggregates current
  player counts, and resolves word category names in a single batched call to `Forka.Words`.
  Queries `limit + 1` rows (with `limit` capped server-side at `directory_limit/0`)
  so callers can tell an exact page-sized result apart from a truncated one.
  """
  @spec list_directory_rooms_page(keyword()) :: %{
          rooms: [RoomListItem.t()],
          has_more?: boolean(),
          next_cursor: RoomListItem.cursor() | nil
        }
  def list_directory_rooms_page(opts \\ []) do
    limit = opts |> Keyword.get(:limit, @directory_limit) |> cap_directory_limit()
    search = opts |> Keyword.get(:search) |> normalize_room_search()
    rows = fetch_directory_rows(limit, Keyword.get(opts, :after), search)

    {page_rows, extra_rows} = Enum.split(rows, limit)

    category_ids =
      page_rows
      |> Enum.flat_map(fn %{game: game} -> extract_category_ids(game.word_options) end)
      |> Enum.uniq()

    categories_by_id =
      category_ids
      |> Words.list_categories_by_ids()
      |> Map.new(&{&1.id, &1.name})

    rooms =
      Enum.map(page_rows, fn %{
                               game: game,
                               owner_username: owner_username,
                               player_count: player_count
                             } ->
        RoomListItem.from_game(game, player_count, owner_username, categories_by_id)
      end)

    has_more? = extra_rows != []
    next_cursor = if has_more?, do: rooms |> List.last() |> RoomListItem.cursor()

    %{rooms: rooms, has_more?: has_more?, next_cursor: next_cursor}
  end

  defp fetch_directory_rows(limit, cursor, search) do
    visible_statuses = RoomListItem.visible_statuses()

    from(g in Game,
      left_join: gp in assoc(g, :game_players),
      left_join: go in assoc(g, :guest_owner_seat),
      on: go.game_id == g.id,
      where:
        g.status in ^visible_statuses and (not is_nil(g.owner_id) or not is_nil(g.owner_guest_id)),
      group_by: [g.id, go.id],
      order_by: [desc: g.inserted_at, desc: g.id],
      limit: ^(limit + 1),
      select: %{
        game: g,
        owner_username: go.guest_name,
        player_count: count(gp.id)
      }
    )
    |> older_than(cursor)
    |> named_like(search)
    |> Repo.all()
    |> put_owner_usernames()
  end

  defp older_than(query, nil), do: query

  defp older_than(query, {%DateTime{} = inserted_at, id}) do
    from(g in query,
      where: g.inserted_at < ^inserted_at or (g.inserted_at == ^inserted_at and g.id < ^id)
    )
  end

  defp named_like(query, ""), do: query

  # `%`, `_` and the escape character itself match literally.
  defp named_like(query, search) do
    pattern = room_search_pattern(search)
    from(g in query, where: ilike(g.name, ^pattern))
  end

  defp room_search_pattern(search) do
    "%" <> String.replace(search, ["\\", "%", "_"], &"\\#{&1}") <> "%"
  end

  @doc """
  Returns which event names match the normalized directory search. PostgreSQL applies
  the same matching rules to event snapshots and rows selected for a page.
  """
  @spec room_directory_matching_names([String.t()], String.t()) :: MapSet.t(String.t())
  def room_directory_matching_names(names, ""),
    do: for(name <- names, into: MapSet.new(), do: name)

  def room_directory_matching_names([], _search), do: MapSet.new()

  def room_directory_matching_names(names, search) do
    %{rows: rows} =
      Repo.query!(
        "SELECT name FROM unnest($1::text[]) AS names(name) WHERE name ILIKE $2::text",
        [Enum.uniq(names), room_search_pattern(search)]
      )

    for [name] <- rows, into: MapSet.new(), do: name
  end

  @doc "Returns the longest search text the room directory reads: a room name's length."
  @spec room_search_max_length() :: pos_integer()
  def room_search_max_length, do: @room_search_max_length

  @doc """
  Cleans the text typed in the room search: drops control characters (PostgreSQL refuses a
  null one), cuts it to `room_search_max_length/0` code points and trims it. Anything that is
  not valid text or exceeds the raw byte limit is an empty search, which lists every room.
  """
  @spec normalize_room_search(term()) :: String.t()
  def normalize_room_search(text)
      when is_binary(text) and byte_size(text) <= @room_search_max_input_bytes do
    if String.valid?(text) do
      text
      |> String.replace(~r/[[:cntrl:]]/u, "")
      |> String.trim_leading()
      |> String.codepoints()
      |> Enum.take(@room_search_max_length)
      |> Enum.join()
      |> String.trim_trailing()
    else
      ""
    end
  end

  def normalize_room_search(_text), do: ""

  defp cap_directory_limit(limit) when is_integer(limit) and limit > 0,
    do: min(limit, @directory_limit)

  defp cap_directory_limit(_), do: @directory_limit

  defp extract_category_ids(%WordOptions{category_ids: ids}) when is_list(ids), do: ids
  defp extract_category_ids(_), do: []

  @doc """
  Converts a `:game_list_updated` PubSub payload into a `RoomListItem` read model.
  """
  @spec room_list_item_from_event(map()) :: RoomListItem.t()
  def room_list_item_from_event(payload) when is_map(payload) do
    RoomListItem.from_event(payload)
  end

  @doc "Returns the list of supported word languages."
  @spec supported_languages() :: [String.t()]
  def supported_languages, do: WordOptions.supported_languages()

  @doc "Builds a changeset for room settings validation."
  @spec change_room_settings(RoomSettings.t(), map(), keyword()) ::
          Ecto.Changeset.t(RoomSettings.t())
  def change_room_settings(%RoomSettings{} = settings, attrs \\ %{}, opts \\ []) do
    RoomSettings.changeset(settings, attrs, opts)
  end

  @doc """
  Creates a room for the scoped authenticated player. Refused with
  `{:error, {:already_seated, game_id}}` while the player is seated in another room in the
  lobby or with a Match in progress.
  """
  @spec create_room(Scope.t() | nil, map()) ::
          {:ok, Game.t()}
          | {:error,
             Ecto.Changeset.t() | :unauthorized | {:already_seated, Ecto.UUID.t()} | term()}
  def create_room(scope, params \\ %{})

  def create_room(%Scope{player: %AuthPlayer{id: owner_id}}, params) when is_map(params) do
    with :ok <- ensure_free_seat(owner_id, nil), do: create_game(owner_id, params)
  end

  def create_room(_invalid_scope, _params), do: {:error, :unauthorized}

  @doc """
  Creates a new game with the given parameters.

  Unscoped setup path for tests and the back office: it does not apply the one-seat rule.
  Players create rooms through `create_room/2`.

  ## Parameters
    - owner_id: (required) The ID of the player who is creating the game
    - params: A map containing game configuration:
      - name: (optional) The name of the game (default: "My Game")
      - max_players: (optional) Maximum number of players allowed (default: 2)

  ## Returns
    - `{:ok, game}` if the game was created successfully
    - `{:error, {:timeout, game_id}}` if the room was created and announced but its process
      did not become ready in time: the room exists and loads on its next open
    - `{:error, reason}` if creation failed
  """
  @dialyzer {:no_opaque, create_game: 1, create_game: 2}
  @spec create_game(Ecto.UUID.t(), map()) ::
          {:ok, Game.t()} | {:error, {:timeout, Ecto.UUID.t()} | term()}
  def create_game(owner_id, params \\ %{}) do
    {norm_lang, valid_uuids} =
      RoomSettings.extract_lookup_inputs(
        %RoomSettings{word_options: %WordOptions{language: "en", category_ids: []}},
        params
      )

    allowed_ids =
      if norm_lang in WordOptions.supported_languages() do
        Words.list_category_ids_for_language(norm_lang, valid_uuids)
      else
        []
      end

    with {:ok, game} <-
           Repository.insert_game(owner_id, params, allowed_category_ids: allowed_ids) do
      # The room exists once the insert commits: announce it before waiting for the process.
      game
      |> Repo.preload([:game_players, :game_words])
      |> Repository.put_players()
      |> Game.to_game_state()
      |> GameListNotifier.broadcast_created()

      case start_supervised_game(game.id) do
        {:ok, _pid} -> {:ok, game}
        {:error, :timeout} -> {:error, {:timeout, game.id}}
        {:error, _reason} = error -> error
      end
    end
  end

  defp start_supervised_game(game_id, retries \\ 1) do
    case DynamicSupervisor.start_child(Forka.GamesSupervisor, {GameServer, game_id}) do
      {:ok, pid} ->
        await_supervised_game(pid, game_id, retries)

      {:ok, pid, _info} ->
        await_supervised_game(pid, game_id, retries)

      {:error, {:already_started, pid}} ->
        await_supervised_game(pid, game_id, retries)

      :ignore ->
        {:error, :game_server_unavailable}

      {:error, _reason} = error ->
        error
    end
  end

  defp await_supervised_game(pid, game_id, retries) do
    case GameServer.await_ready(pid, game_id) do
      {:error, :game_server_unavailable} when retries > 0 ->
        start_supervised_game(game_id, retries - 1)

      result ->
        result
    end
  end

  @doc "Updates room settings for the scoped authenticated owner while the room is in lobby."
  @spec update_room_settings(Scope.t() | nil, Ecto.UUID.t(), map()) ::
          :ok
          | {:error,
             Ecto.Changeset.t()
             | :unauthorized
             | :not_a_participant
             | :game_not_in_lobby
             | :game_archived
             | :not_found
             | :timeout}
  def update_room_settings(%Scope{} = scope, game_id, settings) when is_map(settings) do
    with_scoped_game(scope, game_id, fn pid, actor_id ->
      GameServer.update_settings(pid, actor_id, settings)
    end)
  end

  def update_room_settings(_invalid_scope, _game_id, _settings), do: {:error, :unauthorized}

  @doc "Returns the lobby projection for an existing room scoped to an authenticated viewer."
  @spec get_room_lobby(Scope.t() | nil, Ecto.UUID.t()) ::
          {:ok, RoomLobby.t()}
          | {:error, :not_found | :unauthorized | :not_a_participant | :game_archived | :timeout}
  def get_room_lobby(%Scope{} = scope, game_id) do
    with {:ok, valid_id, _actor_id} <- room_actor(scope, game_id),
         {:ok, valid_id, summary, category_names, available_words} <-
           fetch_room_summary_with_categories(valid_id) do
      {:ok,
       RoomLobby.from_game_summary(scope, valid_id, summary, category_names, available_words)}
    end
  end

  def get_room_lobby(_invalid_scope, _game_id), do: {:error, :unauthorized}

  @doc """
  Returns the lobby projection of the room the scoped player is seated in: a room in the
  lobby or with a Match in progress. Finished and archived rooms are not a seat.
  """
  @spec current_seat(Scope.t() | nil) ::
          {:ok, RoomLobby.t()} | {:error, :not_seated | :unauthorized | :timeout}
  def current_seat(%Scope{player: %AuthPlayer{id: player_id}} = scope) do
    with seat_id when is_binary(seat_id) <- Repository.seated_game_id(player_id),
         {:ok, %RoomLobby{participant?: true, status: status} = seat}
         when status in [:lobby, :playing] <- get_room_lobby(scope, seat_id) do
      {:ok, seat}
    else
      {:error, :timeout} -> {:error, :timeout}
      _other -> {:error, :not_seated}
    end
  end

  def current_seat(_invalid_scope), do: {:error, :unauthorized}

  @doc """
  Returns the newest ended room (within a day) the player sits in without owning it, so home
  can keep it pinned. Not a seat: read it only when `current_seat/1` finds none.
  """
  @spec pending_rematch(Scope.t() | nil) ::
          {:ok, RoomLobby.t()} | {:error, :not_seated | :unauthorized | :timeout}
  def pending_rematch(%Scope{player: %AuthPlayer{id: player_id}} = scope) do
    since = DateTime.add(DateTime.utc_now(), -@rematch_window_seconds)

    with game_id when is_binary(game_id) <-
           Repository.awaiting_rematch_game_id(player_id, since),
         {:ok, %RoomLobby{participant?: true, status: status} = room}
         when status in [:finished, :game_over] <- get_room_lobby(scope, game_id) do
      {:ok, room}
    else
      {:error, :timeout} -> {:error, :timeout}
      _other -> {:error, :not_seated}
    end
  end

  def pending_rematch(_invalid_scope), do: {:error, :unauthorized}

  @doc "Returns the match projection for a started room scoped to a seated participant."
  @spec get_match_view(Scope.t() | nil, Ecto.UUID.t()) ::
          {:ok, MatchView.t()}
          | {:error,
             :not_found
             | :unauthorized
             | :not_a_participant
             | :game_not_started
             | :game_archived
             | :timeout}
  def get_match_view(%Scope{} = scope, game_id) do
    with {:ok, valid_id, viewer_id} <- room_actor(scope, game_id),
         {:ok, valid_id, summary, category_names} <- fetch_match_summary(viewer_id, valid_id) do
      {:ok, MatchView.from_game_summary(scope, valid_id, summary, category_names)}
    end
  end

  def get_match_view(_invalid_scope, _game_id), do: {:error, :unauthorized}

  @doc """
  Subscribes the calling process to live updates of a match it has just read.

  The viewer must be seated in the `MatchView`, which came from `get_match_view/2` for this
  scope. The check reads the projection only: it makes no call to the room process.
  """
  @spec subscribe_to_match_view(Scope.t() | nil, MatchView.t()) ::
          :ok | {:error, :unauthorized | :not_a_participant | term()}
  def subscribe_to_match_view(%Scope{} = scope, %MatchView{id: game_id, players: players}) do
    with {:ok, viewer_id} <- Scope.room_actor_id(scope, game_id) do
      if Enum.any?(players, &(&1.id == viewer_id)),
        do: GameServer.subscribe_match(game_id),
        else: {:error, :not_a_participant}
    end
  end

  def subscribe_to_match_view(_invalid_scope, %MatchView{}), do: {:error, :unauthorized}

  @doc "Projects a `:match_updated` PubSub payload for a seated viewer scope."
  @spec match_view_from_payload(Scope.t() | nil, map()) ::
          {:ok, MatchView.t()} | {:error, :unauthorized | :not_a_participant}
  def match_view_from_payload(%Scope{} = scope, %{} = payload),
    do: MatchView.from_payload(scope, payload)

  def match_view_from_payload(_invalid_scope, _payload), do: {:error, :unauthorized}

  @doc """
  Subscribes the calling process to presence changes of a match: a
  `%Phoenix.Socket.Broadcast{event: "presence_diff"}` arrives whenever a seated player's
  screen opens or closes. It carries no match state: read `offline_players/2`.

  The viewer needs a seat in the room, read from the database.
  """
  @spec subscribe_to_match_presence(Scope.t() | nil, Ecto.UUID.t()) ::
          :ok | {:error, :not_found | :unauthorized | :not_a_participant | term()}
  def subscribe_to_match_presence(%Scope{} = scope, game_id) do
    with {:ok, room_id, _actor_id} <- seated_actor(scope, game_id),
         do: Phoenix.PubSub.subscribe(Forka.PubSub, presence_topic(room_id))
  end

  def subscribe_to_match_presence(_invalid_scope, _game_id), do: {:error, :unauthorized}

  @doc """
  Marks the calling process as the viewer's open screen of a match.

  The viewer needs a seat in the room, read from the database. The key is the viewer's
  actor id (`Forka.Scope.room_actor_id/2`), the same kind of key for an account and a
  guest; the meta carries `online_at`. The entry leaves by itself when the process ends (a
  closed tab, a lost socket, a reload). Nothing is stored, and a room process restart does
  not change who is online. Tracking the same process again is accepted.
  """
  @spec track_match_presence(Scope.t() | nil, Ecto.UUID.t()) ::
          :ok | {:error, :not_found | :unauthorized | :not_a_participant}
  def track_match_presence(%Scope{} = scope, game_id) do
    with {:ok, room_id, actor_id} <- seated_actor(scope, game_id) do
      meta = %{online_at: Clock.utc_now()}

      case Presence.track(self(), presence_topic(room_id), actor_id, meta) do
        {:ok, _ref} -> :ok
        {:error, {:already_tracked, _pid, _topic, _key}} -> :ok
      end
    end
  end

  def track_match_presence(_invalid_scope, _game_id), do: {:error, :unauthorized}

  @doc """
  Returns the ids of the players listed in the viewer's `MatchView` whose screen is not
  open. The viewer is never in the set: nobody sees themselves offline.

  The viewer's own screen must be tracked in that room (`track_match_presence/2`, which
  checks the seat); otherwise `{:error, :not_tracked}`. Returns a set; nobody keeps since
  when a player is offline.
  """
  @spec offline_players(Scope.t() | nil, MatchView.t()) ::
          {:ok, MapSet.t(Ecto.UUID.t())} | {:error, :unauthorized | :not_tracked}
  def offline_players(%Scope{} = scope, %MatchView{id: game_id, players: players}) do
    with {:ok, viewer_id} <- Scope.room_actor_id(scope, game_id) do
      online = game_id |> presence_topic() |> Presence.list()

      if Map.has_key?(online, viewer_id),
        do: {:ok, offline_ids(players, online, viewer_id)},
        else: {:error, :not_tracked}
    end
  end

  def offline_players(_invalid_scope, %MatchView{}), do: {:error, :unauthorized}

  defp offline_ids(players, online, viewer_id) do
    for %{id: id} <- players,
        id != viewer_id,
        not Map.has_key?(online, id),
        into: MapSet.new(),
        do: id
  end

  @doc """
  Returns the whole seconds left in the running turn of a `MatchView`, read against the
  Games clock, or `nil` when the match has no countdown (no limit, paused, or not in play).
  Every viewer reads the same deadline, so every viewer sees the same number.
  """
  @spec turn_seconds_left(MatchView.t()) :: non_neg_integer() | nil
  def turn_seconds_left(%MatchView{
        status: :playing,
        turn_timer: %{deadline_at: %DateTime{} = deadline}
      }),
      do: TurnTimer.seconds_left(deadline, Clock.utc_now())

  def turn_seconds_left(%MatchView{}), do: nil

  defp fetch_match_summary(viewer_id, game_id) do
    with {:ok, valid_id, summary, category_names, _available} <-
           fetch_room_summary_with_categories(game_id) do
      cond do
        not Enum.any?(summary.players, fn {_pos, gp} -> gp.player.id == viewer_id end) ->
          {:error, :not_a_participant}

        summary.game_status == :lobby ->
          {:error, :game_not_started}

        true ->
          {:ok, valid_id, summary, category_names}
      end
    end
  end

  @doc "Returns the public invitation preview for an existing non-archived room without starting its GameServer."
  @spec get_room_invite(Ecto.UUID.t()) ::
          {:ok, RoomInvite.t()} | {:error, :not_found | :game_archived | :timeout}
  def get_room_invite(game_id) do
    with {:ok, valid_id} <- Ecto.UUID.cast(game_id),
         %{} = row <- fetch_persisted_room_invite_row(valid_id),
         {:ok, %{} = healed_row} <- heal_ownerless_row(row) do
      build_room_invite(healed_row)
    else
      {:error, :game_archived} -> {:error, :game_archived}
      {:error, :timeout} -> {:error, :timeout}
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Finds the room a typed short code names, for joining by code. The code is read as
  `Forka.Games.RoomCode.normalize/1` reads it: any case, spaces and separators ignored, O
  read as 0, I and L as 1. Returns the room's id in any phase: `join_room/2` decides
  whether the player can join. Public like `get_room_invite/1`: it returns only the id.
  """
  @spec find_room_by_code(term()) :: {:ok, Ecto.UUID.t()} | {:error, :invalid_code | :not_found}
  def find_room_by_code(input) do
    with {:ok, code} <- RoomCode.normalize(input) do
      case Repository.game_id_by_code(code) do
        nil -> {:error, :not_found}
        game_id -> {:ok, game_id}
      end
    end
  end

  @doc """
  Joins the room a typed short code names: `find_room_by_code/1`, then `join_room/2`, whose
  refusals come back unchanged. Returns the room's id. A player seated in another room gets
  `{:seated_elsewhere, id}` with the id of the room they asked for, so they can be offered
  to switch.
  """
  @spec join_room_by_code(Scope.t() | nil, term()) ::
          {:ok, Ecto.UUID.t()}
          | {:error,
             :invalid_code
             | :unauthorized
             | :not_found
             | :game_archived
             | :maximum_players
             | :game_already_started
             | :game_ended
             | :player_not_found
             | :timeout
             | {:seated_elsewhere, Ecto.UUID.t()}}
  def join_room_by_code(scope, input) do
    with {:ok, game_id} <- find_room_by_code(input) do
      case join_room(scope, game_id) do
        {:ok, _status} -> {:ok, game_id}
        {:error, {:already_seated, _seat_id}} -> {:error, {:seated_elsewhere, game_id}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc """
  Reads a room code as it is being typed, as `Forka.Games.RoomCode.clean/1` does: upper
  case, separators dropped. For showing the code while the player types it.
  """
  @spec clean_room_code(String.t()) :: String.t()
  defdelegate clean_room_code(input), to: RoomCode, as: :clean

  @doc "The longest typed code, in bytes, that is read. Longer input names no room."
  @spec room_code_max_input_bytes() :: pos_integer()
  defdelegate room_code_max_input_bytes(), to: RoomCode, as: :max_input_bytes

  @doc "The number of characters in a room code."
  @spec room_code_length() :: pos_integer()
  defdelegate room_code_length(), to: RoomCode, as: :code_length

  defp heal_ownerless_row(%{
         game: %Game{id: id, status: status, owner_id: nil, owner_guest_id: nil}
       })
       when status != :archived do
    with {:ok, %GameSummary{}} <- GameServer.reconcile_ownerless_room(id) do
      case fetch_persisted_room_invite_row(id) do
        %{} = row -> {:ok, row}
        nil -> {:error, :not_found}
      end
    end
  end

  defp heal_ownerless_row(row), do: {:ok, row}

  defp build_room_invite(%{game: %Game{status: :archived}}), do: {:error, :game_archived}

  defp build_room_invite(%{
         game: game,
         owner_username: owner_username,
         player_count: player_count
       }) do
    category_names =
      game.word_options
      |> extract_category_ids()
      |> Words.list_categories_by_ids()
      |> Enum.map(& &1.name)

    {:ok, RoomInvite.from_game(game, player_count, owner_username, category_names)}
  end

  defp fetch_persisted_room_invite_row(game_id) do
    from(g in Game,
      left_join: gp in assoc(g, :game_players),
      left_join: go in assoc(g, :guest_owner_seat),
      on: go.game_id == g.id,
      where: g.id == ^game_id,
      group_by: [g.id, go.id],
      select: %{
        game: g,
        owner_username: go.guest_name,
        player_count: count(gp.id)
      }
    )
    |> Repo.one()
    |> case do
      nil -> nil
      row -> [row] |> put_owner_usernames() |> hd()
    end
  end

  # An account owner's name comes from Players (Games maps no players table); a guest
  # owner's name is already in the row, from its seat.
  defp put_owner_usernames(rows) do
    names =
      rows
      |> Enum.flat_map(fn %{game: %Game{owner_id: owner_id}} -> List.wrap(owner_id) end)
      |> Players.list_players_by_ids()
      |> Map.new(&{&1.id, &1.username})

    Enum.map(rows, fn
      %{game: %Game{owner_id: owner_id}} = row when is_binary(owner_id) ->
        %{row | owner_username: Map.get(names, owner_id)}

      row ->
        row
    end)
  end

  @doc "Returns true when the scoped player is already a persisted participant in the room."
  @spec room_participant?(Scope.t() | nil, Ecto.UUID.t()) :: boolean()
  def room_participant?(%Scope{player: %AuthPlayer{id: player_id}}, game_id) do
    case Ecto.UUID.cast(game_id) do
      {:ok, valid_id} ->
        from(gp in GamePlayer,
          where: gp.game_id == ^valid_id and gp.player_id == ^player_id
        )
        |> Repo.exists?()

      :error ->
        false
    end
  end

  def room_participant?(%Scope{guest: %{}} = scope, game_id) do
    match?({:ok, _valid_id, _actor_id}, room_actor(scope, game_id))
  end

  def room_participant?(_invalid_scope, _game_id), do: false

  defp fetch_room_summary_with_categories(game_id) do
    with {:ok, valid_id} <- Ecto.UUID.cast(game_id),
         {:ok, %GameSummary{} = summary} <- fetch_game_summary(valid_id) do
      word_options = WordOptions.normalize(summary.word_options)

      category_names =
        word_options.category_ids
        |> Words.list_categories_by_ids()
        |> Enum.map(& &1.name)

      available_words =
        if summary.game_status == :lobby do
          Repository.count_available_words(word_options)
        else
          nil
        end

      {:ok, valid_id, summary, category_names, available_words}
    else
      :error -> {:error, :not_found}
      {:error, :game_archived} -> {:error, :game_archived}
      {:error, :timeout} -> {:error, :timeout}
      {:error, _reason} -> {:error, :not_found}
    end
  end

  @doc "Subscribes an authenticated viewer to lobby-safe updates for a room."
  @spec subscribe_to_room_lobby(Scope.t() | nil, Ecto.UUID.t()) ::
          :ok
          | {:error, :not_found | :unauthorized | :not_a_participant | :game_archived | :timeout}
  def subscribe_to_room_lobby(%Scope{} = scope, game_id) do
    with {:ok, valid_id, _actor_id} <- room_actor(scope, game_id),
         {:ok, %GameSummary{}} <- fetch_game_summary(valid_id) do
      GameServer.subscribe_lobby(valid_id)
    else
      {:error, reason}
      when reason in [:unauthorized, :not_a_participant, :game_archived, :timeout] ->
        {:error, reason}

      {:error, _reason} ->
        {:error, :not_found}
    end
  end

  def subscribe_to_room_lobby(_invalid_scope, _game_id), do: {:error, :unauthorized}

  @doc """
  Subscribes the calling process to the live updates of a seat it has just read.

  The viewer must be a participant in the `RoomLobby`, which came from `current_seat/1` for this
  scope. The check reads the projection only: it makes no call to the room process.
  """
  @spec subscribe_to_seat(Scope.t() | nil, RoomLobby.t()) ::
          :ok | {:error, :unauthorized | :not_a_participant | term()}
  def subscribe_to_seat(
        %Scope{player: %AuthPlayer{id: viewer_id}},
        %RoomLobby{participant?: true, id: game_id, players: players}
      ) do
    if Enum.any?(players, &(&1.id == viewer_id)),
      do: GameServer.subscribe_lobby(game_id),
      else: {:error, :not_a_participant}
  end

  def subscribe_to_seat(%Scope{}, %RoomLobby{}), do: {:error, :not_a_participant}
  def subscribe_to_seat(_invalid_scope, %RoomLobby{}), do: {:error, :unauthorized}

  @doc "Projects a `:room_lobby_updated` PubSub payload for the given authenticated viewer."
  @spec room_lobby_from_payload(Scope.t() | nil, map()) ::
          {:ok, RoomLobby.t()} | {:error, :unauthorized}
  def room_lobby_from_payload(%Scope{} = scope, %{id: room_id} = payload) do
    with {:ok, _actor_id} <- Scope.room_actor_id(scope, room_id) do
      {:ok, RoomLobby.from_payload(scope, payload)}
    end
  end

  def room_lobby_from_payload(_invalid_scope, _payload), do: {:error, :unauthorized}

  @doc "Loads room settings for editing, enforcing authenticated owner and `:lobby` state."
  @spec get_room_settings_for_edit(Scope.t() | nil, Ecto.UUID.t()) ::
          {:ok, %{settings: RoomSettings.t(), min_players: pos_integer()}}
          | {:error,
             :not_found
             | :unauthorized
             | :not_a_participant
             | :game_not_in_lobby
             | :game_archived
             | :timeout}
  def get_room_settings_for_edit(%Scope{} = scope, game_id) do
    with {:ok, valid_id, actor_id} <- room_actor(scope, game_id),
         {:ok, %GameSummary{} = summary} <- fetch_game_summary(valid_id) do
      cond do
        summary.owner == nil or summary.owner.id != actor_id ->
          {:error, :unauthorized}

        summary.game_status != :lobby ->
          {:error, :game_not_in_lobby}

        true ->
          {:ok,
           %{
             settings: RoomSettings.from_game_summary(summary),
             min_players: max(2, map_size(summary.players))
           }}
      end
    else
      {:error, reason}
      when reason in [:unauthorized, :not_a_participant, :game_archived, :timeout] ->
        {:error, reason}

      {:error, _reason} ->
        {:error, :not_found}
    end
  end

  def get_room_settings_for_edit(_invalid_scope, _game_id), do: {:error, :unauthorized}

  @doc """
  Joins a room for the scoped authenticated player, distinguishing new joins from returning
  participants. Refused with `{:error, {:already_seated, game_id}}` while the player is
  seated in another room in the lobby or with a Match in progress.
  """
  @spec join_room(Scope.t() | nil, Ecto.UUID.t()) ::
          {:ok, :joined | :already_joined | :returning_participant}
          | {:error,
             :unauthorized
             | :not_found
             | :game_archived
             | :maximum_players
             | :game_already_started
             | :game_ended
             | :player_not_found
             | :timeout
             | {:already_seated, Ecto.UUID.t()}}
  def join_room(%Scope{player: %AuthPlayer{}} = scope, game_id) do
    with_scoped_game(scope, game_id, fn pid, actor_id ->
      with :ok <- ensure_free_seat(actor_id, game_id), do: GameServer.join_room(pid, actor_id)
    end)
  end

  def join_room(_scope, _game_id), do: {:error, :unauthorized}

  @type guest_join_error ::
          :unauthorized
          | :not_found
          | :game_archived
          | :maximum_players
          | :game_already_started
          | :game_ended
          | :guest_name_taken
          | :invalid_guest_name
          | :timeout
          | :game_server_unavailable
          | Ecto.Changeset.t()

  @doc """
  Seats a guest in a room with just a display name, no account.

  `browser_key` is the 32 random bytes the visitor's browser holds for this room; only their
  SHA-256 hash is stored. The same key always returns the same guest actor id, whatever the
  name or the room's phase. A new guest needs a lobby with a free seat, and a name that is
  valid (`Forka.Games.GuestName.parse/1`) and not taken in the room. Takes no scope: a signed-in
  account joins with `join_room/2`.
  """
  @spec join_room_as_guest(nil, Ecto.UUID.t(), binary(), term()) ::
          {:ok, Ecto.UUID.t()} | {:error, guest_join_error()}
  def join_room_as_guest(nil, game_id, <<_key::binary-size(32)>> = browser_key, name) do
    case Ecto.UUID.cast(game_id) do
      {:ok, valid_id} ->
        hash = :crypto.hash(:sha256, browser_key)
        guest_id = Ecto.UUID.generate()
        parsed = GuestName.parse(name)

        ensure_game_server_available(valid_id, fn pid ->
          GameServer.join_guest(pid, hash, guest_id, parsed)
        end)

      :error ->
        {:error, :not_found}
    end
  end

  def join_room_as_guest(_scope, _game_id, _browser_key, _name), do: {:error, :unauthorized}

  @doc """
  Resolves the guest who holds `browser_key` in `room_id` into a scope limited to that room.
  Refused with `:not_a_participant` when no seat answers to the key, or the room is archived
  or gone.
  """
  @spec resolve_room_guest(Ecto.UUID.t(), binary()) ::
          {:ok, Scope.t()} | {:error, :not_found | :not_a_participant}
  def resolve_room_guest(room_id, <<_key::binary-size(32)>> = browser_key) do
    with {:ok, valid_id} <- cast_room_id(room_id),
         actor_id when is_binary(actor_id) <-
           Repository.guest_actor_id(valid_id, :crypto.hash(:sha256, browser_key)) do
      {:ok, Scope.for_room_guest(valid_id, actor_id)}
    else
      {:error, :not_found} -> {:error, :not_found}
      _no_seat -> {:error, :not_a_participant}
    end
  end

  def resolve_room_guest(_room_id, _browser_key), do: {:error, :not_a_participant}

  @doc "Removes the scoped authenticated participant from a lobby room."
  @spec leave_game(Scope.t() | nil, Ecto.UUID.t(), keyword()) ::
          :ok
          | {:error,
             :unauthorized
             | :not_found
             | :game_archived
             | :not_a_participant
             | :game_already_started
             | :timeout
             | {:confirmation_required, RoomLobby.t()}}
  def leave_game(scope, game_id, opts \\ [])

  def leave_game(scope, game_id, opts) when is_list(opts) do
    with_scoped_game(scope, game_id, fn pid, actor_id ->
      case GameServer.leave_game(pid, actor_id, opts) do
        {:error, {:confirmation_required, payload}} ->
          {:error, {:confirmation_required, RoomLobby.from_payload(scope, payload)}}

        other ->
          other
      end
    end)
  end

  def leave_game(_scope, _game_id, _opts), do: {:error, :unauthorized}

  @doc """
  Leaves `from_game_id` and then joins `to_game_id` for the scoped player ("Sair e entrar").
  A target that `join_room/2` would refuse now (missing, archived, full or past its lobby) is
  refused first, with the same error, and the player keeps their seat. The leave takes the same `opts` as `leave_game/3`, except that an empty list means
  `confirm: false`, so an owner gets `{:error, {:confirmation_required, %RoomLobby{}}}` until
  they pass the confirmation. A player who is no longer in `from_game_id` just joins. Other
  leave errors come back as `{:error, {:leave_failed, reason}}`, apart from `:unauthorized`.
  The check, the leave and the join are separate commands: when the target changes between
  the check and the join, the player has already left.
  """
  @spec leave_and_join_room(Scope.t() | nil, Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, :joined | :already_joined | :returning_participant}
          | {:error,
             :unauthorized
             | {:confirmation_required, RoomLobby.t()}
             | {:leave_failed, atom()}
             | term()}
  def leave_and_join_room(%Scope{player: %AuthPlayer{}} = scope, from_game_id, to_game_id, opts)
      when is_list(opts) do
    opts = if opts == [], do: [confirm: false], else: opts

    with :ok <- check_joinable(scope, to_game_id),
         :ok <- leave_for_switch(scope, from_game_id, opts) do
      join_room(scope, to_game_id)
    end
  end

  def leave_and_join_room(_scope, _from_game_id, _to_game_id, _opts), do: {:error, :unauthorized}

  # Without `ensure_free_seat/2`: the player still holds the seat they are about to leave.
  defp check_joinable(scope, game_id) do
    with_scoped_game(scope, game_id, fn pid, actor_id -> GameServer.check_join(pid, actor_id) end)
  end

  defp leave_for_switch(scope, game_id, opts) do
    case leave_game(scope, game_id, opts) do
      :ok -> :ok
      {:error, reason} when reason in [:not_a_participant, :game_archived, :not_found] -> :ok
      {:error, {:confirmation_required, _lobby}} = error -> error
      {:error, :unauthorized} = error -> error
      {:error, reason} -> {:error, {:leave_failed, reason}}
    end
  end

  @doc """
  Removes a player from every room in the lobby or in play that they own or sit in.

  Each affected room is updated through its `GameServer` so live clients stay in sync:
  ownership hands off to the next remaining seat, matches in progress continue without
  that seat (transitioning to `:game_over` if no alive player remains), and rooms left
  without any remaining players are archived. Finished Matches and archived rooms keep
  the player (MAX-88).
  """
  @spec remove_player_from_games(Ecto.UUID.t()) :: :ok | {:error, term()}
  def remove_player_from_games(player_id) when is_binary(player_id) do
    case Ecto.UUID.cast(player_id) do
      {:ok, valid_player_id} ->
        valid_player_id
        |> Repository.list_active_game_ids_for_player()
        |> remove_player_from_game_ids(valid_player_id)

      :error ->
        {:error, :invalid_player_id}
    end
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] -> {:error, error}
  end

  defp remove_player_from_game_ids(game_ids, player_id) do
    Enum.reduce_while(game_ids, :ok, fn game_id, :ok ->
      case remove_player_from_game(game_id, player_id) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp remove_player_from_game(game_id, player_id) do
    case ensure_game_server_available(game_id, fn pid ->
           GameServer.remove_player(pid, player_id)
         end) do
      :ok ->
        :ok

      {:error, reason} when reason in [:game_archived, :not_found] ->
        :ok

      {:error, reason} when reason in [:game_server_unavailable, :timeout] ->
        verify_post_exit_removal(game_id, player_id, reason)

      {:error, reason} ->
        {:error, {:removal_rejected, reason}}
    end
  catch
    :exit, reason ->
      verify_post_exit_removal(game_id, player_id, reason)
  end

  defp verify_post_exit_removal(game_id, player_id, reason) do
    if Repository.player_active_in_game?(game_id, player_id) do
      if uncertain_exit?(reason) do
        {:error, {:removal_outcome_unknown, reason}}
      else
        {:error, {:removal_rejected, reason}}
      end
    else
      :ok
    end
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      {:error, {:removal_outcome_unknown, {reason, error}}}
  end

  defp uncertain_exit?(reason) when reason in [:noconnection, :timeout], do: true
  defp uncertain_exit?({:nodedown, _node}), do: true
  defp uncertain_exit?({reason, _call}) when reason in [:noconnection, :timeout], do: true
  defp uncertain_exit?({{:nodedown, _node}, _call}), do: true
  defp uncertain_exit?(_reason), do: false

  @doc "Starts a lobby game for the scoped owner, an account or a guest seated in the room."
  @spec start_game(Scope.t() | nil, Ecto.UUID.t()) ::
          :ok
          | {:error,
             :unauthorized
             | :not_a_participant
             | :not_found
             | :game_archived
             | :game_already_initialized
             | :game_not_ready
             | :too_many_players
             | :timeout
             | {:insufficient_words, %{available: non_neg_integer(), required: pos_integer()}}}
  def start_game(scope, game_id) do
    with_scoped_game(scope, game_id, fn pid, actor_id ->
      GameServer.start_game(pid, actor_id)
    end)
  end

  @doc "Marks the scoped authenticated participant as having given up in an active game."
  @spec give_up_game(Scope.t() | nil, Ecto.UUID.t()) ::
          :ok
          | {:error,
             :unauthorized
             | :not_found
             | :game_archived
             | :not_a_participant
             | :game_not_playing
             | :player_already_out
             | :timeout}
  def give_up_game(scope, game_id) do
    with_scoped_game(scope, game_id, fn pid, actor_id ->
      GameServer.give_up_game(pid, actor_id)
    end)
  end

  @doc """
  Submits a letter guess for the scoped authenticated participant on their turn.

  `word_number` is the 1-based number of the word the player saw when they guessed. When it
  is given and that word has already closed, the guess is refused with
  `{:error, :word_changed}`, so a letter sent just as a word completes never counts on the
  next word. `nil` skips the check.

  `{:error, :turn_timed_out}` when the turn's countdown ended before the guess: the turn
  passed and the letter did not count.
  """
  @spec guess(Scope.t() | nil, Ecto.UUID.t(), String.t(), pos_integer() | nil) ::
          :ok
          | {:error,
             :unauthorized
             | :not_found
             | :game_archived
             | :not_a_participant
             | :game_not_playing
             | :not_player_turn
             | :word_changed
             | :letter_already_guessed
             | :invalid_letter
             | :turn_timed_out
             | :timeout}
  def guess(scope, game_id, letter, word_number \\ nil)

  def guess(%Scope{} = scope, game_id, letter, word_number)
      when is_binary(letter) and
             (is_nil(word_number) or (is_integer(word_number) and word_number > 0)) do
    case WordText.normalize_letter(letter) do
      {:ok, normalized} ->
        with_scoped_game(scope, game_id, fn pid, actor_id ->
          GameServer.guess(pid, actor_id, normalized, word_number)
        end)

      :error ->
        {:error, :invalid_letter}
    end
  end

  def guess(_invalid_scope, _game_id, _letter, _word_number), do: {:error, :unauthorized}

  @doc """
  Transfers ownership of a non-archived game to a participating account for the scoped owner,
  an account or a guest seated in the room.

  Pass `lobby_only: true` to reject transfers outside `:lobby` with `{:error, :game_not_in_lobby}`.
  """
  @spec transfer_ownership(Scope.t() | nil, Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
          :ok
          | {:error,
             :unauthorized
             | :not_a_participant
             | :not_found
             | :game_archived
             | :game_not_in_lobby
             | :already_owner
             | :ineligible_owner
             | :player_not_found
             | :timeout}
  def transfer_ownership(scope, game_id, target_player_id, opts \\ [])

  def transfer_ownership(%Scope{} = scope, game_id, target_player_id, opts)
      when is_binary(target_player_id) and is_list(opts) do
    with_scoped_game(scope, game_id, fn pid, actor_id ->
      GameServer.transfer_ownership(pid, actor_id, target_player_id, opts)
    end)
  end

  def transfer_ownership(_invalid_scope, _game_id, _target_player_id, _opts),
    do: {:error, :unauthorized}

  @doc """
  Restarts a non-playing, non-archived game back to lobby for the scoped owner, an account or
  a guest seated in the room.

  Applies the one-seat rule to every returning player: refused with
  `{:error, {:already_seated, game_id}}` if the owner holds another active room, and drops
  any non-owner participant who already holds another active room.
  """
  @spec restart_game(Scope.t() | nil, Ecto.UUID.t()) ::
          :ok
          | {:error,
             :unauthorized
             | :not_a_participant
             | :not_found
             | :game_archived
             | :game_in_progress
             | :timeout
             | {:already_seated, Ecto.UUID.t()}}
  def restart_game(scope, game_id) do
    with_scoped_game(scope, game_id, fn pid, actor_id ->
      GameServer.restart_game(pid, actor_id)
    end)
  end

  @doc """
  Subscribes the caller to receive updates for the game list.

  ## Returns
    - `:ok` if the subscription is successful
  """
  @spec subscribe_to_game_list() :: :ok | {:error, term()}
  def subscribe_to_game_list do
    GameListNotifier.subscribe()
  end

  defp fetch_game_summary(game_id) do
    case ensure_game_server_available(game_id, fn pid -> {:ok, GameServer.get_game(pid)} end) do
      {:ok, %GameSummary{game_status: :archived}} -> {:error, :game_archived}
      other -> other
    end
  end

  defp ensure_free_seat(player_id, except_game_id) do
    case Repository.seated_game_id(player_id, except: except_game_id) do
      nil -> :ok
      seat_id -> {:error, {:already_seated, seat_id}}
    end
  end

  defp with_scoped_game(scope, game_id, fun) do
    with {:ok, valid_id, actor_id} <- room_actor(scope, game_id) do
      ensure_game_server_available(valid_id, fn pid -> fun.(pid, actor_id) end)
    end
  end

  # The id the scope acts as in this room. An account acts as itself in any room; a guest only
  # in the room of its grant, and only while its seat exists in a room that is not archived.
  defp room_actor(%Scope{} = scope, game_id) do
    with {:ok, valid_id} <- cast_room_id(game_id),
         {:ok, actor_id} <- Scope.room_actor_id(scope, valid_id),
         :ok <- ensure_guest_seat(scope, valid_id, actor_id) do
      {:ok, valid_id, actor_id}
    end
  end

  defp room_actor(_invalid_scope, _game_id), do: {:error, :unauthorized}

  # Presence access is decided here, from the database, never from a caller's projection.
  defp seated_actor(scope, game_id) do
    with {:ok, room_id} <- cast_room_id(game_id),
         {:ok, actor_id} <- Scope.room_actor_id(scope, room_id) do
      if Repository.seated_in_room?(room_id, actor_id),
        do: {:ok, room_id, actor_id},
        else: {:error, :not_a_participant}
    end
  end

  defp presence_topic(game_id), do: Presence.topic(game_id)

  defp cast_room_id(game_id) do
    case Ecto.UUID.cast(game_id) do
      {:ok, valid_id} -> {:ok, valid_id}
      :error -> {:error, :not_found}
    end
  end

  defp ensure_guest_seat(%Scope{player: nil}, room_id, actor_id) do
    if Repository.guest_member?(room_id, actor_id), do: :ok, else: {:error, :not_a_participant}
  end

  defp ensure_guest_seat(%Scope{}, _room_id, _actor_id), do: :ok

  defp ensure_game_server_available(game_id, action) do
    run_with_server(game_id, action, 1)
  end

  defp run_with_server(game_id, action, retries) do
    case GameServer.whereis(game_id) do
      pid when is_pid(pid) ->
        await_and_call_server(pid, game_id, action, retries)

      nil ->
        start_and_run_game_server(game_id, action, retries)
    end
  end

  defp start_and_run_game_server(game_id, action, retries) do
    case Repository.get_game_status(game_id) do
      {:ok, :archived} ->
        {:error, :game_archived}

      {:ok, _status} ->
        case start_supervised_game(game_id, retries) do
          {:ok, ready_pid} -> call_server_action(ready_pid, game_id, action, retries)
          {:error, _reason} = error -> error
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp await_and_call_server(pid, game_id, action, retries) do
    case GameServer.await_ready(pid, game_id) do
      {:ok, ready_pid} ->
        call_server_action(ready_pid, game_id, action, retries)

      {:error, :game_server_unavailable} when retries > 0 ->
        start_and_run_game_server(game_id, action, retries - 1)

      {:error, _reason} = error ->
        error
    end
  end

  defp call_server_action(ready_pid, game_id, action, retries) do
    action.(ready_pid)
  catch
    :exit, {:timeout, _call} ->
      {:error, :timeout}

    :exit, :timeout ->
      {:error, :timeout}

    :exit, {reason, _call} when reason in [:normal, :noproc] ->
      handle_server_shutdown_race(game_id, action, retries)

    :exit, reason when reason in [:normal, :noproc] ->
      handle_server_shutdown_race(game_id, action, retries)
  end

  defp handle_server_shutdown_race(game_id, action, retries) when retries > 0 do
    start_and_run_game_server(game_id, action, retries - 1)
  end

  defp handle_server_shutdown_race(game_id, _action, _retries) do
    case Repository.get_game_status(game_id) do
      {:ok, :archived} -> {:error, :game_archived}
      {:ok, _status} -> {:error, :game_server_unavailable}
      {:error, _reason} = error -> error
    end
  end
end
