defmodule ForkaWeb.GuestRoomAccess do
  @moduledoc """
  Gives a guest access to the one Room they sit in.

  A guest's browser holds a signed, HTTP-only cookie scoped to the path of that Room. It
  carries the Room id and a random 32-byte key; only the hash of the key is stored on the
  seat. This module reads the cookie on HTTP requests and LiveView mounts and turns a valid
  one into a `Forka.Scope` limited to the Room. A signed-in account always wins over a guest
  cookie, and nothing here reaches another Room, the account area or the admin.
  """

  use ForkaWeb, :verified_routes

  import Plug.Conn

  alias Forka.Games
  alias Forka.Scope
  alias ForkaWeb.PlayerAuth

  @cookie "_forka_room_guest"
  @max_age 400 * 24 * 60 * 60

  @doc "Sets the Room's guest cookie, keeping the key the browser already holds."
  @spec prepare_cookie(Plug.Conn.t(), Ecto.UUID.t()) :: Plug.Conn.t()
  def prepare_cookie(conn, room_id),
    do: put_cookie(conn, room_id, browser_key(conn, room_id) || :crypto.strong_rand_bytes(32))

  @doc "The key this browser holds for `room_id`, or `nil` when the cookie is missing or forged."
  @spec browser_key(Plug.Conn.t(), Ecto.UUID.t()) :: binary() | nil
  def browser_key(conn, room_id) do
    case fetch_cookies(conn, signed: [@cookie]).cookies[@cookie] do
      {^room_id, <<key::binary-size(32)>>} -> key
      _other -> nil
    end
  end

  @doc "Plug: an account passes; otherwise a guest seated in this Room passes; else login."
  @spec require_participant(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def require_participant(conn, opts) do
    conn = fetch_optional_guest(conn, opts)

    if conn.assigns[:current_player] || conn.assigns[:room_guest],
      do: conn,
      else: PlayerAuth.require_authenticated_player(conn, opts)
  end

  @doc "Plug: assigns `:room_guest` (and `:current_scope`) when a guest holds a seat in this Room."
  @spec fetch_optional_guest(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def fetch_optional_guest(%{assigns: %{current_player: %{}}} = conn, _opts), do: conn

  def fetch_optional_guest(conn, _opts) do
    with {:ok, room_id} <- Ecto.UUID.cast(conn.path_params["id"]),
         key when is_binary(key) <- browser_key(conn, room_id),
         {:ok, scope} <- Games.resolve_room_guest(room_id, key) do
      conn
      |> assign(:current_scope, scope)
      |> assign(:room_guest, scope)
      |> put_cookie(room_id, key)
    else
      _no_seat -> conn
    end
  end

  @doc "The LiveView session for a guest: the verified Room and actor ids, never the key."
  @spec mount_session(Plug.Conn.t()) :: map()
  def mount_session(%{assigns: %{room_guest: %Scope{guest: %{room_id: room, actor_id: actor}}}}),
    do: %{"room_guest" => {room, actor}}

  def mount_session(_conn), do: %{}

  @doc "LiveView hook: `:required` falls back to account login, `:optional` to no scope."
  def on_mount(mode, params, session, socket) when mode in [:required, :optional] do
    cond do
      socket.assigns.current_player ->
        {:cont, socket}

      scope = granted_scope(params, session) ->
        {:cont, Phoenix.Component.assign(socket, :current_scope, scope)}

      mode == :required ->
        PlayerAuth.on_mount(:ensure_authenticated, params, session, socket)

      true ->
        {:cont, socket}
    end
  end

  defp granted_scope(%{"id" => id}, %{"room_guest" => {room_id, actor_id}}) do
    case Ecto.UUID.cast(id) do
      {:ok, ^room_id} -> Scope.for_room_guest(room_id, actor_id)
      _other -> nil
    end
  end

  defp granted_scope(_params, _session), do: nil

  defp put_cookie(conn, room_id, key) do
    conn
    |> put_resp_cookie(@cookie, {room_id, key},
      sign: true,
      http_only: true,
      same_site: "Lax",
      path: ~p"/rooms/#{room_id}",
      max_age: @max_age
    )
    |> put_resp_header("cache-control", "private, no-store")
  end
end
