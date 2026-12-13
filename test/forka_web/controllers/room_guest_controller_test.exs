defmodule ForkaWeb.RoomGuestControllerTest do
  use ForkaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Forka.Games
  alias Forka.Scope

  @moduletag :capture_log

  setup do
    owner = insert(:player, username: "lia")
    {:ok, room} = Games.create_room(Scope.for_player(owner), %{name: "Noite", max_players: 2})
    %{owner: owner, room: room}
  end

  test "the cookie renews the seat only in the joining browser", %{conn: conn, room: room} do
    base = ~p"/rooms/#{room.id}/join/guest"
    prep = get(conn, base)
    assert redirected_to(prep) == ~p"/rooms/#{room.id}/join?guest=1"

    assert [%{http_only: true, same_site: "Lax", path: path}] =
             Map.values(Map.take(prep.resp_cookies, ["_forka_room_guest"]))

    assert path == "/rooms/#{room.id}"
    joined = prep |> recycle() |> post(base, %{"guest" => %{"name" => "Éva 7"}})
    assert redirected_to(joined) == ~p"/rooms/#{room.id}"
    assert {:ok, _, page} = joined |> recycle() |> live(~p"/rooms/#{room.id}")
    assert page =~ "Éva 7"

    assert redirected_to(get(build_conn(), ~p"/rooms/#{room.id}")) ==
             ~p"/players/log_in"

    tampered = put_req_cookie(build_conn(), "_forka_room_guest", "changed")
    assert redirected_to(get(tampered, ~p"/rooms/#{room.id}")) == ~p"/players/log_in"

    replayed = joined |> recycle() |> post(base, %{"guest" => %{"name" => "New Name"}})
    assert redirected_to(replayed) == ~p"/rooms/#{room.id}"
    assert {:ok, %{player_count: 2}} = Games.get_room_invite(room.id)
  end

  test "posting only a public room and actor id cannot create a seat", %{conn: conn, room: room} do
    url = ~p"/rooms/#{room.id}/join/guest"

    response =
      post(conn, url, %{"guest" => %{"name" => "Éva 7"}, "player_id" => room.owner_id})

    assert redirected_to(response) == url
    assert {:ok, %{player_count: 1}} = Games.get_room_invite(room.id)
  end

  test "a signed-in account takes precedence over an existing guest claim", %{conn: conn} do
    owner = insert(:player, username: "vera")
    account = insert(:player, username: "bia")
    scope = Scope.for_player(owner)
    {:ok, room} = Games.create_room(scope, %{name: "Palavras", max_players: 3})
    url = ~p"/rooms/#{room.id}/join/guest"
    invite = ~p"/rooms/#{room.id}/join"
    prep = get(conn, url)
    claim = prep |> recycle() |> post(url, %{"guest" => %{"name" => "Éva 7"}})
    assert redirected_to(claim) == ~p"/rooms/#{room.id}"

    account_conn = claim |> recycle() |> log_in_player(account)
    assert redirected_to(get(account_conn, url)) == invite
    assert redirected_to(post(account_conn, url, %{"guest" => %{"name" => "Outro"}})) == invite
    assert {:ok, invite_view, _} = live(account_conn, invite)
    render_async(invite_view)
    assert has_element?(invite_view, "#invite-join-button", "Entrar na sala")
    refute has_element?(invite_view, "#invite-guest-link")
    refute has_element?(invite_view, "#guest-name")

    invite_view |> element("#invite-join-button") |> render_click()
    assert_redirect(invite_view, ~p"/rooms/#{room.id}")
    assert {:ok, %{players: players}} = Games.get_room_lobby(scope, room.id)
    assert Enum.map(players, & &1.username) == ["vera", "Éva 7", "bia"]
    assert %{id: account_id, guest?: false} = Enum.find(players, &(&1.username == "bia"))
    assert account_id == account.id
  end

  test "a stale prepared POST cannot enter a full or playing room", %{
    conn: conn,
    owner: owner,
    room: room
  } do
    scope = Scope.for_player(owner)
    insert_list(4, :word)
    url = ~p"/rooms/#{room.id}/join/guest"
    invite = ~p"/rooms/#{room.id}/join"
    prepared = get(conn, url)
    assert redirected_to(prepared) == ~p"/rooms/#{room.id}/join?guest=1"
    assert {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), room.id)
    assert_availability_refusal(prepared, url, invite, "Sala cheia")

    assert :ok = Games.start_game(scope, room.id)
    assert_availability_refusal(prepared, url, invite, "Já estão jogando")
    assert {:ok, %{player_count: 2}} = Games.get_room_invite(room.id)
  end

  defp assert_availability_refusal(prepared, url, invite, heading) do
    after_prepare = prepared |> recycle() |> get(url)
    assert redirected_to(after_prepare) == invite
    refused = prepared |> recycle() |> post(url, %{"guest" => %{"name" => "Éva 7"}})
    assert redirected_to(refused) == invite
    assert {:ok, view, _} = refused |> recycle() |> live(invite)
    assert has_element?(view, "#room-invite-card h2", heading)
    refute has_element?(view, "#guest-name")
  end

  test "a refused name can be corrected in the same browser", %{conn: conn, room: room} do
    url = ~p"/rooms/#{room.id}/join/guest"
    form = ~p"/rooms/#{room.id}/join?guest=1"
    prepared = get(conn, url)
    refused = prepared |> recycle() |> post(url, %{"guest" => %{"name" => "LIA"}})
    assert redirected_to(refused) == form
    assert {:ok, view, _} = refused |> recycle() |> live(form)
    assert has_element?(view, "#guest-name-feedback", "Esse nome já está em uso nesta sala.")
    assert has_element?(view, ~s|#guest-name[aria-invalid="true"][autofocus]|)
    assert {:ok, %{player_count: 1}} = Games.get_room_invite(room.id)

    joined = prepared |> recycle() |> post(url, %{"guest" => %{"name" => "Éva 7"}})
    assert redirected_to(joined) == ~p"/rooms/#{room.id}"
    assert {:ok, %{player_count: 2}} = Games.get_room_invite(room.id)
  end
end
