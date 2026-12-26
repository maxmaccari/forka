defmodule Forka.Games.RepositoryTest do
  use Forka.DataCase, async: true

  alias Forka.Games.Core
  alias Forka.Games.Core.GameState
  alias Forka.Games.Repository
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.Player
  alias Forka.Games.Schemas.Word
  alias Forka.Games.Schemas.WordOptions

  test "the game player changeset takes turn position from the game state" do
    player = %GamePlayer{player_id: Ecto.UUID.generate(), position: 1}
    changeset = GamePlayer.changeset(player, %{position: 5})

    assert get_field(changeset, :position) == 1
  end

  @tag audit_f05: true
  test "reloading a saved game restores the exact turn order" do
    game = insert(:game)
    player_one = to_games_player(insert(:player))
    player_two = to_games_player(insert(:player))
    {:ok, state} = Repository.get_game_state(game.id)
    {:ok, state} = Core.join_game(state, player_one)
    {:ok, state} = Core.join_game(state, player_two)
    {:ok, state} = Repository.save_game_state(state)

    player_one_state = Enum.find(Map.values(state.game_players), &(&1.player_id == player_one.id))
    player_two_state = Enum.find(Map.values(state.game_players), &(&1.player_id == player_two.id))

    state =
      %{state | game_players: %{0 => player_two_state, 1 => player_one_state}}
      |> Core.set_words([
        Word.new("cat", "Animals"),
        Word.new("dog", "Animals"),
        Word.new("fox", "Animals"),
        Word.new("owl", "Animals")
      ])

    {:ok, state} = Core.start_game(state, state.owner.id)
    assert {:ok, _state} = Repository.save_game_state(state)
    {:ok, reloaded} = Repository.get_game_state(game.id)

    assert reloaded.game_players[0].position == 0
    assert reloaded.game_players[1].position == 1
    assert reloaded.game_players[0].player_id == player_two.id
    assert reloaded.game_players[1].player_id == player_one.id
    assert Core.get_current_player(reloaded).id == player_two.id
  end

  describe "get_random_words/2" do
    test "returns the specified number of random words" do
      # Create categories and words
      category1 = insert(:category, name: "Animals", language: "en")
      category2 = insert(:category, name: "Colors", language: "en")
      category3 = insert(:category, name: "Animais", language: "pt")

      insert(:word, text: "dog", hint: "Barks", category: category1)
      insert(:word, text: "cat", hint: "Meows", category: category1)
      insert(:word, text: "blue", hint: "Color of the sky", category: category2)
      insert(:word, text: "red", hint: "Color of blood", category: category2)
      insert(:word, text: "cachorro", hint: "Late", category: category3)

      # Test default count, it will load words from the the default language (en)
      words = Repository.get_random_words()
      assert length(words) == 4
      assert %{text: _, hint: _, category: _, language: _} = List.first(words)

      # Test with specific count
      words = Repository.get_random_words(2)
      assert length(words) == 2

      assert Enum.all?(words, fn word ->
               is_map(word) and Map.has_key?(word, :text) and Map.has_key?(word, :category)
             end)

      # Test with language filter
      word_options = %WordOptions{language: "en"}
      en_words = Repository.get_random_words(5, word_options)
      assert length(en_words) == 4
      assert Enum.all?(en_words, fn word -> word.language == "en" end)

      word_options = %WordOptions{language: "pt"}
      pt_words = Repository.get_random_words(5, word_options)
      assert length(pt_words) == 1
      assert Enum.all?(pt_words, fn word -> word.language == "pt" end)

      # Test with category_ids filter
      word_options = %WordOptions{category_ids: [category1.id]}
      category_words = Repository.get_random_words(5, word_options)
      assert length(category_words) == 2
      assert Enum.all?(category_words, fn word -> word.category == "Animals" end)
    end

    test "returns distinct playable Word structs and ignores accent/case duplicates and empty text" do
      cat_a = insert(:category, name: "Comida", language: "pt")
      cat_b = insert(:category, name: "Bebidas", language: "pt")

      insert(:word, text: "café", category: cat_a)
      insert(:word, text: "cafe", category: cat_a)
      insert(:word, text: "CAFÉ", category: cat_b)
      insert(:word, text: "pão", category: cat_a)
      insert(:word, text: "suco", category: cat_b)
      insert(:word, text: "bolo", category: cat_a)
      Repo.insert!(%Forka.Words.Word{text: "   ", category_id: cat_a.id})
      Repo.insert!(%Forka.Words.Word{text: "---", category_id: cat_b.id})

      opts = %WordOptions{language: "pt", category_ids: [cat_a.id, cat_b.id]}
      words = Repository.get_random_words(4, opts)

      assert length(words) == 4
      assert Enum.all?(words, &Word.playable?/1)

      keys = words |> Enum.map(&Word.normalized_key/1) |> MapSet.new()
      assert keys == MapSet.new(["cafe", "pao", "suco", "bolo"])
    end
  end

  test "AC-04: a match in play keeps its words when the catalog words break a rule" do
    category = insert(:category, language: "en")
    for text <- ~w(cat dog fox owl), do: insert(:word, text: text, category: category)

    {:ok, state} = Repository.get_game_state(insert(:game).id)
    {:ok, state} = Core.join_game(state, to_games_player(insert(:player)))
    {:ok, state} = Core.join_game(state, to_games_player(insert(:player)))
    state = Core.set_words(state, Repository.get_random_words(4, language: "en"))
    {:ok, state} = Core.start_game(state, state.owner.id)
    {:ok, _state} = Repository.save_game_state(state)

    break = from w in Forka.Words.Word, update: [set: [text: fragment("? || '2'", w.text)]]
    Repo.update_all(break, [])

    assert Repository.count_available_words(language: "en") == 0
    {:ok, reloaded} = Repository.get_game_state(state.id)
    texts = for {_position, game_word} <- reloaded.game_words, do: game_word.word.text
    assert Enum.sort(texts) == ~w(cat dog fox owl)
  end

  describe "count_available_words/1" do
    test "normalizes legacy keyword word_options for get_random_words/2 and count_available_words/1" do
      cat_pt = insert(:category, name: "Animais", language: "pt")
      insert(:word, text: "gato", category: cat_pt)
      insert(:word, text: "pato", category: cat_pt)

      assert Repository.count_available_words(language: "pt") == 2
      assert length(Repository.get_random_words(2, language: "pt")) == 2
    end
  end

  describe "get_player/1" do
    test "returns the player with given id" do
      %{id: id, username: username} = player = insert(:player)
      assert %Player{id: ^id, username: ^username} = Repository.get_player(player.id)
    end

    test "returns nil when player does not exist" do
      assert Repository.get_player(Ecto.UUID.generate()) == nil
    end
  end

  describe "insert_game/1" do
    @valid_attrs %{
      name: "Test Game",
      max_players: 4
    }

    test "successfully inserts a game with valid parameters" do
      player = insert(:player)

      assert {:ok, inserted_game} = Repository.insert_game(player.id, @valid_attrs)
      assert inserted_game.name == "Test Game"
      assert inserted_game.max_players == 4
      assert inserted_game.status == :lobby
      assert inserted_game.owner_id == player.id
    end

    test "returns error changeset with invalid parameters" do
      player = insert(:player)

      # Test with invalid name (nil)
      invalid_attrs = %{@valid_attrs | name: nil}
      assert {:error, changeset} = Repository.insert_game(player.id, invalid_attrs)
      assert "can't be blank" in errors_on(changeset).name

      # Test with invalid max_players (negative)
      invalid_attrs = %{@valid_attrs | max_players: -1}
      assert {:error, changeset} = Repository.insert_game(player.id, invalid_attrs)
      assert errors_on(changeset).max_players

      # Test with invalid word_options
      invalid_attrs = Map.put(@valid_attrs, :word_options, %{language: nil})
      assert {:error, changeset} = Repository.insert_game(player.id, invalid_attrs)
      assert %{word_options: %{language: ["can't be blank"]}} = errors_on(changeset)

      # Test with non-existent player ID
      assert {:error, changeset} = Repository.insert_game(Ecto.UUID.generate(), @valid_attrs)
      assert errors_on(changeset).owner_id
    end

    test "ignores non-permitted parameters" do
      player = insert(:player)

      # Include non-permitted parameters
      attrs_with_extra =
        Map.merge(@valid_attrs, %{
          status: :playing,
          current_game_word_index: 5,
          current_game_player_index: 2,
          non_existent_field: "should be ignored"
        })

      assert {:ok, inserted_game} = Repository.insert_game(player.id, attrs_with_extra)

      # Verify that non-permitted parameters were ignored
      assert inserted_game.name == "Test Game"
      assert inserted_game.max_players == 4
      # Default value, not the one we tried to set
      assert inserted_game.status == :lobby
      assert inserted_game.current_game_word_index == nil
      assert inserted_game.current_game_player_index == nil
      refute Map.has_key?(inserted_game, :non_existent_field)
    end

    test "gives each room a six-character code from the code alphabet" do
      player = insert(:player)

      assert {:ok, first} = Repository.insert_game(player.id, @valid_attrs)
      assert {:ok, second} = Repository.insert_game(player.id, @valid_attrs)

      assert first.code =~ ~r/\A[0-9A-HJKMNP-TV-Z]{6}\z/
      assert second.code =~ ~r/\A[0-9A-HJKMNP-TV-Z]{6}\z/
      assert first.code != second.code
      assert Repo.get!(Game, first.id).code == first.code
    end

    test "tries the next code when the first one is taken" do
      player = insert(:player)
      insert(:game, code: "TAKEN0")

      assert {:ok, game} =
               Repository.insert_game(player.id, @valid_attrs,
                 code_generator: code_sequence(["TAKEN0", "FRESH1"])
               )

      assert game.code == "FRESH1"
      assert Repo.aggregate(from(g in Game, where: g.owner_id == ^player.id), :count) == 1
    end

    test "gives up with a code error after five taken codes" do
      player = insert(:player)
      insert(:game, code: "TAKEN0")
      test_pid = self()

      generator = fn ->
        send(test_pid, :code_drawn)
        "TAKEN0"
      end

      assert {:error, changeset} =
               Repository.insert_game(player.id, @valid_attrs, code_generator: generator)

      assert "has already been taken" in errors_on(changeset).code
      for _ <- 1..5, do: assert_received(:code_drawn)
      refute_received :code_drawn
    end

    test "retries a taken code inside a caller's transaction" do
      player = insert(:player)
      insert(:game, code: "TAKEN0")

      assert {:ok, game} =
               Repo.transact(fn ->
                 Repository.insert_game(player.id, @valid_attrs,
                   code_generator: code_sequence(["TAKEN0", "FRESH1"])
                 )
               end)

      assert game.code == "FRESH1"
      assert [%Game{id: room_id}] = Repo.all(from(g in Game, where: g.owner_id == ^player.id))
      assert room_id == game.id

      assert [%GamePlayer{player_id: seated_id}] =
               Repo.all(from(gp in GamePlayer, where: gp.game_id == ^game.id))

      assert seated_id == player.id
    end
  end

  describe "get_game_state/1" do
    test "returns a game state when the game exists" do
      game = insert(:game)

      assert {:ok, %GameState{} = game_state} = Repository.get_game_state(game.id)
      assert game_state.id == game.id
      assert game_state.name == game.name
      assert game_state.max_players == game.max_players
      assert game_state.status == :lobby
    end

    test "returns error when game does not exist" do
      assert {:error, :not_found} = Repository.get_game_state(UUID.uuid4())
    end
  end

  describe "update_game_state/1" do
    test "successfully updates a game" do
      # Create a game first
      game = insert(:game)
      {:ok, game_state} = Repository.get_game_state(game.id)

      # Modify the game state
      updated_game_state = %{
        game_state
        | name: "Updated Game Name",
          max_players: 6,
          word_options: %{
            game_state.word_options
            | language: "pt",
              category_ids: ["category1", "category2"]
          }
      }

      # Save the updated game state
      assert {:ok, saved_game_state} = Repository.save_game_state(updated_game_state)
      assert saved_game_state.id == game_state.id
      assert saved_game_state.name == "Updated Game Name"
      assert saved_game_state.max_players == 6
      assert saved_game_state.word_options.language == "pt"
      assert saved_game_state.word_options.category_ids == ["category1", "category2"]

      # Verify the change was persisted
      {:ok, reloaded_game_state} = Repository.get_game_state(game.id)
      assert reloaded_game_state.name == "Updated Game Name"
      assert reloaded_game_state.max_players == 6
      assert reloaded_game_state.word_options.language == "pt"
      assert reloaded_game_state.word_options.category_ids == ["category1", "category2"]
    end

    test "returns error changeset when updating with invalid params" do
      # Create a game first
      game = insert(:game)
      {:ok, game_state} = Repository.get_game_state(game.id)

      # Modify the game state with invalid data
      invalid_game_state = %{
        game_state
        | # Empty name is invalid
          name: "",
          # Max players > 6 is invalid
          max_players: 10
      }

      # Attempt to save the invalid game state
      assert {:error, changeset} = Repository.save_game_state(invalid_game_state)

      # Verify the changeset contains the expected errors
      assert "can't be blank" in errors_on(changeset).name
      assert "must be between 2 and 6 players" in errors_on(changeset).max_players

      # Verify the original game was not changed
      {:ok, unchanged_game_state} = Repository.get_game_state(game.id)
      assert unchanged_game_state.name == game_state.name
      assert unchanged_game_state.max_players == game_state.max_players
    end

    test "returns not_found when the game row is gone" do
      game = insert(:game)
      {:ok, game_state} = Repository.get_game_state(game.id)
      Repo.delete!(game)

      assert Repository.save_game_state(%{game_state | name: "Renamed"}) == {:error, :not_found}
    end

    test "rejects saving a game state with an alive player at zero lives" do
      owner = to_games_player(insert(:player))
      player2 = to_games_player(insert(:player))
      game = insert(:game, owner_id: owner.id)

      {:ok, game_state} = Repository.get_game_state(game.id)
      {:ok, game_state} = Core.join_game(game_state, owner)
      {:ok, game_state} = Core.join_game(game_state, player2)
      {:ok, saved_state} = Repository.save_game_state(game_state)

      corrupt_players =
        Map.update!(saved_state.game_players, 0, fn gp -> %{gp | status: :alive, lives: 0} end)

      assert {:error, changeset} =
               Repository.save_game_state(%{saved_state | game_players: corrupt_players})

      assert %{lives: ["must be greater than 0 while player is alive"]} in errors_on(changeset).game_players
    end

    test "saves a complete game state with players, words, and guesses in playing state" do
      # Create a game with an owner
      owner = to_games_player(insert(:player))
      game = insert(:game, owner_id: owner.id)

      # Add players to the game
      player1 = to_games_player(insert(:player))
      player2 = to_games_player(insert(:player))
      player3 = to_games_player(insert(:player))

      # Get the initial game state
      {:ok, game_state} = Repository.get_game_state(game.id)

      # Add players to the game using Game module
      {:ok, game_state} = Core.join_game(game_state, player1)
      {:ok, game_state} = Core.join_game(game_state, player2)
      {:ok, game_state} = Core.join_game(game_state, player3)

      # Add words to the game
      words = [
        %Word{
          text: "apple",
          hint: "A fruit",
          category: "Food",
          language: "en"
        },
        %Word{
          text: "banana",
          hint: "Yellow fruit",
          category: "Food",
          language: "en"
        },
        %Word{
          text: "orange",
          hint: "Citrus fruit",
          category: "Food",
          language: "en"
        },
        %Word{
          text: "grape",
          hint: "Small fruit",
          category: "Food",
          language: "en"
        },
        %Word{
          text: "melon",
          hint: "Sweet fruit",
          category: "Food",
          language: "en"
        },
        %Word{
          text: "peach",
          hint: "Fuzzy fruit",
          category: "Food",
          language: "en"
        }
      ]

      # Set words using Game module
      game_state = Core.set_words(game_state, words)

      # Start the game
      {:ok, game_state} = Core.start_game(game_state, owner.id)

      # Make some guesses
      {:ok, game_state} = Core.guess(game_state, player1.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, game_state} = Core.guess(game_state, player1.id, "p", ~U[2026-01-02 03:04:05Z])
      {:ok, game_state} = Core.guess(game_state, player1.id, "z", ~U[2026-01-02 03:04:05Z])

      {:ok, game_state} = Core.guess(game_state, player2.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, game_state} = Core.guess(game_state, player2.id, "e", ~U[2026-01-02 03:04:05Z])

      # Save the complete game state
      assert {:ok, saved_game_state} = Repository.save_game_state(game_state)

      # Verify the game state was saved correctly
      assert saved_game_state.status == :playing
      assert saved_game_state.current_game_word_index == 1
      assert saved_game_state.current_game_player_index == 1

      # Verify players were saved
      assert map_size(saved_game_state.game_players) == 3

      # Verify words were saved
      assert map_size(saved_game_state.game_words) == 6
      assert saved_game_state.game_words[0].word.text == "apple"
      assert saved_game_state.game_words[1].word.text == "banana"
      assert saved_game_state.game_words[2].word.text == "orange"

      # Verify guesses were saved
      assert length(saved_game_state.game_words[0].guesses) == 5
      assert Enum.any?(saved_game_state.game_words[0].guesses, &(&1.letter == "a"))
      assert Enum.any?(saved_game_state.game_words[0].guesses, &(&1.letter == "p"))
      assert Enum.any?(saved_game_state.game_words[0].guesses, &(&1.letter == "z"))
      assert Enum.any?(saved_game_state.game_words[0].guesses, &(&1.letter == "l"))
      assert Enum.any?(saved_game_state.game_words[0].guesses, &(&1.letter == "e"))

      assert saved_game_state.game_words[0].finished_by_id == player2.id

      # Verify player lives (player who guessed incorrectly should have lost a life)
      incorrect_player =
        Enum.find(Map.values(saved_game_state.game_players), &(&1.player_id == player1.id))

      assert incorrect_player.lives < 6

      # Reload the game state to verify persistence
      {:ok, reloaded_game_state} = Repository.get_game_state(game.id)
      assert reloaded_game_state.status == :playing
      assert map_size(reloaded_game_state.game_players) == 3
      assert map_size(reloaded_game_state.game_words) == 6
      assert length(reloaded_game_state.game_words[0].guesses) == 5

      assert reloaded_game_state.current_game_word_index == 1
      assert reloaded_game_state.current_game_player_index == 1
    end

    test "rejects updates to fields when game is archived" do
      player = insert(:player)
      archived_game = insert(:game, owner: player, status: :archived)

      {:ok, archived_state} = Repository.get_game_state(archived_game.id)

      updated_archived_state = %{
        archived_state
        | name: "New Archived Name",
          max_players: 6,
          current_game_word_index: 3,
          current_game_player_index: 2
      }

      # Should reject all changes in archived state
      assert {:error, _reason} = Repository.save_game_state(updated_archived_state)
    end

    test "allows ownership transfer to another player" do
      owner = insert(:player) |> to_games_player()
      player2 = insert(:player) |> to_games_player()
      player3 = insert(:player) |> to_games_player()

      game = insert(:game, owner: owner, status: :lobby)

      # Get the game state
      {:ok, game_state} = Repository.get_game_state(game.id)

      # Add players to the game
      {:ok, game_state} = Core.join_game(game_state, player2)
      {:ok, game_state} = Core.join_game(game_state, player3)

      # Transfer ownership to player2
      {:ok, updated_game_state} =
        Core.transfer_ownership_to_player(game_state, owner.id, player2.id)

      # Save the updated game state
      assert {:ok, saved_game_state} = Repository.save_game_state(updated_game_state)

      # Verify ownership was transferred
      assert saved_game_state.owner.id == player2.id

      # Reload the game state to verify persistence
      {:ok, reloaded_game_state} = Repository.get_game_state(game.id)
      assert reloaded_game_state.owner.id == player2.id

      # Test ownership transfer in playing state
      playing_game_state =
        Core.set_words(saved_game_state, [
          Word.new("apple", "fruits"),
          Word.new("banana", "fruits"),
          Word.new("cherry", "fruits"),
          Word.new("mango", "fruits")
        ])

      {:ok, playing_game_state} = Core.start_game(playing_game_state, player2.id)

      # Transfer ownership to player3 while game is in progress
      {:ok, updated_playing_state} =
        Core.transfer_ownership_to_player(playing_game_state, player2.id, player3.id)

      assert {:ok, saved_playing_state} = Repository.save_game_state(updated_playing_state)

      # Verify ownership was transferred in playing state
      assert saved_playing_state.owner.id == player3.id
      assert saved_playing_state.status == :playing
    end

    test "allows saving an archived game with nil owner after owner deletion while still requiring owner_id for non-archived games" do
      owner = insert(:player, username: "lia")
      game = insert(:game, owner: owner, status: :lobby)

      Forka.TestHelpers.legacy_delete_player!(owner)
      {:ok, ownerless_state} = Repository.get_game_state(game.id)
      assert ownerless_state.owner == nil

      # Non-archived save with nil owner still fails validation
      assert {:error, non_archived_cs} =
               Repository.save_game_state(%{ownerless_state | name: "Still Lobby"})

      assert "can't be blank" in errors_on(non_archived_cs).owner_id

      # Archiving an ownerless game succeeds so empty rooms can be closed cleanly
      {:ok, archived_state} = Core.archive_game(ownerless_state)
      assert {:ok, saved} = Repository.save_game_state(archived_state)
      assert saved.status == :archived
      assert saved.owner == nil
    end
  end

  describe "backoffice subscriptions" do
    test "broadcasts backpex:created event when a game is inserted" do
      owner = insert(:player)

      # Subscribe to the backoffice topic
      Phoenix.PubSub.subscribe(Forka.PubSub, "games")

      # Insert a new game
      {:ok, game} = Repository.insert_game(owner.id, %{name: "Test Game", max_players: 4})
      game_id = game.id

      # Assert we receive the broadcast
      assert_receive {"backpex:created", %{id: ^game_id} = broadcasted_game}
      assert broadcasted_game.name == "Test Game"
    end

    test "broadcasts backpex:updated when a game state is saved" do
      owner = insert(:player) |> to_games_player()
      game = insert(:game, owner: owner, status: :lobby)
      game_id = game.id

      {:ok, game_state} = Repository.get_game_state(game.id)

      # Subscribe to the backoffice topic
      Phoenix.PubSub.subscribe(Forka.PubSub, "games")

      # Update the game state
      updated_game_state = %{game_state | name: "Updated Game Name"}
      {:ok, _saved_state} = Repository.save_game_state(updated_game_state)

      # Assert we receive the broadcast
      assert_receive {"backpex:updated", %{id: ^game_id} = broadcasted_game}
      assert broadcasted_game.name == "Updated Game Name"
    end
  end

  describe "existing_player_ids/1" do
    test "returns only player IDs that still exist in persistence" do
      kept = insert(:player)
      deleted = insert(:player)
      missing_id = Ecto.UUID.generate()

      Repo.delete!(deleted)

      assert Repository.existing_player_ids([]) == []

      result = Repository.existing_player_ids([kept.id, deleted.id, missing_id, kept.id])
      assert result == [kept.id]
    end

    test "AC-G3: a deleted player is neither an existing player nor joinable" do
      kept = insert(:player, username: "lia")
      gone = insert(:player, username: "bruno")

      {:ok, _deleted} =
        Forka.Players.delete_player(Forka.Scope.for_admin(Forka.Factory.insert(:admin)), gone)

      assert Repository.existing_player_ids([kept.id, gone.id]) == [kept.id]
      assert Repository.get_player(gone.id) == nil

      assert %Forka.Games.Schemas.Player{id: kept_id, username: "lia", guest?: false} =
               Repository.get_player(kept.id)

      assert kept_id == kept.id
    end
  end

  describe "list_active_game_ids_for_player/1" do
    test "returns distinct non-archived game IDs where the player is owner or seated and excludes archived rooms" do
      player = insert(:player, username: "lia")
      other = insert(:player, username: "bruno")

      # Owned + seated lobby room
      {:ok, owned_seated} = Repository.insert_game(player.id, %{name: "Dona", max_players: 4})

      # Owned room without game_players row
      owned_only = insert(:game, owner: player, status: :lobby, name: "So Dona")

      # Seated as non-owner in another player's playing room
      {:ok, seated_non_owner} =
        Repository.insert_game(other.id, %{name: "Convidada", max_players: 4})

      {:ok, state} = Repository.get_game_state(seated_non_owner.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(player.id))
      {:ok, _} = Repository.save_game_state(%{state | status: :playing})

      # Archived rooms (owned and seated) must be excluded
      {:ok, archived_owned} =
        Repository.insert_game(player.id, %{name: "Arquivada", max_players: 4})

      {:ok, arch_state} = Repository.get_game_state(archived_owned.id)
      {:ok, archived} = Core.archive_game(arch_state)
      {:ok, _} = Repository.save_game_state(archived)

      # Unrelated active room must be excluded
      {:ok, _unrelated} = Repository.insert_game(other.id, %{name: "Outra", max_players: 4})

      ids = Repository.list_active_game_ids_for_player(player.id)

      assert Enum.sort(ids) ==
               Enum.sort([owned_seated.id, owned_only.id, seated_non_owner.id])

      assert length(ids) == 3
    end

    test "EDGE-G2: finished and game_over rooms are not active for removal" do
      player = insert(:player)
      finished = insert(:game, owner: player, status: :finished)
      over = insert(:game, owner: player, status: :game_over)

      assert Repository.list_active_game_ids_for_player(player.id) == []
      refute Repository.player_active_in_game?(finished.id, player.id)
      refute Repository.player_active_in_game?(over.id, player.id)
    end
  end

  describe "player_active_in_game?/2" do
    test "returns true only for non-archived games where the player is owner or seated" do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      outsider = insert(:player, username: "caio")

      {:ok, game} = Repository.insert_game(owner.id, %{name: "Ativa", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(guest.id))
      {:ok, _} = Repository.save_game_state(state)

      assert Repository.player_active_in_game?(game.id, owner.id)
      assert Repository.player_active_in_game?(game.id, guest.id)
      refute Repository.player_active_in_game?(game.id, outsider.id)
      refute Repository.player_active_in_game?(UUID.uuid4(), owner.id)

      {:ok, archived_state} = Repository.get_game_state(game.id)
      {:ok, archived} = Core.archive_game(archived_state)
      {:ok, _} = Repository.save_game_state(archived)

      refute Repository.player_active_in_game?(game.id, owner.id)
      refute Repository.player_active_in_game?(game.id, guest.id)
    end
  end

  describe "get_game_status/1" do
    test "returns the persisted game status or :not_found without preloading associations" do
      game = insert(:game, status: :lobby)
      archived = insert(:game, status: :archived)

      assert {:ok, :lobby} = Repository.get_game_status(game.id)
      assert {:ok, :archived} = Repository.get_game_status(archived.id)
      assert {:error, :not_found} = Repository.get_game_status(UUID.uuid4())
    end
  end

  describe "reconcile_game_state/2" do
    test "locks and reconciles an ownerless game atomically, and treats archived or missing games cleanly" do
      owner = insert(:player, username: "lia")
      {:ok, game} = Repository.insert_game(owner.id, %{name: "Orfa", max_players: 4})
      Forka.TestHelpers.legacy_delete_player!(owner)

      assert {:ok, :reconciled, prev, saved} =
               Repository.reconcile_game_state(game.id, &Core.reconcile_missing_players/2)

      assert prev.status == :lobby
      assert saved.status == :archived
      assert saved.owner == nil

      # Second reconciliation sees already-archived row and returns :unchanged without raising
      assert {:ok, :unchanged, archived} =
               Repository.reconcile_game_state(game.id, &Core.reconcile_missing_players/2)

      assert archived.status == :archived

      assert {:error, :not_found} =
               Repository.reconcile_game_state(UUID.uuid4(), &Core.reconcile_missing_players/2)
    end

    test "EDGE-G1: treats a deleted owner as gone and hands the room to the next seat" do
      owner = insert(:player, username: "lia")
      member = insert(:player, username: "bruno")
      {:ok, game} = Repository.insert_game(owner.id, %{name: "Herança", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(member.id))
      {:ok, _saved} = Repository.save_game_state(state)

      {:ok, _deleted} =
        Forka.Players.delete_player(Forka.Scope.for_admin(Forka.Factory.insert(:admin)), owner)

      assert {:ok, :reconciled, _previous, saved} =
               Repository.reconcile_game_state(game.id, &Core.reconcile_missing_players/2)

      assert saved.status == :lobby
      assert {saved.owner.id, saved.owner.username} == {member.id, "bruno"}

      assert Enum.map(saved.game_players, fn {_pos, seat} -> seat.player.username end) == [
               "bruno"
             ]
    end
  end

  describe "persisted seat position turn resolution" do
    test "deleting the active turn player in the last seat wraps turn to the next alive seat on reload" do
      owner = insert(:player, username: "lia")
      p1 = insert(:player, username: "bruno")
      p2 = insert(:player, username: "caio")

      words =
        for text <- ~w(alfa bravo charlie delta echo foxtrot),
            do: Word.new(text, "Geral")

      {:ok, game} = Repository.insert_game(owner.id, %{name: "Wrap Turno", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(p1.id))
      {:ok, state} = Core.join_game(state, Repository.get_player(p2.id))
      {:ok, playing} = state |> Core.set_words(words) |> Core.start_game(owner.id)

      # Seat 2 (p2) is up when p2 is deleted from persistence
      {:ok, _saved} = Repository.save_game_state(%{playing | current_game_player_index: 2})
      Forka.TestHelpers.legacy_delete_player!(p2)

      {:ok, reloaded} = Repository.get_game_state(game.id)
      assert reloaded.current_game_player_index == 0
      assert Core.get_current_player(reloaded).id == owner.id
    end

    test "reload preserves order and next opener across words" do
      owner = insert(:player, username: "lia")
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")

      words = for text <- ~w(sol mar lua céu paz luz), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Repository.insert_game(owner.id, %{name: "Reload Ordem", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(p2.id))
      {:ok, state} = Core.join_game(state, Repository.get_player(p3.id))

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, p2.id, p3.id])
        |> Core.start_game(owner.id)

      # p2 gives up on word 1; owner closes word 1 -> word 2 opens with p3 (seat 2)
      {:ok, s} = Core.give_up_game(playing, p2.id)
      {:ok, s} = Core.guess(s, owner.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = Core.guess(s, owner.id, "l", ~U[2026-01-02 03:04:05Z])
      assert {:ok, _saved} = Repository.save_game_state(w2)

      {:ok, reloaded} = Repository.get_game_state(game.id)
      assert reloaded.current_game_word_index == 1
      assert reloaded.current_game_player_index == 2
      assert reloaded.current_word_opener_index == 2
      assert Core.get_current_player(reloaded).id == p3.id
      assert Enum.map(0..2, &reloaded.game_players[&1].player_id) == [owner.id, p2.id, p3.id]

      # After reload, completing word 2 wraps to owner (seat 0), skipping :dead p2
      {:ok, s} = Core.guess(reloaded, p3.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, p3.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, w3} = Core.guess(s, p3.id, "r", ~U[2026-01-02 03:04:05Z])
      assert w3.current_game_player_index == 0
      assert Core.get_current_player(w3).id == owner.id
    end

    test "reload after sit-out skip keeps the same word opener" do
      ana = insert(:player, username: "ana")
      hugo = insert(:player, username: "hugo")
      caio = insert(:player, username: "caio")

      words = for text <- ~w(sol mar lua céu paz luz), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Repository.insert_game(ana.id, %{name: "Reload SitOut", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(hugo.id))
      {:ok, state} = Core.join_game(state, Repository.get_player(caio.id))

      {:ok, w1} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([ana.id, hugo.id, caio.id])
        |> Core.start_game(ana.id)

      # Reach word 4 (opener ana, hugo at 1 life) so only hugo sits out word 4
      {:ok, s} = Core.guess(w1, ana.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, ana.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = Core.guess(s, ana.id, "l", ~U[2026-01-02 03:04:05Z])

      {:ok, s} = Core.guess(w2, hugo.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, caio.id, "x", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, ana.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, ana.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, w3} = Core.guess(s, ana.id, "r", ~U[2026-01-02 03:04:05Z])

      w3_misses = [
        {caio.id, "z"},
        {ana.id, "x"},
        {hugo.id, "v"},
        {caio.id, "b"},
        {ana.id, "n"},
        {hugo.id, "m"},
        {caio.id, "q"},
        {ana.id, "w"},
        {hugo.id, "e"},
        {caio.id, "r"},
        {ana.id, "y"},
        {hugo.id, "i"},
        {caio.id, "p"}
      ]

      s =
        Enum.reduce(w3_misses, w3, fn {pid, l}, acc ->
          {:ok, next} = Core.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z])
          next
        end)

      {:ok, s} = Core.guess(s, ana.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, ana.id, "u", ~U[2026-01-02 03:04:05Z])
      {:ok, w4} = Core.guess(s, ana.id, "a", ~U[2026-01-02 03:04:05Z])

      # Word 4: ana misses 1, hugo sits out, caio closes -> word 5 skips hugo and opens with caio
      {:ok, s} = Core.guess(w4, ana.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, hugo.id, "x", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, caio.id, "c", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, caio.id, "e", ~U[2026-01-02 03:04:05Z])
      {:ok, w5} = Core.guess(s, caio.id, "u", ~U[2026-01-02 03:04:05Z])
      assert {:ok, _saved} = Repository.save_game_state(w5)

      {:ok, reloaded} = Repository.get_game_state(game.id)
      assert reloaded.current_game_word_index == 4
      assert reloaded.current_game_player_index == 2
      assert reloaded.current_word_opener_index == 2
      assert Core.get_current_player(reloaded).id == caio.id

      # Completing word 5 after reload wraps to ana (seat 0)
      {:ok, s} = Core.guess(reloaded, caio.id, "p", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, caio.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, w6} = Core.guess(s, caio.id, "z", ~U[2026-01-02 03:04:05Z])
      assert Core.get_current_player(w6).id == ana.id
    end

    test "reload preserves opener cursor after removing opener" do
      owner = insert(:player, username: "lia")
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")

      words = for text <- ~w(sol mar lua céu paz luz), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Repository.insert_game(owner.id, %{name: "Reload Remove", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(p2.id))
      {:ok, state} = Core.join_game(state, Repository.get_player(p3.id))

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, p2.id, p3.id])
        |> Core.start_game(owner.id)

      # Complete word 1 ("sol") -> word 2 ("mar") opens with p2 (seat 1)
      {:ok, s} = Core.guess(playing, owner.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = Core.guess(s, owner.id, "l", ~U[2026-01-02 03:04:05Z])
      assert {:ok, saved_w2} = Repository.save_game_state(w2)

      # Remove opener p2 mid-word 2, save, and reload from Postgres
      assert {:changed, after_remove} = Core.remove_player(saved_w2, p2.id)
      assert {:ok, _saved_after_remove} = Repository.save_game_state(after_remove)

      {:ok, reloaded} = Repository.get_game_state(game.id)
      assert reloaded.current_word_opener_index == 0

      # Completing word 2 after reload opens word 3 with p3 (first eligible after p2's old seat 1)
      actor = Core.get_current_player(reloaded)
      {:ok, s} = Core.guess(reloaded, actor.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, actor.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, w3} = Core.guess(s, actor.id, "r", ~U[2026-01-02 03:04:05Z])
      assert Core.get_current_player(w3).id == p3.id
    end

    test "reload after cascade delete of seat zero opener" do
      owner = insert(:player, username: "lia")
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")

      words = for text <- ~w(sol mar lua céu paz luz), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Repository.insert_game(owner.id, %{name: "Cascade Seat0", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(p2.id))
      {:ok, state} = Core.join_game(state, Repository.get_player(p3.id))

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, p2.id, p3.id])
        |> Core.start_game(owner.id)

      assert {:ok, _saved} = Repository.save_game_state(playing)

      # Cascade-delete seat 0 opener directly in Postgres (no running GameServer / no :player_left)
      Forka.TestHelpers.legacy_delete_player!(owner)

      {:ok, reloaded} = Repository.get_game_state(game.id)
      assert reloaded.current_word_opener_index == 1
      assert Core.get_current_player(reloaded).id == p2.id

      # Completing word 1 wraps past seat 1 (p3) to seat 0 (p2, first eligible after owner's old seat 0)
      {:ok, s} = Core.guess(reloaded, p2.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, p2.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = Core.guess(s, p2.id, "l", ~U[2026-01-02 03:04:05Z])
      assert Core.get_current_player(w2).id == p2.id
    end
  end

  describe "seated_game_ids_for_players/2" do
    test "returns newest active :lobby/:playing seat per player excluding except_game_id and ignoring ended/archived rooms" do
      lia = insert(:player)
      bruno = insert(:player)
      caio = insert(:player)
      duda = insert(:player)

      ended_room =
        insert(:game,
          owner: lia,
          status: :finished,
          game_player: [
            %GamePlayer{player_id: lia.id, position: 0},
            %GamePlayer{player_id: bruno.id, position: 1},
            %GamePlayer{player_id: caio.id, position: 2},
            %GamePlayer{player_id: duda.id, position: 3}
          ]
        )

      bruno_lobby =
        insert(:game,
          owner: bruno,
          status: :lobby,
          game_player: [%GamePlayer{player_id: bruno.id, position: 0}]
        )

      caio_playing =
        insert(:game,
          owner: caio,
          status: :playing,
          game_player: [%GamePlayer{player_id: caio.id, position: 0}]
        )

      for status <- [:finished, :game_over, :archived] do
        insert(:game,
          owner: duda,
          status: status,
          game_player: [%GamePlayer{player_id: duda.id, position: 0}]
        )
      end

      assert Repository.seated_game_ids_for_players([], ended_room.id) == %{}

      assert Repository.seated_game_ids_for_players(
               [lia.id, bruno.id, caio.id, duda.id],
               ended_room.id
             ) == %{
               bruno.id => bruno_lobby.id,
               caio.id => caio_playing.id
             }

      # Excluding bruno_lobby itself ignores that room
      assert Repository.seated_game_ids_for_players([bruno.id], bruno_lobby.id) == %{}
    end
  end

  describe "awaiting_rematch_game_id/2" do
    test "returns the newest recent ended room the player sits in without owning it" do
      lia = insert(:player)
      bruno = insert(:player)
      since = DateTime.add(DateTime.utc_now(), -3600)

      seats = fn ->
        [
          %GamePlayer{player_id: lia.id, position: 0},
          %GamePlayer{player_id: bruno.id, position: 1}
        ]
      end

      old = insert(:game, owner: lia, status: :finished, game_player: seats.())
      newer = insert(:game, owner: lia, status: :game_over, game_player: seats.())
      insert(:game, owner: lia, status: :lobby, game_player: seats.())
      insert(:game, owner: lia, status: :archived, game_player: seats.())
      insert(:game, owner: bruno, status: :finished, game_player: seats.())
      # owner of the newest ended room has the restart button, not a waiting pin

      stale = DateTime.utc_now() |> DateTime.add(-7200) |> DateTime.truncate(:second)
      old |> Ecto.Changeset.change(updated_at: stale) |> Forka.Repo.update!()

      assert Repository.awaiting_rematch_game_id(bruno.id, since) == newer.id
      assert Repository.awaiting_rematch_game_id(bruno.id, DateTime.add(since, 7200)) == nil
    end
  end

  describe "turn time limit column" do
    test "the database refuses a turn limit outside 30, 60 and 90" do
      game = insert(:game)

      assert {:error, changeset} =
               game
               |> Ecto.Changeset.change(turn_seconds: 45)
               |> Ecto.Changeset.check_constraint(:turn_seconds,
                 name: :turn_seconds_must_be_a_listed_limit
               )
               |> Repo.update()

      assert %{turn_seconds: ["is invalid"]} = errors_on(changeset)
    end

    test "the database keeps no limit and each listed limit" do
      for seconds <- [nil, 30, 60, 90] do
        game = insert(:game)

        assert {:ok, saved} =
                 game |> Ecto.Changeset.change(turn_seconds: seconds) |> Repo.update()

        assert Repo.reload!(saved).turn_seconds == seconds
      end
    end

    test "saving a game state keeps its turn limit" do
      game = insert(:game, turn_seconds: 90)

      {:ok, :unchanged, state} =
        Repository.reconcile_game_state(game.id, fn _state, _ids -> :unchanged end)

      assert state.turn_seconds == 90
      assert {:ok, saved} = Repository.save_game_state(%{state | turn_seconds: nil})
      assert saved.turn_seconds == nil
      assert Repo.reload!(game).turn_seconds == nil
    end

    test "saving a game state keeps its turn deadline" do
      game = insert(:game, turn_seconds: 30)

      {:ok, :unchanged, state} =
        Repository.reconcile_game_state(game.id, fn _state, _ids -> :unchanged end)

      assert {:ok, saved} =
               Repository.save_game_state(%{state | turn_deadline_at: ~U[2030-01-01 12:00:30Z]})

      assert saved.turn_deadline_at == ~U[2030-01-01 12:00:30Z]
      assert Repo.reload!(game).turn_deadline_at == ~U[2030-01-01 12:00:30Z]
    end
  end

  defp to_games_player(%Forka.Players.Player{} = player) do
    %Forka.Games.Schemas.Player{
      id: player.id,
      username: player.username
    }
  end

  # A code generator that hands out `codes` in order, one per call.
  defp code_sequence(codes) do
    agent = start_supervised!({Agent, fn -> codes end})
    fn -> Agent.get_and_update(agent, fn [code | rest] -> {code, rest} end) end
  end
end
