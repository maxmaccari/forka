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
      with :ok <- Games.subscribe_to_match(scope, game_id),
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
     |> assign_new(:shortcuts?, fn -> true end)
     |> assign_new(:word_completion, fn -> nil end)
     |> assign_new(:dismissed_completion_tick, fn -> nil end)
     |> assign_new(:elimination, fn -> nil end)
     |> assign_new(:dismissed_elimination_tick, fn -> nil end)
     |> assign_new(:elimination_announcement, fn -> nil end)
     |> assign_new(:all_out?, fn -> false end)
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

  defp redirect_match_error(socket, _game_id, :timeout) do
    socket
    |> put_flash(:error, gettext("The room took too long to respond. Try again."))
    |> push_navigate(to: ~p"/")
  end

  defp redirect_match_error(socket, _game_id, _reason) do
    socket
    |> put_flash(:error, "Sala não encontrada.")
    |> push_navigate(to: ~p"/")
  end

  @impl true
  def handle_event("toggle_shortcuts", _params, socket) do
    {:noreply, update(socket, :shortcuts?, &(not &1))}
  end

  def handle_event("dismiss_draw", _params, socket) do
    {:noreply, assign(socket, :show_draw?, false)}
  end

  def handle_event("dismiss_word_completion", _params, socket) do
    tick =
      case socket.assigns.word_completion do
        %{tick: t} -> t
        _ -> socket.assigns.dismissed_completion_tick
      end

    {:noreply,
     socket
     |> assign(:word_completion, nil)
     |> assign(:dismissed_completion_tick, tick)}
  end

  def handle_event("dismiss_elimination", _params, socket) do
    tick =
      case socket.assigns.elimination do
        %{tick: t} -> t
        _ -> socket.assigns.dismissed_elimination_tick
      end

    {:noreply,
     socket
     |> assign(:elimination, nil)
     |> assign(:dismissed_elimination_tick, tick)}
  end

  def handle_event("dismiss_all_out", _params, socket) do
    {:noreply, assign(socket, :all_out?, false)}
  end

  def handle_event("guess_letter", %{"letter" => letter, "word" => word}, socket)
      when is_binary(letter) and is_binary(word) do
    with false <- guesses_paused?(socket.assigns),
         {word_number, ""} when word_number > 0 <- Integer.parse(word) do
      game_id = socket.assigns.match.id
      result = Games.guess(socket.assigns.current_scope, game_id, letter, word_number)
      handle_guess_result(socket, game_id, result)
    else
      _paused_or_bad_word -> {:noreply, socket}
    end
  end

  def handle_event("guess_letter", _params, socket), do: {:noreply, socket}

  defp guesses_paused?(%{
         show_draw?: show_draw?,
         word_completion: completion,
         elimination: elimination
       }),
       do: show_draw? or not is_nil(completion) or not is_nil(elimination)

  defp handle_guess_result(socket, _game_id, :ok), do: {:noreply, socket}

  defp handle_guess_result(socket, _game_id, {:error, :timeout}) do
    {:noreply,
     put_flash(socket, :error, gettext("The room took too long to respond. Try again."))}
  end

  defp handle_guess_result(socket, _game_id, {:error, reason})
       when reason in [
              :not_player_turn,
              :word_changed,
              :letter_already_guessed,
              :invalid_letter,
              :game_not_playing
            ],
       do: {:noreply, socket}

  defp handle_guess_result(socket, game_id, {:error, reason}),
    do: {:noreply, redirect_match_error(socket, game_id, reason)}

  @impl true
  def handle_info({:match_updated, payload}, socket) do
    scope = socket.assigns.current_scope

    case payload.status do
      :archived ->
        {:noreply, redirect_match_error(socket, payload.id, :game_archived)}

      :lobby ->
        {:noreply, push_navigate(socket, to: ~p"/rooms/#{payload.id}")}

      _other ->
        case Games.match_view_from_payload(scope, payload) do
          {:ok, %MatchView{} = match} ->
            {:noreply, apply_live_match_update(socket, match)}

          {:error, :not_a_participant} ->
            {:noreply, push_navigate(socket, to: ~p"/")}

          {:error, _reason} ->
            {:noreply, socket}
        end
    end
  end

  defp apply_live_match_update(socket, %MatchView{} = match) do
    viewer_id = socket.assigns.current_scope.player.id

    {completion, show_draw?} =
      next_completion_state(
        match.word_completion,
        socket.assigns.dismissed_completion_tick,
        socket.assigns.show_draw?
      )

    {elimination, dismissed_elim_tick, show_draw?} =
      next_elimination_state(match, viewer_id, completion, socket.assigns, show_draw?)

    announcement =
      next_elimination_announcement(match, viewer_id, socket.assigns.elimination_announcement)

    all_out? = next_all_out?(match, socket.assigns)

    {:ok, updated} = assign_match(socket, match, show_draw?)

    updated
    |> assign(:word_completion, completion)
    |> assign(:elimination, elimination)
    |> assign(:dismissed_elimination_tick, dismissed_elim_tick)
    |> assign(:elimination_announcement, announcement)
    |> assign(:all_out?, all_out?)
  end

  # Opens on the live :playing -> :game_over step, stays as the viewer left it afterwards.
  defp next_all_out?(%MatchView{status: :game_over}, %{match: %MatchView{status: :playing}}),
    do: true

  defp next_all_out?(%MatchView{status: :game_over}, %{all_out?: open?}), do: open?
  defp next_all_out?(_match, _assigns), do: false

  defp next_elimination_state(
         %MatchView{status: status},
         _viewer_id,
         _completion,
         assigns,
         show_draw?
       )
       when status != :playing do
    {nil, dismissed_tick(assigns), show_draw?}
  end

  defp next_elimination_state(_match, _viewer_id, completion, assigns, show_draw?)
       when not is_nil(completion) do
    {nil, dismissed_tick(assigns), show_draw?}
  end

  defp next_elimination_state(
         %MatchView{elimination: %{player_id: viewer_id, tick: tick} = elim},
         viewer_id,
         nil,
         %{dismissed_elimination_tick: dismissed},
         _show_draw?
       )
       when tick != dismissed do
    {elim, dismissed, false}
  end

  defp next_elimination_state(_match, _viewer_id, nil, assigns, show_draw?) do
    {assigns.elimination, assigns.dismissed_elimination_tick, show_draw?}
  end

  defp dismissed_tick(%{elimination: %{tick: tick}}), do: tick
  defp dismissed_tick(%{dismissed_elimination_tick: tick}), do: tick

  defp next_elimination_announcement(%MatchView{status: :game_over}, _viewer_id, _prev) do
    gettext("Everyone is out! Nobody was left to complete the word.")
  end

  defp next_elimination_announcement(
         %MatchView{elimination: %{player_id: viewer_id, score: score}},
         viewer_id,
         _prev
       ) do
    gettext(
      "Your rope snapped. You are out until the end of the match with %{points} pts locked.",
      points: score
    )
  end

  defp next_elimination_announcement(
         %MatchView{elimination: %{username: name, score: score}},
         _viewer_id,
         _prev
       ) do
    gettext("%{name} is out until the end of the match with %{points} pts locked.",
      name: name,
      points: score
    )
  end

  defp next_elimination_announcement(_match, _viewer_id, prev), do: prev

  defp next_completion_state(%{tick: tick} = completion, dismissed_tick, _show_draw?)
       when tick != dismissed_tick do
    {completion, false}
  end

  defp next_completion_state(%{tick: tick}, tick, show_draw?), do: {nil, show_draw?}
  defp next_completion_state(nil, _dismissed_tick, show_draw?), do: {nil, show_draw?}

  @impl true
  def render(assigns) do
    ~H"""
    <p id="match-word-complete-status" role="status" class="sr-only">
      <%= if @word_completion do %>
        {gettext("Word complete! %{name} guessed %{letter} and scored %{points} points.",
          name: @word_completion.closer_username,
          letter: @word_completion.letter,
          points: @word_completion.total_points
        )}
      <% end %>
    </p>
    <p id="match-elimination-status" role="status" class="sr-only">
      {@elimination_announcement}
    </p>
    <%= if @show_draw? do %>
      <main class="flex flex-1 items-center justify-center px-4 py-6 sm:px-6">
        <.turn_order_draw match={@match} viewer_id={@current_scope.player.id} />
      </main>
    <% else %>
      <.match_header match={@match} current_player={@current_player} />

      <div id="match-stage" class="flex min-h-0 flex-1 flex-col lg:flex-row">
        <aside
          aria-label={gettext("Players")}
          class="flex shrink-0 flex-col gap-3 px-3 pt-4 pb-2 sm:px-4 lg:w-72 lg:border-r-2 lg:border-line lg:px-6 lg:py-6"
        >
          <h2 class="hidden font-display text-xl font-bold text-ink lg:block">
            {gettext("Players")}
          </h2>
          <ol
            id="match-players-order"
            class={[
              "grid gap-2 pt-2 lg:flex lg:flex-col lg:gap-3 lg:pt-0",
              player_grid_class(@match.player_count)
            ]}
          >
            <.player_card
              :for={{player, idx} <- Enum.with_index(@match.players, 1)}
              :key={player.id}
              player={player}
              position={idx}
              is_current?={player.id == @match.current_player_id}
              is_viewer?={player.id == @current_scope.player.id}
              playing?={@match.status == :playing}
            />
          </ol>
          <p class="mt-auto hidden text-sm text-ink-subtle lg:block">
            {gettext("Order drawn at the start. Whoever completes a word starts the next one.")}
          </p>
        </aside>

        <main
          id="match-stage-card"
          class="flex min-h-0 min-w-0 flex-1 flex-col items-center gap-3 px-3 py-3 sm:gap-6 sm:px-6 sm:py-6 lg:justify-center lg:gap-6 lg:px-8 lg:py-8"
        >
          <.turn_banner match={@match} />

          <.all_out_summary
            :if={@match.status == :game_over}
            id="match-all-out-summary"
            match={@match}
          />

          <section
            :if={@match.status == :playing}
            id="match-first-word"
            aria-label={gettext("Word")}
            class="flex w-full min-h-0 min-w-0 flex-1 flex-col items-center justify-center gap-3 py-2"
          >
            <span
              id="match-word-length"
              class="text-xs font-extrabold uppercase tracking-wider text-ink-subtle tabular-nums"
            >
              {ngettext("1 letter", "%{count} letters", @match.current_word_letter_count)}
            </span>
            <.word_tiles
              id="match-word-tiles"
              letters={@match.current_word_letters}
              last_letter={@match.last_revealed_letter}
              wrap
              class="w-full min-w-0"
            />
          </section>

          <div
            :if={@match.status == :playing and not is_nil(@match.viewer_lives)}
            id="match-viewer-rope"
            class="flex w-full shrink-0 items-center justify-between gap-3 rounded-md bg-surface px-4 py-2 ring-1 ring-inset ring-line sm:w-auto sm:justify-center sm:gap-4"
          >
            <span class="text-sm font-extrabold text-ink-muted">
              {gettext("Your rope")}
            </span>
            <.rope id="match-viewer-rope-svg" tries={@match.viewer_lives} size={:md} />
          </div>

          <.keyboard
            :if={@match.status == :playing}
            id="match-keyboard"
            word_number={@match.word_number}
            guesses={@match.guesses}
            waiting={not @match.your_turn? or @match.viewer_status == :dead}
            wait_message={keyboard_wait_message(@match)}
            phone_wait_message={keyboard_phone_wait_message(@match)}
            desktop_note={keyboard_desktop_note(@match)}
            shortcuts={@shortcuts?}
            on_toggle_shortcuts={if(@match.viewer_status == :alive, do: "toggle_shortcuts")}
            class="w-full max-w-3xl shrink-0"
          />
        </main>
      </div>

      <.word_complete_stage :if={@word_completion} completion={@word_completion} />
      <.eliminated_stage
        :if={@elimination}
        match={@match}
        elimination={@elimination}
        viewer_id={@current_scope.player.id}
      />
      <.all_out_stage :if={@all_out?} match={@match} />
    <% end %>
    """
  end

  defp match_header(assigns) do
    ~H"""
    <header
      data-match-header
      class="sticky top-0 z-30 flex min-h-14 w-full flex-wrap items-center gap-x-2 gap-y-1 border-b border-line bg-surface px-3 py-2 sm:px-4 md:flex-nowrap lg:min-h-16 lg:gap-x-4 lg:px-6"
    >
      <div class="flex shrink-0 items-center">
        <.icon_button
          id="match-back-to-rooms"
          icon="hero-arrow-left"
          aria_label={gettext("Back to rooms")}
          navigate={~p"/"}
          class="lg:hidden"
        />
        <.link
          id="match-logo-link"
          navigate={~p"/"}
          class="hidden shrink-0 items-center rounded-md py-1 lg:inline-flex"
        >
          <Layouts.forka_logo />
        </.link>
      </div>

      <div class="min-w-0 flex-1">
        <p
          id="match-room-name"
          class="min-w-0 wrap-break-word font-display text-base font-semibold leading-tight text-ink lg:inline lg:text-xl"
        >
          {@match.name}
        </p>
        <span
          :if={@match.status == :playing and @match.word_number}
          class="hidden text-ink-subtle lg:inline"
        >
          {" · "}
        </span>
        <span
          :if={@match.status == :playing and @match.word_number}
          id="match-word-progress"
          class="block font-display text-sm font-semibold text-ink-muted tabular-nums lg:inline lg:text-xl"
        >
          {gettext("Word %{current} of %{total}",
            current: @match.word_number,
            total: @match.total_words
          )}
        </span>
      </div>

      <div class="flex shrink-0 items-center gap-2 md:order-last">
        <Layouts.theme_toggle />
        <div :if={@current_player} class="hidden lg:block">
          <Layouts.player_account_menu current_player={@current_player} />
        </div>
      </div>

      <div
        :if={@match.current_word_category}
        id="match-word-category"
        class="flex w-full min-w-0 md:w-auto md:max-w-xs md:shrink-0"
      >
        <.badge tone="accent" class="max-w-full [&>span]:min-w-0 [&>span]:truncate">
          {@match.current_word_category}
        </.badge>
      </div>
    </header>
    """
  end

  defp player_grid_class(count) when count <= 2, do: "grid-cols-2"
  defp player_grid_class(3), do: "grid-cols-2 min-[420px]:grid-cols-3"
  defp player_grid_class(_count), do: "grid-cols-2 min-[420px]:grid-cols-3 sm:grid-cols-4"

  defp keyboard_phone_wait_message(%MatchView{viewer_status: :dead}),
    do: gettext("You are out")

  defp keyboard_phone_wait_message(_match), do: gettext("Wait for your turn")

  defp keyboard_wait_message(%MatchView{viewer_status: :dead, current_player_username: name})
       when is_binary(name) do
    gettext("Your rope snapped. You are watching %{name}'s letters live.", name: name)
  end

  defp keyboard_wait_message(%MatchView{viewer_status: :dead}) do
    gettext("Your rope snapped. You are out for the rest of the match.")
  end

  defp keyboard_wait_message(%MatchView{current_player_username: name})
       when is_binary(name) do
    gettext("Wait for your turn. %{name}'s letters appear here live.", name: name)
  end

  defp keyboard_wait_message(_match), do: gettext("Wait for your turn")

  defp keyboard_desktop_note(%MatchView{your_turn?: true}) do
    gettext("Click a letter or type on your keyboard. Accents and Ç count as the base letter.")
  end

  defp keyboard_desktop_note(match), do: keyboard_wait_message(match)
end
