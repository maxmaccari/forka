defmodule ForkaWeb.RoomGuestController do
  use ForkaWeb, :controller

  alias Forka.Games
  alias ForkaWeb.GuestRoomAccess

  @refused_availability [
    :maximum_players,
    :game_already_started,
    :game_ended,
    :game_archived,
    :not_found
  ]

  def prepare(conn, %{"id" => raw_id}) do
    with nil <- conn.assigns[:current_player],
         {:ok, room_id} <- Ecto.UUID.cast(raw_id),
         nil <- seated_guest(conn, room_id),
         {:ok, %{availability_state: :open}} <- Games.get_room_invite(room_id) do
      conn
      |> GuestRoomAccess.prepare_cookie(room_id)
      |> redirect(to: ~p"/rooms/#{room_id}/join?guest=1")
    else
      _unavailable -> redirect(conn, to: ~p"/rooms/#{raw_id}/join")
    end
  end

  def create(conn, %{"id" => raw_id} = params) do
    with nil <- conn.assigns[:current_player],
         {:ok, room_id} <- Ecto.UUID.cast(raw_id) do
      join(conn, room_id, params)
    else
      _account_or_malformed -> redirect(conn, to: ~p"/rooms/#{raw_id}/join")
    end
  end

  defp join(conn, room_id, params) do
    case GuestRoomAccess.browser_key(conn, room_id) do
      nil ->
        redirect(conn, to: ~p"/rooms/#{room_id}/join/guest")

      key ->
        result = Games.join_room_as_guest(nil, room_id, key, guest_name(params))
        reply(conn, room_id, key, result)
    end
  end

  defp guest_name(%{"guest" => %{"name" => name}}), do: name
  defp guest_name(_params), do: nil

  defp reply(conn, room_id, _key, {:ok, _actor_id}) do
    conn
    |> GuestRoomAccess.prepare_cookie(room_id)
    |> redirect(to: ~p"/rooms/#{room_id}")
  end

  defp reply(conn, room_id, _key, {:error, :invalid_guest_name}),
    do: name_error(conn, room_id, gettext("Use 3 to 20 letters, numbers or spaces."))

  defp reply(conn, room_id, _key, {:error, :guest_name_taken}),
    do: name_error(conn, room_id, gettext("That name is already in use in this room."))

  defp reply(conn, room_id, _key, {:error, reason}) when reason in @refused_availability,
    do: redirect(conn, to: ~p"/rooms/#{room_id}/join")

  defp reply(conn, room_id, _key, {:error, _unavailable}) do
    conn
    |> put_flash(:error, gettext("The room took too long to respond. Try again."))
    |> redirect(to: ~p"/rooms/#{room_id}/join?guest=1")
  end

  defp name_error(conn, room_id, message) do
    conn
    |> put_flash(:guest_name_error, message)
    |> redirect(to: ~p"/rooms/#{room_id}/join?guest=1")
  end

  defp seated_guest(conn, room_id) do
    with key when is_binary(key) <- GuestRoomAccess.browser_key(conn, room_id),
         {:ok, scope} <- Games.resolve_room_guest(room_id, key) do
      scope
    else
      _no_seat -> nil
    end
  end
end
