defmodule ForkaWeb.MatchLive do
  use ForkaWeb, :live_view

  alias Forka.Games
  alias Forka.Games.MatchView
  alias ForkaWeb.Layouts

  @impl true
  def mount(%{"id" => game_id}, _session, socket) do
    scope = socket.assigns.current_scope
    show_draw? = Phoenix.Flash.get(socket.assigns.flash, :show_draw) == "1"
    socket = if connected?(socket), do: clear_flash(socket, :show_draw), else: socket

    case Games.get_match_view(scope, game_id) do
      {:ok, %MatchView{} = match} ->
        mount_active_match(socket, scope, game_id, match, show_draw?)

      {:error, reason} ->
        {:ok, redirect_match_error(socket, game_id, reason)}
    end
  end

  defp mount_active_match(socket, scope, game_id, initial_match, show_draw?) do
    if connected?(socket) do
      with :ok <- Games.subscribe_to_room_lobby(scope, game_id),
           {:ok, fresh_match} <- Games.get_match_view(scope, game_id) do
        assign_match(socket, fresh_match, show_draw?)
      else
        {:error, reason} -> {:ok, redirect_match_error(socket, game_id, reason)}
      end
    else
      assign_match(socket, initial_match, show_draw?)
    end
  end

  defp assign_match(socket, %MatchView{} = match, show_draw?) do
    {:ok,
     socket
     |> assign(:page_title, "#{match.name} · Partida")
     |> assign(:match, match)
     |> assign(:show_draw?, show_draw? and match.status == :playing)}
  end

  defp redirect_match_error(socket, game_id, :not_a_participant),
    do: push_navigate(socket, to: ~p"/rooms/#{game_id}/join")

  defp redirect_match_error(socket, game_id, :game_not_started),
    do: push_navigate(socket, to: ~p"/rooms/#{game_id}")

  defp redirect_match_error(socket, _game_id, :game_archived) do
    socket
    |> put_flash(:error, "Esta sala foi arquivada.")
    |> push_navigate(to: ~p"/")
  end

  defp redirect_match_error(socket, _game_id, _reason) do
    socket
    |> put_flash(:error, "Sala não encontrada.")
    |> push_navigate(to: ~p"/")
  end

  @impl true
  def handle_event("dismiss_draw", _params, socket) do
    {:noreply, assign(socket, :show_draw?, false)}
  end

  @impl true
  def handle_info({:room_lobby_updated, payload}, socket) do
    scope = socket.assigns.current_scope

    case Games.room_lobby_from_payload(scope, payload) do
      {:ok, %{status: :archived}} ->
        {:noreply, redirect_match_error(socket, socket.assigns.match.id, :game_archived)}

      {:ok, %{participant?: false}} ->
        {:noreply, push_navigate(socket, to: ~p"/")}

      {:ok, %{status: :lobby, id: id}} ->
        {:noreply, push_navigate(socket, to: ~p"/rooms/#{id}")}

      {:ok, %{id: id}} ->
        case Games.get_match_view(scope, id) do
          {:ok, %MatchView{} = match} ->
            {:ok, updated} = assign_match(socket, match, socket.assigns.show_draw?)
            {:noreply, updated}

          {:error, reason} ->
            {:noreply, redirect_match_error(socket, id, reason)}
        end

      {:error, _reason} ->
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <%= if @show_draw? do %>
      <.turn_order_draw match={@match} viewer_id={@current_scope.player.id} />
    <% else %>
      <div id="match-stage" class="mx-auto max-w-3xl">
        <Layouts.subpage_header
          title={@match.name}
          back_to={~p"/"}
          back_label="Voltar para as salas"
        >
          <:actions>
            <.badge tone={ForkaWeb.RoomComponents.room_status_tone(@match.status)}>
              {ForkaWeb.RoomComponents.room_status_label(@match.status)}
            </.badge>
            <span
              :if={@match.status == :playing and @match.word_number}
              id="match-word-progress"
              class="text-sm font-bold text-ink-muted tabular-nums"
            >
              {gettext("Word %{current} of %{total}",
                current: @match.word_number,
                total: @match.total_words
              )}
            </span>
          </:actions>
        </Layouts.subpage_header>

        <.card id="match-stage-card" padding="responsive" bordered>
          <div class="space-y-6">
            <%= if @match.status == :playing do %>
              <h2
                id="match-turn-heading"
                aria-live="polite"
                class="text-center font-display text-2xl font-bold text-ink sm:text-3xl"
              >
                {turn_heading(@match)}
              </h2>

              <section
                id="match-first-word"
                aria-label={gettext("Word")}
                class="flex flex-col items-center gap-4 rounded-lg bg-canvas px-2 py-6 sm:px-4"
              >
                <div class="flex flex-wrap items-center justify-center gap-2">
                  <span :if={@match.current_word_category} id="match-word-category">
                    <.badge tone="accent">{@match.current_word_category}</.badge>
                  </span>
                  <span id="match-word-length" class="text-sm font-bold text-ink-subtle tabular-nums">
                    {ngettext("1 letter", "%{count} letters", @match.current_word_letter_count)}
                  </span>
                </div>
                <.word_tiles
                  id="match-word-tiles"
                  letters={@match.current_word_letters}
                  wrap
                  class="w-full min-w-0"
                />
              </section>
            <% else %>
              <h2 class="font-display text-2xl font-bold text-ink">
                {match_heading(@match.status)}
              </h2>
            <% end %>

            <div>
              <h3 class="text-xs font-extrabold uppercase tracking-wider text-ink-subtle">
                {gettext("Turn order")}
              </h3>
              <ol id="match-players-order" class="mt-2 grid grid-cols-1 gap-2 sm:grid-cols-2">
                <li
                  :for={{player, idx} <- Enum.with_index(@match.players, 1)}
                  :key={player.id}
                  id={"match-player-#{player.id}"}
                  data-turn-position={idx}
                  aria-current={
                    if(@match.status == :playing and player.id == @match.current_player_id,
                      do: "true",
                      else: "false"
                    )
                  }
                  class={[
                    "flex min-h-12 items-center gap-3 rounded-md px-3 py-2",
                    if(@match.status == :playing and player.id == @match.current_player_id,
                      do: "bg-surface ring-2 ring-inset ring-brand",
                      else: "bg-sunken"
                    )
                  ]}
                >
                  <span class="font-display text-sm font-bold text-ink-subtle tabular-nums">
                    {idx}º
                  </span>
                  <.avatar name={player.username} player_index={idx} size="sm" />
                  <span class="min-w-0 flex-1 truncate text-sm font-extrabold text-ink">
                    {player.username}<span
                      :if={player.id == @current_scope.player.id}
                      class="font-normal text-ink-subtle"
                    > · {gettext("you")}</span>
                  </span>
                  <.badge
                    :if={@match.status == :playing and player.id == @match.current_player_id}
                    tone="success"
                  >
                    {gettext("On turn")}
                  </.badge>
                </li>
              </ol>
              <p class="mt-3 text-sm text-ink-subtle">
                {gettext("Order drawn at the start. Whoever completes a word starts the next one.")}
              </p>
            </div>

            <div class="flex flex-wrap gap-3">
              <.button id="match-back-to-rooms" variant="secondary" navigate={~p"/"}>
                Voltar para as salas
              </.button>
            </div>
          </div>
        </.card>
      </div>
    <% end %>
    """
  end

  defp turn_heading(%{your_turn?: true, current_player_username: name}),
    do: gettext("Your turn, %{name}!", name: name)

  defp turn_heading(%{current_player_username: name}),
    do: gettext("%{name}'s turn", name: name)

  defp match_heading(:finished), do: "Partida finalizada"
  defp match_heading(:game_over), do: "Partida encerrada"
  defp match_heading(_status), do: "Partida"
end
