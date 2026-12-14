defmodule ForkaWeb.Admin.PlayerDeleteAction do
  @moduledoc """
  The Delete action of the players back office. It replaces Backpex's own Delete, which
  removes the row: a player is soft deleted (ADR 0003). It first runs
  `PlayerLive.on_item_deleting/2` for every selected player, which removes the player from
  the rooms in the lobby or in play, and stops at the first refusal with nothing deleted.
  Then it soft deletes each player through `Forka.Players.delete_player/2` and disconnects the live sockets of their sessions.
  """

  use BackpexWeb, :item_action

  alias Forka.Players
  alias ForkaWeb.PlayerAuth

  require Backpex

  @impl Backpex.ItemAction
  def icon(assigns, _item) do
    ~H"""
    <Backpex.HTML.CoreComponents.icon
      name="hero-trash"
      class="h-5 w-5 cursor-pointer transition duration-75 hover:scale-110 hover:text-error"
    />
    """
  end

  @impl Backpex.ItemAction
  def label(assigns, _item), do: Backpex.__("Delete", assigns.live_resource)

  @impl Backpex.ItemAction
  def confirm(%{selected_items: [_one]} = assigns),
    do: Backpex.__("Are you sure you want to delete the item?", assigns.live_resource)

  def confirm(assigns) do
    count = Enum.count(assigns.selected_items)

    Backpex.__(
      {"Are you sure you want to delete %{count} items?", %{count: count}},
      assigns.live_resource
    )
  end

  @impl Backpex.ItemAction
  def confirm_label(assigns), do: Backpex.__("Delete", assigns.live_resource)

  @impl Backpex.ItemAction
  def cancel_label(assigns), do: Backpex.__("Cancel", assigns.live_resource)

  @impl Backpex.ItemAction
  def handle(socket, players, _data) do
    live_resource = socket.assigns.live_resource
    scope = socket.assigns[:current_scope]

    with :ok <- Players.check_deletable(scope, players),
         :ok <- remove_from_rooms(socket, players),
         {:ok, deleted} <- soft_delete(scope, players) do
      Enum.each(deleted, &Backpex.Resource.broadcast({:ok, &1}, "deleted", live_resource))

      {:ok, socket |> clear_flash() |> put_flash(:info, success_message(socket.assigns, deleted))}
    else
      {:error, reason} ->
        {:ok, socket |> clear_flash() |> put_flash(:error, format_error(reason))}
    end
  end

  defp remove_from_rooms(socket, players) do
    Enum.reduce_while(players, :ok, fn player, :ok ->
      case socket.assigns.live_resource.on_item_deleting(socket, player) do
        :ok -> {:cont, :ok}
        {:error, message} -> {:halt, {:error, message}}
      end
    end)
  end

  defp soft_delete(scope, players) do
    players
    |> Enum.reduce_while({:ok, []}, fn player, {:ok, deleted} ->
      case Players.delete_player(scope, player) do
        {:ok, {deleted_player, tokens}} ->
          :ok = PlayerAuth.disconnect_sessions(tokens)
          {:cont, {:ok, [deleted_player | deleted]}}

        {:error, :unauthorized} ->
          {:halt, {:error, :unauthorized}}

        {:error, :already_deleted} ->
          {:halt, {:error, {:already_deleted, player}}}

        {:error, %Ecto.Changeset{}} ->
          {:halt, {:error, {:email_taken, player}}}
      end
    end)
    |> case do
      {:ok, deleted} -> {:ok, Enum.reverse(deleted)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp format_error(message) when is_binary(message), do: message
  defp format_error(:unauthorized), do: "You are not authorized to delete players."

  defp format_error({:already_deleted, player}),
    do: "Player #{player.username} was already deleted."

  defp format_error({:email_taken, player}),
    do: "Cannot delete player #{player.username} because the tombstone email is already in use."

  defp success_message(assigns, [_player]) do
    Backpex.__(
      {"%{resource} has been deleted successfully.",
       %{resource: assigns.live_resource.singular_name()}},
      assigns.live_resource
    )
  end

  defp success_message(assigns, players) do
    Backpex.__(
      {"%{count} %{resources} have been deleted successfully.",
       %{resources: assigns.live_resource.plural_name(), count: Enum.count(players)}},
      assigns.live_resource
    )
  end
end
