defmodule ForkaWeb.SeatLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Forka.Games
  alias Forka.Games.Repository
  alias Forka.Scope

  describe "seat card on the room list" do
    test "AC-03 & AC-04: a lobby seat is pinned with Back to the room and Leave", %{conn: conn} do
      lia = insert(:player, username: "lia")

      {:ok, room} =
        Games.create_room(Scope.for_player(lia), %{name: "Sala da Lia", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live(~p"/")

      assert has_element?(lv, "#seat-card #seat-card-room", "Sala da Lia")
      assert has_element?(lv, "#seat-card-occupancy", "1/4")
      assert has_element?(lv, ~s|#seat-card-return[href="/rooms/#{room.id}"]|)
      assert has_element?(lv, "#seat-card-leave")
    end

    test "EDGE-02: a seatless player and a guest see no card", %{conn: conn} do
      {:ok, lv, _html} = conn |> log_in_player(insert(:player)) |> live(~p"/")
      refute has_element?(lv, "#seat-card")
      {:ok, guest_lv, _html} = live(build_conn(), ~p"/")
      refute has_element?(guest_lv, "#seat-card")
    end

    test "AC-03 & AC-04: the card follows the start live and offers only Back to the match",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      insert_list(6, :word)
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live(~p"/")
      assert has_element?(lv, "#seat-card-occupancy", "2/4")

      :ok = Games.start_game(Scope.for_player(lia), room.id)
      _ = render(lv)
      assert has_element?(lv, ~s|#seat-card-return[href="/rooms/#{room.id}/match"]|)
      refute has_element?(lv, "#seat-card-leave")
    end

    test "AC-03: the card disappears when the player leaves from another page", %{conn: conn} do
      lia = insert(:player)
      bruno = insert(:player)
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live(~p"/")
      assert has_element?(lv, "#seat-card")

      :ok = Games.leave_game(Scope.for_player(bruno), room.id)
      _ = render(lv)
      refute has_element?(lv, "#seat-card")
    end

    test "AC-02: account settings open while seated", %{conn: conn} do
      lia = insert(:player)
      {:ok, _room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      assert {:ok, _lv, _html} = conn |> log_in_player(lia) |> live(~p"/players/settings")
    end

    test "AC-06: a member cancels, then confirms, and leaves", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live(~p"/")
      lv |> element("#seat-card-leave") |> render_click()
      assert has_element?(lv, "#seat-leave-confirm", "Sala")
      refute has_element?(lv, "#seat-leave-confirm-handoff")
      lv |> element("#seat-leave-confirm-cancel") |> render_click()
      refute has_element?(lv, "#seat-leave-confirm")

      lv |> element("#seat-card-leave") |> render_click()
      lv |> element("#seat-leave-confirm-confirm") |> render_click()
      refute has_element?(lv, "#seat-card")
      assert {:error, :not_seated} = Games.current_seat(Scope.for_player(bruno))
    end

    test "AC-06: the owner's modal names the next owner; alone it says the room is archived",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live(~p"/")
      lv |> element("#seat-card-leave") |> render_click()
      assert has_element?(lv, "#seat-leave-confirm-handoff", "bruno")
      lv |> element("#seat-leave-confirm-confirm") |> render_click()
      refute has_element?(lv, "#seat-card")
      assert Games.get_game_summary(room.id).owner.id == bruno.id

      solo = insert(:player)
      {:ok, solo_room} = Games.create_room(Scope.for_player(solo), %{name: "Só", max_players: 4})
      {:ok, solo_lv, _html} = build_conn() |> log_in_player(solo) |> live(~p"/")
      solo_lv |> element("#seat-card-leave") |> render_click()
      assert has_element?(solo_lv, "#seat-leave-confirm-archive")
      solo_lv |> element("#seat-leave-confirm-confirm") |> render_click()
      assert Repository.get_game_status(solo_room.id) == {:ok, :archived}
    end

    test "AC-06: a confirm outside an open dialog leaves nobody", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)
      room_id = room.id

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live(~p"/")

      render_hook(lv, "confirm_leave_seat", %{"consequence" => "member"})
      assert has_element?(lv, "#seat-card")
      assert {:ok, %{id: ^room_id}} = Games.current_seat(Scope.for_player(bruno))

      lv |> element("#seat-card-leave") |> render_click()
      lv |> element("#seat-leave-confirm-cancel") |> render_click()
      render_hook(lv, "confirm_leave_seat", %{"consequence" => "member"})
      assert has_element?(lv, "#seat-card")
      assert {:ok, %{id: ^room_id}} = Games.current_seat(Scope.for_player(bruno))
    end
  end

  describe "room form while seated" do
    test "AC-01: creating is refused with a flash and the player goes home", %{conn: conn} do
      lia = insert(:player)
      {:ok, _room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, lv, _html} = conn |> log_in_player(lia) |> live(~p"/rooms/new")

      lv |> form("#room-form", room_settings: %{name: "Outra"}) |> render_submit()
      {path, flash} = assert_redirect(lv)
      assert path == "/"

      assert flash["error"] ==
               "Você já está em uma sala. Saia dela antes de criar outra."
    end
  end
end
