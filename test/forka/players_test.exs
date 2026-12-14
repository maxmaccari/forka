defmodule Forka.PlayersTest do
  use Forka.DataCase

  alias Forka.Players
  alias Forka.Players.{Player, PlayerToken}
  alias Forka.Scope

  import Forka.TestHelpers

  describe "get_player_by_email/1" do
    test "does not return the player if the email does not exist" do
      refute Players.get_player_by_email("unknown@example.com")
    end

    test "returns the player if the email exists" do
      %{id: id} = player = insert(:player)
      assert %Player{id: ^id} = Players.get_player_by_email(player.email)
    end
  end

  describe "get_player_by_email_and_password/2" do
    test "does not return the player if the email does not exist" do
      refute Players.get_player_by_email_and_password("unknown@example.com", "hello world!")
    end

    test "does not return the player if the password is not valid" do
      player = insert(:player)
      refute Players.get_player_by_email_and_password(player.email, "invalid")
    end

    test "returns the player if the email and password are valid" do
      %{id: id} = player = insert(:player)

      assert %Player{id: ^id} =
               Players.get_player_by_email_and_password(player.email, player.password)
    end
  end

  describe "get_player_by_credentials/2" do
    test "does not return the player if the email or username does not exist" do
      refute Players.get_player_by_credentials("unknown@example.com", "hello world!")
      refute Players.get_player_by_credentials("unknown_username", "hello world!")
    end

    test "does not return the player if the password is not valid" do
      player = insert(:player)
      refute Players.get_player_by_credentials(player.email, "invalid")
      refute Players.get_player_by_credentials(player.username, "invalid")
    end

    test "returns the player if the email and password are valid" do
      %{id: id} = player = insert(:player)

      assert %Player{id: ^id} =
               Players.get_player_by_credentials(player.email, player.password)
    end

    test "returns the player if the username and password are valid" do
      %{id: id} = player = insert(:player)

      assert %Player{id: ^id} =
               Players.get_player_by_credentials(player.username, player.password)
    end
  end

  describe "get_player!/1" do
    test "raises if id is invalid" do
      assert_raise Ecto.NoResultsError, fn ->
        Players.get_player!("11111111-1111-1111-1111-111111111111")
      end
    end

    test "returns the player with the given id" do
      %{id: id} = player = insert(:player)
      assert %Player{id: ^id} = Players.get_player!(player.id)
    end
  end

  describe "register_player/1" do
    test "counts the password minimum in graphemes, not code points" do
      # Six accented letters, each a letter plus a combining mark: 12 code points.
      password = String.duplicate("a\u0301", 6)
      {:error, changeset} = Players.register_player(%{email: "a@example.com", password: password})
      assert "should be at least 12 character(s)" in errors_on(changeset).password
    end

    test "counts the email maximum in graphemes, not code points" do
      email = String.duplicate("a\u0301", 100) <> "@example.com"
      changeset = Players.change_player_registration(%Player{}, %{email: email})
      refute Map.has_key?(errors_on(changeset), :email)
    end

    test "requires email and password to be set" do
      {:error, changeset} = Players.register_player(%{})

      assert %{
               password: ["can't be blank"],
               email: ["can't be blank"]
             } = errors_on(changeset)
    end

    test "validates email and password when given" do
      {:error, changeset} = Players.register_player(%{email: "not valid", password: "not valid"})

      assert %{
               email: ["must have the @ sign and no spaces"],
               password: ["should be at least 12 character(s)"]
             } = errors_on(changeset)
    end

    test "validates maximum values for email and password for security" do
      too_long = String.duplicate("db", 100)
      {:error, changeset} = Players.register_player(%{email: too_long, password: too_long})
      assert "should be at most 160 character(s)" in errors_on(changeset).email
      assert "should be at most 72 character(s)" in errors_on(changeset).password
    end

    test "validates email uniqueness" do
      %{email: email} = insert(:player)
      {:error, changeset} = Players.register_player(%{email: email})
      assert "has already been taken" in errors_on(changeset).email

      # Now try with the upper cased email too, to check that email case is ignored.
      {:error, changeset} = Players.register_player(%{email: String.upcase(email)})
      assert "has already been taken" in errors_on(changeset).email
    end

    test "registers players with a hashed password" do
      %{email: email} = player_params = params_for(:player)
      {:ok, player} = Players.register_player(player_params)
      assert player.email == email
      assert is_binary(player.hashed_password)
      assert is_nil(player.confirmed_at)
      assert is_nil(player.password)
    end

    test "rejects emails in the reserved tombstone domain" do
      for reserved <- ["anyone@deleted.invalid", "USER@DELETED.INVALID"] do
        assert {:error, changeset} =
                 Players.register_player(%{
                   email: reserved,
                   username: "valid_user",
                   password: "Password1!456"
                 })

        assert "uses a reserved domain" in errors_on(changeset).email
      end
    end
  end

  describe "change_player_registration/2" do
    test "returns a changeset" do
      assert %Ecto.Changeset{} = changeset = Players.change_player_registration(%Player{})
      assert changeset.required == [:password, :username, :email]
    end

    test "allows fields to be set" do
      %{email: email, username: username, password: password} =
        player_params = params_for(:player)

      changeset =
        Players.change_player_registration(
          %Player{},
          player_params
        )

      assert changeset.valid?
      assert get_change(changeset, :email) == email
      assert get_change(changeset, :username) == username
      assert get_change(changeset, :password) == password
      assert is_nil(get_change(changeset, :hashed_password))
    end
  end

  describe "change_player_email/2" do
    test "returns a player changeset" do
      assert %Ecto.Changeset{} = changeset = Players.change_player_email(%Player{})
      assert changeset.required == [:email]
    end
  end

  describe "apply_player_email/3" do
    setup do
      %{player: insert(:player)}
    end

    test "requires email to change", %{player: player} do
      {:error, changeset} = Players.apply_player_email(player, player.password, %{})
      assert %{email: ["did not change"]} = errors_on(changeset)
    end

    test "validates email", %{player: player} do
      {:error, changeset} =
        Players.apply_player_email(player, player.password, %{email: "not valid"})

      assert %{email: ["must have the @ sign and no spaces"]} = errors_on(changeset)
    end

    test "validates maximum value for email for security", %{player: player} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Players.apply_player_email(player, player.password, %{email: too_long})

      assert "should be at most 160 character(s)" in errors_on(changeset).email
    end

    test "validates email uniqueness", %{player: player} do
      %{email: email} = insert(:player)
      password = player.password

      {:error, changeset} = Players.apply_player_email(player, password, %{email: email})

      assert "has already been taken" in errors_on(changeset).email
    end

    test "validates current password", %{player: player} do
      %{email: new_email} = params_for(:player)

      {:error, changeset} =
        Players.apply_player_email(player, "invalid", %{email: new_email})

      assert %{current_password: ["is not valid"]} = errors_on(changeset)
    end

    test "rejects emails in the reserved tombstone domain", %{player: player} do
      {:error, changeset} =
        Players.apply_player_email(player, player.password, %{email: "taken@deleted.invalid"})

      assert "uses a reserved domain" in errors_on(changeset).email
    end

    test "applies the email without persisting it", %{player: player} do
      %{email: email} = params_for(:player)
      {:ok, player} = Players.apply_player_email(player, player.password, %{email: email})
      assert player.email == email
      assert Players.get_player!(player.id).email != email
    end
  end

  describe "deliver_player_update_email_instructions/3" do
    setup do
      %{player: insert(:player)}
    end

    test "sends token through notification", %{player: player} do
      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_update_email_instructions(player, "current@example.com", url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert player_token = Repo.get_by(PlayerToken, token: :crypto.hash(:sha256, token))
      assert player_token.player_id == player.id
      assert player_token.sent_to == player.email
      assert player_token.context == "change:current@example.com"
    end
  end

  describe "update_player_email/2" do
    setup do
      player = insert(:player)
      %{email: email} = params_for(:player)

      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_update_email_instructions(
            %{player | email: email},
            player.email,
            url
          )
        end)

      %{player: player, token: token, email: email}
    end

    test "updates the email with a valid token", %{player: player, token: token, email: email} do
      assert Players.update_player_email(player, token) == :ok
      changed_player = Repo.get!(Player, player.id)
      assert changed_player.email != player.email
      assert changed_player.email == email
      assert changed_player.confirmed_at
      assert changed_player.confirmed_at != player.confirmed_at
      refute Repo.get_by(PlayerToken, player_id: player.id)
    end

    test "does not update email with invalid token", %{player: player} do
      assert Players.update_player_email(player, "oops") == :error
      assert Repo.get!(Player, player.id).email == player.email
      assert Repo.get_by(PlayerToken, player_id: player.id)
    end

    test "does not update email if player email changed", %{player: player, token: token} do
      assert Players.update_player_email(%{player | email: "current@example.com"}, token) ==
               :error

      assert Repo.get!(Player, player.id).email == player.email
      assert Repo.get_by(PlayerToken, player_id: player.id)
    end

    test "does not update email if token expired", %{player: player, token: token} do
      {1, nil} = Repo.update_all(PlayerToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      assert Players.update_player_email(player, token) == :error
      assert Repo.get!(Player, player.id).email == player.email
      assert Repo.get_by(PlayerToken, player_id: player.id)
    end
  end

  describe "change_player_password/2" do
    test "returns a player changeset" do
      assert %Ecto.Changeset{} = changeset = Players.change_player_password(%Player{})
      assert changeset.required == [:password]
    end

    test "allows fields to be set" do
      changeset =
        Players.change_player_password(%Player{}, %{
          "password" => "new valid password"
        })

      assert changeset.valid?
      assert get_change(changeset, :password) == "new valid password"
      assert is_nil(get_change(changeset, :hashed_password))
    end
  end

  describe "update_player_password/3" do
    setup do
      %{player: insert(:player)}
    end

    test "validates password", %{player: player} do
      {:error, changeset} =
        Players.update_player_password(player, player.password, %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{player: player} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Players.update_player_password(player, player.password, %{password: too_long})

      assert "should be at most 72 character(s)" in errors_on(changeset).password
    end

    test "validates current password", %{player: player} do
      %{password: valid_player_password} = params_for(:player)

      {:error, changeset} =
        Players.update_player_password(player, "invalid", %{password: valid_player_password})

      assert %{current_password: ["is not valid"]} = errors_on(changeset)
    end

    test "rejects emails in the reserved tombstone domain", %{player: player} do
      {:error, changeset} =
        Players.apply_player_email(player, player.password, %{email: "taken@deleted.invalid"})

      assert "uses a reserved domain" in errors_on(changeset).email
    end

    test "updates the password", %{player: player} do
      player_password = player.password
      player = Map.put(player, :password, nil)

      {:ok, {player, tokens}} =
        Players.update_player_password(player, player_password, %{
          password: "new valid password"
        })

      assert tokens == []
      assert is_nil(player.password)
      assert Players.get_player_by_email_and_password(player.email, "new valid password")
    end

    test "deletes all tokens for the given player", %{player: player} do
      session_token = Players.generate_player_session_token(player)

      {:ok, {_player, tokens}} =
        Players.update_player_password(player, player.password, %{
          password: "new valid password"
        })

      assert Enum.map(tokens, & &1.token) == [session_token]
      refute Repo.get_by(PlayerToken, player_id: player.id)
    end
  end

  describe "generate_player_session_token/1" do
    setup do
      %{player: insert(:player)}
    end

    test "generates a token", %{player: player} do
      token = Players.generate_player_session_token(player)
      assert player_token = Repo.get_by(PlayerToken, token: token)
      assert player_token.context == "session"

      # Creating the same token for another player should fail
      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%PlayerToken{
          token: player_token.token,
          player_id: insert(:player).id,
          context: "session"
        })
      end
    end
  end

  describe "get_player_by_session_token/1" do
    setup do
      player = insert(:player)
      token = Players.generate_player_session_token(player)
      %{player: player, token: token}
    end

    test "returns player by token", %{player: player, token: token} do
      assert session_player = Players.get_player_by_session_token(token)
      assert session_player.id == player.id
    end

    test "does not return player for invalid token" do
      refute Players.get_player_by_session_token("oops")
    end

    test "does not return player for expired token", %{token: token} do
      {1, nil} = Repo.update_all(PlayerToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Players.get_player_by_session_token(token)
    end
  end

  describe "delete_player_session_token/1" do
    test "deletes the token" do
      player = insert(:player)
      token = Players.generate_player_session_token(player)
      assert Players.delete_player_session_token(token) == :ok
      refute Players.get_player_by_session_token(token)
    end
  end

  describe "deliver_player_confirmation_instructions/2" do
    setup do
      %{player: insert(:player)}
    end

    test "sends token through notification", %{player: player} do
      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_confirmation_instructions(player, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert player_token = Repo.get_by(PlayerToken, token: :crypto.hash(:sha256, token))
      assert player_token.player_id == player.id
      assert player_token.sent_to == player.email
      assert player_token.context == "confirm"
    end
  end

  describe "confirm_player/1" do
    setup do
      player = insert(:player)

      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_confirmation_instructions(player, url)
        end)

      %{player: player, token: token}
    end

    test "confirms the email with a valid token", %{player: player, token: token} do
      assert {:ok, confirmed_player} = Players.confirm_player(token)
      assert confirmed_player.confirmed_at
      assert confirmed_player.confirmed_at != player.confirmed_at
      assert Repo.get!(Player, player.id).confirmed_at
      refute Repo.get_by(PlayerToken, player_id: player.id)
    end

    test "does not confirm with invalid token", %{player: player} do
      assert Players.confirm_player("oops") == :error
      refute Repo.get!(Player, player.id).confirmed_at
      assert Repo.get_by(PlayerToken, player_id: player.id)
    end

    test "does not confirm email if token expired", %{player: player, token: token} do
      {1, nil} = Repo.update_all(PlayerToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      assert Players.confirm_player(token) == :error
      refute Repo.get!(Player, player.id).confirmed_at
      assert Repo.get_by(PlayerToken, player_id: player.id)
    end
  end

  describe "deliver_player_reset_password_instructions/2" do
    setup do
      %{player: insert(:player)}
    end

    test "sends token through notification", %{player: player} do
      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_reset_password_instructions(player, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert player_token = Repo.get_by(PlayerToken, token: :crypto.hash(:sha256, token))
      assert player_token.player_id == player.id
      assert player_token.sent_to == player.email
      assert player_token.context == "reset_password"
    end
  end

  describe "get_player_by_reset_password_token/1" do
    setup do
      player = insert(:player)

      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_reset_password_instructions(player, url)
        end)

      %{player: player, token: token}
    end

    test "returns the player with valid token", %{player: %{id: id}, token: token} do
      assert %Player{id: ^id} = Players.get_player_by_reset_password_token(token)
      assert Repo.get_by(PlayerToken, player_id: id)
    end

    test "does not return the player with invalid token", %{player: player} do
      refute Players.get_player_by_reset_password_token("oops")
      assert Repo.get_by(PlayerToken, player_id: player.id)
    end

    test "does not return the player if token expired", %{player: player, token: token} do
      {1, nil} = Repo.update_all(PlayerToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Players.get_player_by_reset_password_token(token)
      assert Repo.get_by(PlayerToken, player_id: player.id)
    end
  end

  describe "reset_player_password/2" do
    test "counts the password minimum in graphemes, not code points",
         %{player: player, token: token} do
      password = String.duplicate("a\u0301", 6)
      {:error, changeset} = Players.reset_player_password(token, %{password: password})
      assert "should be at least 12 character(s)" in errors_on(changeset).password
      assert Repo.get_by(PlayerToken, player_id: player.id, context: "reset_password")
    end

    setup do
      player = insert(:player)

      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_reset_password_instructions(player, url)
        end)

      %{player: player, token: token}
    end

    test "validates password", %{player: player, token: token} do
      {:error, changeset} =
        Players.reset_player_password(token, %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)

      assert Repo.get_by(PlayerToken, player_id: player.id, context: "reset_password")
    end

    test "validates maximum values for password for security", %{player: player, token: token} do
      too_long = String.duplicate("db", 100)
      {:error, changeset} = Players.reset_player_password(token, %{password: too_long})
      assert "should be at most 72 character(s)" in errors_on(changeset).password
      assert Repo.get_by(PlayerToken, player_id: player.id, context: "reset_password")
    end

    test "updates the password", %{player: player, token: token} do
      {:ok, {updated_player, _tokens}} =
        Players.reset_player_password(token, %{password: "new valid password"})

      assert updated_player.id == player.id
      assert is_nil(updated_player.password)
      assert Players.get_player_by_email_and_password(player.email, "new valid password")
      refute Players.get_player_by_email_and_password(player.email, player.password)
    end

    test "deletes all tokens for the given player", %{player: player, token: token} do
      session_token = Players.generate_player_session_token(player)

      {:ok, {_updated_player, tokens}} =
        Players.reset_player_password(token, %{password: "new valid password"})

      assert session_token in Enum.map(tokens, & &1.token)
      refute Repo.get_by(PlayerToken, player_id: player.id)
    end

    test "returns {:error, :invalid_token} and keeps password when token is invalid", %{
      player: player
    } do
      unknown_token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

      # "oops!" is not valid base64url, exercising the :error branch before Repo.transaction.
      assert {:error, :invalid_token} =
               Players.reset_player_password("oops!", %{
                 password: "new valid password",
                 password_confirmation: "new valid password"
               })

      assert {:error, :invalid_token} =
               Players.reset_player_password(unknown_token, %{
                 password: "new valid password",
                 password_confirmation: "new valid password"
               })

      assert Players.get_player_by_email_and_password(player.email, player.password)
      refute Players.get_player_by_email_and_password(player.email, "new valid password")
      assert Repo.get_by(PlayerToken, player_id: player.id, context: "reset_password")
    end

    test "returns {:error, :invalid_token} and keeps password when token expired", %{
      player: player,
      token: token
    } do
      {1, nil} = Repo.update_all(PlayerToken, set: [inserted_at: ~U[2020-01-01 00:00:00Z]])

      assert {:error, :invalid_token} =
               Players.reset_player_password(token, %{
                 password: "new valid password",
                 password_confirmation: "new valid password"
               })

      assert Players.get_player_by_email_and_password(player.email, player.password)
      refute Players.get_player_by_email_and_password(player.email, "new valid password")
    end

    test "returns {:error, :invalid_token} and keeps password when token was already used",
         %{player: player, token: token} do
      assert {:ok, {_updated_player, _tokens}} =
               Players.reset_player_password(token, %{
                 password: "first new password",
                 password_confirmation: "first new password"
               })

      assert {:error, :invalid_token} =
               Players.reset_player_password(token, %{
                 password: "second new password",
                 password_confirmation: "second new password"
               })

      assert Players.get_player_by_email_and_password(player.email, "first new password")
      refute Players.get_player_by_email_and_password(player.email, "second new password")
    end

    test "returns {:error, :invalid_token} and keeps password when player email changed",
         %{player: player, token: token} do
      {1, nil} =
        from(p in Player, where: p.id == ^player.id)
        |> Repo.update_all(set: [email: "changed@example.com"])

      assert {:error, :invalid_token} =
               Players.reset_player_password(token, %{
                 password: "new valid password",
                 password_confirmation: "new valid password"
               })

      assert Players.get_player_by_email_and_password("changed@example.com", player.password)

      refute Players.get_player_by_email_and_password(
               "changed@example.com",
               "new valid password"
             )
    end

    test "keeps reset token usable when password validation fails", %{
      player: player,
      token: token
    } do
      assert {:error, changeset} =
               Players.reset_player_password(token, %{
                 password: "too short",
                 password_confirmation: "does not match"
               })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)

      assert Players.get_player_by_email_and_password(player.email, player.password)
      player_id = player.id
      assert %Player{id: ^player_id} = Players.get_player_by_reset_password_token(token)

      assert {:ok, {updated_player, _tokens}} =
               Players.reset_player_password(token, %{
                 password: "new valid password",
                 password_confirmation: "new valid password"
               })

      assert updated_player.id == player.id
      assert Players.get_player_by_email_and_password(player.email, "new valid password")
      refute Repo.get_by(PlayerToken, player_id: player.id)
    end
  end

  describe "reset_player_password/2 concurrency" do
    @tag sandbox: :auto
    test "concurrent submits of one reset link succeed only once" do
      player = insert(:player)

      on_exit(fn ->
        from(p in Player, where: p.id == ^player.id) |> Repo.delete_all()
      end)

      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_reset_password_instructions(player, url)
        end)

      task_supervisor = start_supervised!(Task.Supervisor)

      {lock_holder, holder_pid} = hold_reset_token_and_player_lock(task_supervisor, player.id)
      on_exit(fn -> send(holder_pid, :release_lock) end)

      first_password = "FirstValidPassword123!"
      second_password = "SecondValidPassword123!"

      first_task =
        Task.Supervisor.async_nolink(task_supervisor, fn ->
          {:first,
           Players.reset_player_password(token, %{
             password: first_password,
             password_confirmation: first_password
           })}
        end)

      second_task =
        Task.Supervisor.async_nolink(task_supervisor, fn ->
          {:second,
           Players.reset_player_password(token, %{
             password: second_password,
             password_confirmation: second_password
           })}
        end)

      wait_for_pg_blockers(2, 2_000)
      send(holder_pid, :release_lock)

      assert :ok = Task.await(lock_holder, 5_000)
      outcomes = [Task.await(first_task, 5_000), Task.await(second_task, 5_000)]
      results = Enum.map(outcomes, fn {_tag, result} -> result end)

      player_id = player.id
      assert Enum.count(results, &match?({:ok, {%Player{id: ^player_id}, _tokens}}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, :invalid_token})) == 1

      {winner_password, loser_password} =
        case outcomes do
          [{:first, {:ok, _}}, {:second, {:error, :invalid_token}}] ->
            {first_password, second_password}

          [{:first, {:error, :invalid_token}}, {:second, {:ok, _}}] ->
            {second_password, first_password}
        end

      assert Players.get_player_by_email_and_password(player.email, winner_password)
      refute Players.get_player_by_email_and_password(player.email, loser_password)
      refute Repo.get_by(PlayerToken, player_id: player.id)
    end

    @tag sandbox: :auto
    test "rejects reset when token expires while waiting for player lock" do
      player = insert(:player)

      on_exit(fn ->
        from(p in Player, where: p.id == ^player.id) |> Repo.delete_all()
      end)

      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_reset_password_instructions(player, url)
        end)

      # PlayerToken.inserted_at uses second precision (:utc_datetime); placing the 1-day
      # expiry 2 seconds ahead ensures discovery succeeds and the lock wait crosses it.
      expires_at = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.add(2, :second)
      nearly_expired_at = DateTime.add(expires_at, -1, :day)

      {1, _} =
        from(t in PlayerToken,
          where: t.player_id == ^player.id and t.context == "reset_password"
        )
        |> Repo.update_all(set: [inserted_at: nearly_expired_at])

      task_supervisor = start_supervised!(Task.Supervisor)

      {lock_holder, holder_pid, holder_pg_pid} =
        hold_player_lock(task_supervisor, player.id)

      on_exit(fn -> send(holder_pid, :release_lock) end)

      reset_password = "ExpiredDuringWait123!"

      reset_task =
        Task.Supervisor.async_nolink(task_supervisor, fn ->
          Players.reset_player_password(token, %{
            password: reset_password,
            password_confirmation: reset_password
          })
        end)

      reset_pg_pid = wait_for_blocked_backend(holder_pg_pid, 2_000)
      assert backend_query(reset_pg_pid) =~ ~r/FROM "players".*FOR UPDATE/i

      wait_until_after(expires_at, 5_000)
      send(holder_pid, :release_lock)

      assert :ok = Task.await(lock_holder, 5_000)
      assert {:error, :invalid_token} = Task.await(reset_task, 5_000)
      assert Players.get_player_by_email_and_password(player.email, player.password)
      refute Players.get_player_by_email_and_password(player.email, reset_password)
    end

    @tag sandbox: :auto
    test "concurrent settings password change and reset link submit do not deadlock" do
      player = insert(:player)

      on_exit(fn ->
        from(p in Player, where: p.id == ^player.id) |> Repo.delete_all()
      end)

      _session_token = Players.generate_player_session_token(player)

      reset_token =
        extract_token_from_email(fn url ->
          Players.deliver_player_reset_password_instructions(player, url)
        end)

      %{id: reset_token_id} =
        Repo.get_by!(PlayerToken, player_id: player.id, context: "reset_password")

      task_supervisor = start_supervised!(Task.Supervisor)

      {lock_holder, holder_pid, holder_pg_pid} =
        hold_session_token_lock(task_supervisor, player.id)

      on_exit(fn -> send(holder_pid, :release_lock) end)

      settings_password = "SettingsPassword123!"
      reset_password = "ResetFormPassword123!"

      settings_task =
        Task.Supervisor.async_nolink(task_supervisor, fn ->
          Players.update_player_password(player, player.password, %{
            password: settings_password,
            password_confirmation: settings_password
          })
        end)

      settings_pg_pid = wait_for_blocked_backend(holder_pg_pid, 2_000)

      reset_task =
        Task.Supervisor.async_nolink(task_supervisor, fn ->
          Players.reset_player_password(reset_token, %{
            password: reset_password,
            password_confirmation: reset_password
          })
        end)

      reset_pg_pid = wait_for_blocked_backend(settings_pg_pid, 2_000)
      assert reset_token_unlocked?(reset_token_id)
      assert backend_query(reset_pg_pid) =~ ~r/FROM "players".*FOR UPDATE/i

      send(holder_pid, :release_lock)

      assert :ok = Task.await(lock_holder, 5_000)
      player_id = player.id
      assert {:ok, {%Player{id: ^player_id}, _tokens}} = Task.await(settings_task, 5_000)
      assert {:error, :invalid_token} = Task.await(reset_task, 5_000)

      assert Players.get_player_by_email_and_password(player.email, settings_password)
      refute Players.get_player_by_email_and_password(player.email, reset_password)
      refute Repo.get_by(PlayerToken, player_id: player.id)
    end
  end

  describe "inspect/2 for the Player module" do
    test "does not include password" do
      refute inspect(%Player{password: "123456"}) =~ "password: \"123456\""
    end
  end

  defp hold_reset_token_and_player_lock(task_supervisor, player_id) do
    test_pid = self()
    {:ok, uuid_bin} = Ecto.UUID.dump(player_id)

    task =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        {:ok, :ok} =
          Repo.transaction(
            fn ->
              Repo.query!(
                "SELECT id FROM players_tokens WHERE player_id = $1 AND context = 'reset_password' FOR UPDATE",
                [uuid_bin]
              )

              Repo.query!("SELECT id FROM players WHERE id = $1 FOR UPDATE", [uuid_bin])
              send(test_pid, {:row_locked, self()})

              receive do
                :release_lock -> :ok
              end
            end,
            timeout: :infinity
          )

        :ok
      end)

    receive do
      {:row_locked, holder_pid} -> {task, holder_pid}
    after
      2_000 -> flunk("could not acquire PostgreSQL FOR UPDATE locks for player #{player_id}")
    end
  end

  defp hold_player_lock(task_supervisor, player_id) do
    hold_lock(task_supervisor, player_id, "SELECT id FROM players WHERE id = $1 FOR UPDATE")
  end

  defp hold_session_token_lock(task_supervisor, player_id) do
    hold_lock(
      task_supervisor,
      player_id,
      "SELECT id FROM players_tokens WHERE player_id = $1 AND context = 'session' FOR UPDATE"
    )
  end

  defp hold_lock(task_supervisor, player_id, sql) do
    test_pid = self()
    {:ok, uuid_bin} = Ecto.UUID.dump(player_id)

    task =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        {:ok, :ok} =
          Repo.transaction(
            fn ->
              %{rows: [[pg_pid]]} = Repo.query!("SELECT pg_backend_pid()", [])
              Repo.query!(sql, [uuid_bin])
              send(test_pid, {:row_locked, self(), pg_pid})

              receive do
                :release_lock -> :ok
              end
            end,
            timeout: :infinity
          )

        :ok
      end)

    receive do
      {:row_locked, holder_pid, pg_pid} -> {task, holder_pid, pg_pid}
    after
      2_000 -> flunk("could not acquire PostgreSQL FOR UPDATE lock for player #{player_id}")
    end
  end

  defp wait_for_blocked_backend(blocker_pg_pid, timeout_ms) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    do_wait_for_blocked_backend(blocker_pg_pid, deadline)
  end

  defp do_wait_for_blocked_backend(blocker_pg_pid, deadline) do
    %{rows: rows} =
      Repo.query!(
        "SELECT pid FROM pg_stat_activity WHERE datname = current_database() AND $1 = ANY(pg_blocking_pids(pid))",
        [blocker_pg_pid]
      )

    case rows do
      [[blocked_pg_pid]] ->
        blocked_pg_pid

      _ ->
        if System.monotonic_time(:millisecond) >= deadline do
          flunk(
            "expected a PostgreSQL backend blocked by #{blocker_pg_pid}, got #{inspect(rows)}"
          )
        else
          receive do
          after
            10 -> do_wait_for_blocked_backend(blocker_pg_pid, deadline)
          end
        end
    end
  end

  defp backend_query(pg_pid) do
    %{rows: [[query]]} =
      Repo.query!("SELECT query FROM pg_stat_activity WHERE pid = $1", [pg_pid])

    query
  end

  defp reset_token_unlocked?(token_id) do
    {:ok, uuid_bin} = Ecto.UUID.dump(token_id)

    case Repo.query(
           "SELECT id FROM players_tokens WHERE id = $1 FOR UPDATE NOWAIT",
           [uuid_bin]
         ) do
      {:ok, %{num_rows: 1}} -> true
      {:error, %Postgrex.Error{postgres: %{code: :lock_not_available}}} -> false
    end
  end

  defp wait_until_after(cutoff, timeout_ms) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    do_wait_until_after(cutoff, deadline)
  end

  defp do_wait_until_after(cutoff, deadline) do
    cond do
      DateTime.compare(DateTime.utc_now(), cutoff) == :gt ->
        :ok

      System.monotonic_time(:millisecond) >= deadline ->
        flunk("clock did not advance past #{DateTime.to_iso8601(cutoff)}")

      true ->
        receive do
        after
          20 -> do_wait_until_after(cutoff, deadline)
        end
    end
  end

  defp wait_for_pg_blockers(expected_count, timeout_ms) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    do_wait_for_pg_blockers(expected_count, deadline)
  end

  # PostgreSQL queues row-lock waiters through the heavyweight tuple lock: the first
  # waiter blocks on the holder and the second blocks on the first waiter. Count every
  # blocked backend in the test database (Forka.PlayersTest is not async).
  defp do_wait_for_pg_blockers(expected_count, deadline) do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND cardinality(pg_blocking_pids(pid)) > 0",
        []
      )

    cond do
      count >= expected_count ->
        :ok

      System.monotonic_time(:millisecond) >= deadline ->
        flunk("expected #{expected_count} blocked PostgreSQL backends, got #{count}")

      true ->
        receive do
        after
          10 -> do_wait_for_pg_blockers(expected_count, deadline)
        end
    end
  end

  describe "delete_player/2" do
    test "AC-P1: marks the player deleted, frees the email, keeps the username and revokes every token" do
      admin_scope = Scope.for_admin(insert(:admin))
      player = insert(:player, email: "lia@example.com", username: "lia")
      session_token = Players.generate_player_session_token(player)

      assert {:ok, {deleted, tokens}} = Players.delete_player(admin_scope, player)

      assert %DateTime{} = deleted.deleted_at
      assert deleted.email == "deleted-#{player.id}@deleted.invalid"
      assert deleted.username == "lia"
      assert Enum.map(tokens, & &1.token) == [session_token]
      assert Repo.all(PlayerToken.by_player_and_contexts_query(player, :all)) == []
      assert Repo.get!(Player, player.id).deleted_at == deleted.deleted_at

      assert {:ok, %Player{username: "lia_nova"}} =
               Players.register_player(%{
                 email: "lia@example.com",
                 username: "lia_nova",
                 password: "Password1!456"
               })

      assert {:error, changeset} =
               Players.register_player(%{
                 email: "outra@example.com",
                 username: "lia",
                 password: "Password1!456"
               })

      assert "has already been taken" in errors_on(changeset).username
    end

    test "EDGE-P1: refuses a player who is already deleted" do
      admin_scope = Scope.for_admin(insert(:admin))
      player = insert(:player)
      {:ok, {deleted, _tokens}} = Players.delete_player(admin_scope, player)

      assert Players.delete_player(admin_scope, deleted) == {:error, :already_deleted}
      assert Players.delete_player(admin_scope, player) == {:error, :already_deleted}
    end

    test "refuses any scope without a back-office admin and changes nothing" do
      player = insert(:player, email: "lia@example.com")
      other = insert(:player)
      token = Players.generate_player_session_token(player)

      for bad_scope <- [
            nil,
            %Scope{},
            Scope.for_player(player),
            Scope.for_player(other),
            Scope.for_room_guest(Ecto.UUID.generate(), Ecto.UUID.generate())
          ] do
        assert Players.delete_player(bad_scope, player) == {:error, :unauthorized}
      end

      persisted = Repo.get!(Player, player.id)
      assert is_nil(persisted.deleted_at)
      assert persisted.email == "lia@example.com"
      assert Repo.get_by(PlayerToken, token: token)
    end

    test "returns a changeset error and rolls back when the tombstone email is occupied" do
      admin_scope = Scope.for_admin(insert(:admin))
      player = insert(:player, email: "lia@example.com")
      token = Players.generate_player_session_token(player)
      insert(:player, email: "deleted-#{player.id}@deleted.invalid")

      assert {:error, changeset} = Players.delete_player(admin_scope, player)
      assert "has already been taken" in errors_on(changeset).email

      persisted = Repo.get!(Player, player.id)
      assert is_nil(persisted.deleted_at)
      assert persisted.email == "lia@example.com"
      assert Repo.get_by(PlayerToken, token: token)
    end
  end

  describe "lookups of a deleted player" do
    test "AC-P2: no lookup finds a deleted player, so they cannot log in" do
      admin_scope = Scope.for_admin(insert(:admin))

      player =
        insert(:player, email: "lia@example.com", username: "lia", password: "Password1!456")

      {:ok, _deleted} = Players.delete_player(admin_scope, player)
      tombstone = "deleted-#{player.id}@deleted.invalid"

      refute Players.get_player_by_credentials("lia", "Password1!456")
      refute Players.get_player_by_credentials(tombstone, "Password1!456")
      refute Players.get_player_by_email_and_password(tombstone, "Password1!456")
      refute Players.get_player_by_email(tombstone)
      assert_raise Ecto.NoResultsError, fn -> Players.get_player!(player.id) end
    end

    test "AC-P3: a session or reset token issued after the deletion resolves to no one" do
      admin_scope = Scope.for_admin(insert(:admin))
      player = insert(:player)
      {:ok, {deleted, _tokens}} = Players.delete_player(admin_scope, player)

      session_token = Players.generate_player_session_token(deleted)
      refute Players.get_player_by_session_token(session_token)

      reset_token =
        extract_token_from_email(fn url ->
          Players.deliver_player_reset_password_instructions(deleted, url)
        end)

      refute Players.get_player_by_reset_password_token(reset_token)
    end
  end

  describe "list_players_by_ids/1" do
    test "AC-G1: returns id, username and the deleted flag, deleted players included" do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")

      {:ok, _deleted} =
        Players.delete_player(Forka.Scope.for_admin(Forka.Factory.insert(:admin)), bruno)

      result = Players.list_players_by_ids([lia.id, bruno.id, Ecto.UUID.generate(), lia.id])

      assert Enum.sort_by(result, & &1.username) == [
               %{id: bruno.id, username: "bruno", deleted?: true},
               %{id: lia.id, username: "lia", deleted?: false}
             ]

      assert Players.list_players_by_ids([]) == []
    end
  end
end
