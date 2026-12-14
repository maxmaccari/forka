defmodule ForkaWeb.Admin.PlayerLive do
  require Logger

  alias Forka.Backoffice.Admin
  alias Forka.Games
  alias Forka.Players.Player

  import Ecto.Query, only: [where: 3]

  use Backpex.LiveResource,
    adapter_config: [
      schema: Player,
      repo: Forka.Repo,
      item_query: &__MODULE__.item_query/3,
      update_changeset: &Player.email_changeset/3,
      create_changeset: &Player.registration_changeset/3
    ],
    pubsub: [
      server: Forka.PubSub,
      topic: "players"
    ]

  @impl Backpex.LiveResource
  def layout(_assigns), do: {ForkaWeb.Layouts, :admin}

  @impl Backpex.LiveResource
  def singular_name, do: "Player"

  @impl Backpex.LiveResource
  def plural_name, do: "Players"

  @impl Backpex.LiveResource
  def item_actions(default_actions) do
    Enum.map(default_actions, fn
      {:delete, action} -> {:delete, %{action | module: ForkaWeb.Admin.PlayerDeleteAction}}
      other -> other
    end)
  end

  @impl Backpex.LiveResource
  def fields do
    [
      username: %{
        module: Backpex.Fields.Text,
        label: "Username",
        searchable: true
      },
      email: %{
        module: Backpex.Fields.Text,
        label: "Email",
        searchable: true
      }
    ]
  end

  # Deleted players keep their row (ADR 0003); the back office lists only active ones.
  def item_query(query, _live_action, _assigns),
    do: where(query, [player], is_nil(player.deleted_at))

  @impl Backpex.LiveResource
  def can?(_assigns, :show, _item), do: false
  def can?(_assigns, :new, _item), do: false
  def can?(_assigns, :delete, %Player{deleted_at: %DateTime{}}), do: false
  def can?(_assigns, action, _item) when action in [:index, :edit, :delete], do: true
  def can?(_assigns, _action, _item), do: false

  @impl Backpex.LiveResource
  def on_item_deleting(%{assigns: %{current_admin: %Admin{}}}, %Player{id: player_id}) do
    case Games.remove_player_from_games(player_id) do
      :ok ->
        :ok

      {:error, {:removal_outcome_unknown, reason}} ->
        Logger.error(
          "Could not confirm removal of player #{player_id} from active games before deletion: #{inspect(reason)}"
        )

        {:error,
         "Account deletion stopped because room cleanup outcome could not be confirmed. Some rooms may already have changed."}

      {:error, reason} ->
        Logger.error(
          "Failed to remove player #{player_id} from active games before deletion: #{inspect(reason)}"
        )

        {:error,
         "Could not remove player from active rooms. Account deletion stopped. Some rooms may already have changed."}
    end
  end

  def on_item_deleting(_socket, _item) do
    {:error, "You are not authorized to delete players."}
  end
end
