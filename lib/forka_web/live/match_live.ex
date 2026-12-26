defmodule ForkaWeb.MatchLive do
  use ForkaWeb, :live_view

  alias Forka.Games
  alias Forka.Games.MatchView
  alias Forka.Scope
  alias ForkaWeb.Layouts

  @impl true
  def mount(%{"id" => game_id} = params, _session, socket) do
    scope = socket.assigns.current_scope
    show_draw? = params["draw"] == "1"

    if connected?(socket) do
      mount_connected(socket, scope, game_id, show_draw?)
    else
      mount_static(socket, scope, game_id, show_draw?)
    end
  end

  # Only `close_draw_url/2` patches this screen; the mount already read the params.
  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  # The static render has no join budget to keep, so it reads the match as before.
  defp mount_static(socket, scope, game_id, show_draw?) do
    case Games.get_match_view(scope, game_id) do
      {:ok, %MatchView{} = match} -> socket |> configure_moves() |> init_match(match, show_draw?)
      {:error, reason} -> {:ok, redirect_match_error(socket, game_id, reason)}
    end
  end

  # The connected mount returns before any call to the room process, so a slow room can
  # never outlast the socket join. The match loads from `handle_async/3`.
  defp mount_connected(socket, scope, game_id, show_draw?) do
    socket =
      socket
      |> assign(:game_id, game_id)
      |> assign(:draw_requested?, show_draw?)
      |> configure_moves()
      |> stream(:moves, [], reset: true)
      |> assign(:last_move_tick, nil)
      |> assign(:page_title, gettext("Match"))
      |> assign(:match, nil)
      |> assign(:show_draw?, false)
      |> assign_defaults()
      |> start_match_load(scope, game_id)

    {:ok, socket}
  end

  defp start_match_load(socket, scope, game_id) do
    socket
    |> assign(:match_state, :loading)
    |> start_async(:load_match, fn -> Games.get_match_view(scope, game_id) end)
  end

  defp configure_moves(socket),
    do: stream_configure(socket, :moves, dom_id: &"match-move-#{&1.tick}")

  defp init_match(socket, %MatchView{} = match, show_draw?) do
    effective_show_draw? = show_draw? and match.status == :playing
    initial_moves = if effective_show_draw?, do: [], else: match.moves

    socket =
      socket
      |> stream(:moves, initial_moves, reset: true)
      |> assign(:last_move_tick, newest_move_tick(initial_moves))
      |> assign(:sound_move_tick, newest_move_tick(match.moves) || 0)
      |> assign(:dismissed_completion_tick, overlay_tick(match.word_completion))
      |> assign(:dismissed_unsolved_tick, overlay_tick(match.word_unsolved))
      |> assign(:dismissed_elimination_tick, overlay_tick(match.elimination))

    assign_match(socket, match, effective_show_draw?)
  end

  defp overlay_tick(%{tick: tick}), do: tick
  defp overlay_tick(nil), do: nil

  defp assign_match(socket, %MatchView{} = match, show_draw?) do
    page_title =
      if match.status in [:finished, :game_over],
        do: "#{match.name} · #{gettext("Results")}",
        else: "#{match.name} · Partida"

    {:ok,
     socket
     |> assign(:page_title, page_title)
     |> assign(:match, put_presence(socket.assigns.current_scope, match))
     |> assign(:last_word?, MatchView.last_word?(match))
     |> assign_defaults()
     |> assign_turn_timeout_notice()
     |> assign_countdown()
     |> assign(:show_draw?, show_draw? and match.status == :playing)}
  end

  # Who is offline comes from Presence, not from the persisted match: merge it into each
  # projection. Before this screen is tracked (the static render) everyone shows online.
  defp put_presence(scope, %MatchView{} = match) do
    case Games.offline_players(scope, match) do
      {:ok, offline} -> MatchView.put_offline(match, offline)
      {:error, _reason} -> match
    end
  end

  defp assign_defaults(socket) do
    socket
    |> assign_new(:shortcuts?, fn -> true end)
    |> assign_new(:word_completion, fn -> nil end)
    |> assign_new(:dismissed_completion_tick, fn -> nil end)
    |> assign_new(:word_unsolved, fn -> nil end)
    |> assign_new(:dismissed_unsolved_tick, fn -> nil end)
    |> assign_new(:elimination, fn -> nil end)
    |> assign_new(:dismissed_elimination_tick, fn -> nil end)
    |> assign_new(:elimination_announcement, fn -> nil end)
    |> assign_new(:all_out?, fn -> false end)
    |> assign_new(:fresh_finish?, fn -> false end)
    |> assign_new(:win_pending?, fn -> false end)
    |> assign_new(:match_menu, fn -> nil end)
    |> assign_new(:match_notice, fn -> nil end)
    |> assign_new(:match_state, fn -> :ready end)
    |> assign_new(:turn_seconds_left, fn -> nil end)
    |> assign_new(:countdown_armed?, fn -> false end)
    |> assign_new(:countdown_ticked?, fn -> false end)
    |> assign_new(:refreshed_deadline, fn -> nil end)
  end

  # The countdown is the server's deadline read against the Games clock, every second.
  # One timer per LiveView: a tick re-arms it while the match has a countdown.
  defp assign_countdown(socket) do
    socket
    |> assign(:turn_seconds_left, Games.turn_seconds_left(socket.assigns.match))
    |> ensure_countdown_tick()
  end

  defp ensure_countdown_tick(%{assigns: %{countdown_armed?: true}} = socket), do: socket

  defp ensure_countdown_tick(socket) do
    if connected?(socket) and is_integer(socket.assigns.turn_seconds_left) do
      Process.send_after(self(), :countdown_tick, 1_000)
      assign(socket, :countdown_armed?, true)
    else
      socket
    end
  end

  # At zero the room's timeout is due. Read the match once per deadline: the read starts a
  # stopped room, whose catch-up applies the timeout and broadcasts, and replaces a
  # snapshot that missed a broadcast between the first read and the subscription.
  defp refresh_at_zero(
         %{
           assigns: %{
             turn_seconds_left: 0,
             match: %MatchView{turn_timer: %{deadline_at: deadline}}
           }
         } = socket
       ) do
    if socket.assigns.refreshed_deadline == deadline do
      socket
    else
      scope = socket.assigns.current_scope
      game_id = socket.assigns.match.id

      socket
      |> assign(:refreshed_deadline, deadline)
      |> start_async(:refresh_match, fn -> Games.get_match_view(scope, game_id) end)
    end
  end

  defp refresh_at_zero(socket), do: socket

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
  def handle_async(:load_match, {:ok, {:ok, %MatchView{} = match}}, socket) do
    # The read is the authorization: subscribe only now. An update that lands between the
    # read and the subscription is caught up by reading once more after it (an offline
    # countdown can start in that gap).
    # Presence: listen first, then mark this screen open; it leaves when the process ends.
    scope = socket.assigns.current_scope
    :ok = Games.subscribe_to_match_view(scope, match)
    :ok = Games.subscribe_to_match_presence(scope, match.id)
    :ok = Games.track_match_presence(scope, match.id)
    {:ok, socket} = init_match(socket, caught_up(scope, match), socket.assigns.draw_requested?)
    {:noreply, assign(socket, :match_state, :ready)}
  end

  def handle_async(:load_match, {:ok, {:error, :timeout}}, socket),
    do: {:noreply, fail_load(socket)}

  def handle_async(:load_match, {:ok, {:error, reason}}, socket),
    do: {:noreply, redirect_match_error(socket, socket.assigns.game_id, reason)}

  def handle_async(:load_match, {:exit, _reason}, socket), do: {:noreply, fail_load(socket)}

  def handle_async(:refresh_match, {:ok, {:ok, %MatchView{status: :playing} = match}}, socket),
    do: {:noreply, apply_live_match_update(socket, match)}

  # Anything else (a finished match, an error, an exit) arrives as a broadcast or is
  # handled by the next read; the screen keeps what it shows.
  def handle_async(:refresh_match, _other, socket), do: {:noreply, socket}

  defp caught_up(scope, %MatchView{id: game_id} = loaded) do
    case Games.get_match_view(scope, game_id) do
      {:ok, %MatchView{} = fresh} -> fresh
      _error -> loaded
    end
  end

  defp fail_load(socket) do
    socket
    |> assign(:match_state, :failed)
    |> put_flash(:error, gettext("The room took too long to respond. Try again."))
  end

  @impl true
  def handle_event("retry_match", _params, %{assigns: %{match_state: :failed}} = socket) do
    scope = socket.assigns.current_scope
    {:noreply, start_match_load(socket, scope, socket.assigns.game_id)}
  end

  def handle_event(_event, _params, %{assigns: %{match: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("toggle_shortcuts", _params, socket) do
    {:noreply, update(socket, :shortcuts?, &(not &1))}
  end

  def handle_event("dismiss_draw", _params, socket) do
    moves = socket.assigns.match.moves

    {:noreply,
     socket
     |> assign(:show_draw?, false)
     |> stream(:moves, moves, reset: true)
     |> assign(:last_move_tick, newest_move_tick(moves))
     |> close_draw_url(true)}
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
     |> assign(:dismissed_completion_tick, tick)
     |> push_win_once_revealed()}
  end

  def handle_event("dismiss_word_unsolved", _params, socket) do
    tick =
      case socket.assigns.word_unsolved do
        %{tick: t} -> t
        _ -> socket.assigns.dismissed_unsolved_tick
      end

    {:noreply,
     socket
     |> assign(:word_unsolved, nil)
     |> assign(:dismissed_unsolved_tick, tick)
     |> push_win_once_revealed()}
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

  def handle_event("open_match_menu", _params, socket) do
    if blocking_overlay_open?(socket.assigns) do
      {:noreply, socket}
    else
      {:noreply, assign(socket, :match_menu, :list)}
    end
  end

  # Each sheet names itself when it closes. The menu sheet stays on screen for its
  # close transition after `ask_give_up` opens the confirmation, so a tap on
  # "Desistir" there also clicks away from the menu, and that close arrives before
  # `confirm_give_up`: a close only applies to the sheet that is open.
  def handle_event("close_match_menu", %{"sheet" => sheet}, socket) do
    {:noreply, assign(socket, :match_menu, close_sheet(socket.assigns.match_menu, sheet))}
  end

  def handle_event("close_match_menu", _params, socket) do
    {:noreply, assign(socket, :match_menu, nil)}
  end

  def handle_event("ask_give_up", _params, %{assigns: %{match_menu: :list}} = socket) do
    if can_give_up?(socket.assigns.match) and not blocking_overlay_open?(socket.assigns) do
      {:noreply, assign(socket, :match_menu, :confirm)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("ask_give_up", _params, socket), do: {:noreply, socket}

  def handle_event("confirm_give_up", _params, %{assigns: %{match_menu: :confirm}} = socket) do
    game_id = socket.assigns.match.id
    result = Games.give_up_game(socket.assigns.current_scope, game_id)
    handle_give_up_result(socket, game_id, result)
  end

  def handle_event("confirm_give_up", _params, socket), do: {:noreply, socket}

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

  def handle_event(
        "restart_match",
        _params,
        %{assigns: %{match: %MatchView{status: status} = match}} = socket
      )
      when status in [:finished, :game_over] do
    if blocking_overlay_open?(socket.assigns) do
      {:noreply, socket}
    else
      result = Games.restart_game(socket.assigns.current_scope, match.id)
      handle_restart_result(socket, match.id, result)
    end
  end

  def handle_event("restart_match", _params, socket), do: {:noreply, socket}

  defp can_give_up?(%MatchView{status: :playing, viewer_status: status})
       when status in [:alive, :out_for_word],
       do: true

  defp can_give_up?(_match), do: false

  defp close_sheet(:list, "list"), do: nil
  defp close_sheet(:confirm, "confirm"), do: nil
  defp close_sheet(match_menu, _closed_sheet), do: match_menu

  defp blocking_overlay_open?(%{
         show_draw?: show_draw?,
         word_completion: completion,
         word_unsolved: unsolved,
         elimination: elimination,
         all_out?: all_out?
       }),
       do:
         show_draw? or not is_nil(completion) or not is_nil(unsolved) or
           not is_nil(elimination) or all_out?

  defp guesses_paused?(%{match_menu: match_menu} = assigns),
    do: blocking_overlay_open?(assigns) or not is_nil(match_menu)

  defp handle_give_up_result(socket, _game_id, :ok), do: {:noreply, socket}

  defp handle_give_up_result(socket, _game_id, {:error, :timeout}) do
    {:noreply,
     socket
     |> assign(:match_menu, nil)
     |> put_flash(:error, gettext("The room took too long to respond. Try again."))}
  end

  defp handle_give_up_result(socket, _game_id, {:error, reason})
       when reason in [:player_already_out, :game_not_playing] do
    {:noreply, assign(socket, :match_menu, nil)}
  end

  defp handle_give_up_result(socket, game_id, {:error, reason}),
    do: {:noreply, redirect_match_error(socket, game_id, reason)}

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
              :game_not_playing,
              :turn_timed_out
            ],
       do: {:noreply, socket}

  defp handle_guess_result(socket, game_id, {:error, reason}),
    do: {:noreply, redirect_match_error(socket, game_id, reason)}

  defp handle_restart_result(socket, game_id, :ok),
    do: {:noreply, push_navigate(socket, to: ~p"/rooms/#{game_id}")}

  defp handle_restart_result(socket, _game_id, {:error, {:already_seated, _seat_id}}) do
    {:noreply,
     put_flash(
       socket,
       :error,
       gettext("You are already in another room. Leave it before playing again.")
     )}
  end

  defp handle_restart_result(socket, _game_id, {:error, :unauthorized}) do
    {:noreply, put_flash(socket, :error, gettext("Only the room owner can restart the room."))}
  end

  defp handle_restart_result(socket, _game_id, {:error, :game_in_progress}),
    do: {:noreply, socket}

  defp handle_restart_result(socket, _game_id, {:error, :timeout}) do
    {:noreply,
     put_flash(socket, :error, gettext("The room took too long to respond. Try again."))}
  end

  defp handle_restart_result(socket, game_id, {:error, reason}),
    do: {:noreply, redirect_match_error(socket, game_id, reason)}

  @impl true
  def handle_info({:match_updated, payload}, socket) do
    scope = socket.assigns.current_scope

    case payload.status do
      :archived ->
        {:noreply, redirect_match_error(socket, payload.id, :game_archived)}

      :lobby ->
        {:noreply, handle_lobby_broadcast(socket, scope, payload)}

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

  # A screen opened or closed: re-read who is offline; the rest of the match is unchanged.
  def handle_info(
        %Phoenix.Socket.Broadcast{event: "presence_diff"},
        %{assigns: %{match: %MatchView{} = match}} = socket
      ) do
    {:noreply, assign(socket, :match, put_presence(socket.assigns.current_scope, match))}
  end

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket),
    do: {:noreply, socket}

  def handle_info(:countdown_tick, %{assigns: %{match: %MatchView{}}} = socket) do
    {:noreply,
     socket
     |> assign(countdown_armed?: false, countdown_ticked?: true)
     |> assign_countdown()
     |> refresh_at_zero()}
  end

  def handle_info(:countdown_tick, socket),
    do: {:noreply, assign(socket, :countdown_armed?, false)}

  defp handle_lobby_broadcast(socket, scope, payload) do
    case Games.match_view_from_payload(scope, payload) do
      {:ok, %MatchView{}} ->
        push_navigate(socket, to: ~p"/rooms/#{payload.id}")

      {:error, :not_a_participant} ->
        socket
        |> put_flash(
          :info,
          gettext("You are already in another room, so you did not return to this one.")
        )
        |> push_navigate(to: ~p"/")

      {:error, _reason} ->
        socket
    end
  end

  defp apply_live_match_update(socket, %MatchView{} = match) do
    prev_assigns = socket.assigns
    viewer_id = Scope.actor_id(prev_assigns.current_scope)
    overlays = next_overlay_states(match, viewer_id, prev_assigns)

    {:ok, updated} = assign_match(socket, match, overlays.show_draw?)

    updated
    |> sync_move_log(prev_assigns, match, overlays.show_draw?)
    |> assign(:word_completion, overlays.completion)
    |> assign(:word_unsolved, overlays.unsolved)
    |> assign(:elimination, overlays.elimination)
    |> assign(:dismissed_elimination_tick, overlays.dismissed_elim_tick)
    |> assign(:elimination_announcement, overlays.announcement)
    |> assign(:all_out?, overlays.all_out?)
    |> assign(:match_menu, overlays.match_menu)
    |> assign(:match_notice, overlays.match_notice)
    |> assign(:fresh_finish?, fresh_finish?(match, prev_assigns))
    |> push_rope_worn(prev_assigns.match, match, viewer_id)
    |> push_match_sound(match)
    |> assign(:win_pending?, win_pending?(match, prev_assigns))
    |> push_win_once_revealed()
    |> assign_countdown()
    |> close_draw_url(prev_assigns.show_draw?)
  end

  # A closed draw leaves the URL, so a reload opens the board.
  defp close_draw_url(%{assigns: %{show_draw?: false, game_id: id}} = socket, true),
    do: push_patch(socket, to: ~p"/rooms/#{id}/match", replace: true)

  defp close_draw_url(socket, _was_open?), do: socket

  # True from the live :playing -> :finished step on, when the last word was solved. A reload,
  # an already-ended Match, "Todo mundo caiu!" (:game_over), or a final word where everyone's
  # rope snapped (:word_unsolved) gets no confetti.
  defp fresh_finish?(%MatchView{status: :finished, word_unsolved: nil}, %{
         match: %MatchView{status: :playing}
       }),
       do: true

  defp fresh_finish?(%MatchView{status: :finished, word_unsolved: nil}, %{fresh_finish?: fresh?}),
    do: fresh?

  defp fresh_finish?(_match, _assigns), do: false

  # Tells the browser about the viewer's own new miss, so it can buzz. Read from the moves: a
  # sixth miss that ends the word renews the rope in the same update, and a give-up empties
  # the rope without a miss.
  defp push_rope_worn(socket, prev_match, match, viewer_id) do
    seen = newest_move_tick(prev_match.moves) || 0

    if Enum.any?(match.moves, &own_miss_after?(&1, viewer_id, seen)),
      do: push_event(socket, "rope-worn", %{}),
      else: socket
  end

  defp own_miss_after?(%{kind: :wrong, player_id: viewer_id, tick: tick}, viewer_id, seen),
    do: tick > seen

  defp own_miss_after?(_move, _viewer_id, _seen), do: false

  # Tells every screen the sound of the newest move it has not sent audio for, whoever made it. The
  # browser plays it only when its player turned Sons on.
  defp push_match_sound(socket, match) do
    seen = socket.assigns.sound_move_tick

    case match.moves do
      [%{tick: tick} = move | _] when tick > seen ->
        socket |> assign(:sound_move_tick, tick) |> push_sound(move_sound_url(move))

      _nothing_new ->
        socket
    end
  end

  defp push_sound(socket, url), do: push_event(socket, "match-sound", %{url: url})

  # The miss that snaps the rope is the snap alone.
  defp move_sound_url(%{snapped?: true}), do: ~p"/sounds/snap.mp3"
  defp move_sound_url(%{kind: :wrong}), do: ~p"/sounds/miss.mp3"
  defp move_sound_url(%{kind: :correct}), do: ~p"/sounds/hit.mp3"

  # True from the live :playing -> :finished step until the win sound is sent. Every finished
  # Match has a winner or a tie, also when nobody solved the last word; "Todo mundo caiu!"
  # (:game_over) has neither, and a reload never sees the step.
  defp win_pending?(%MatchView{status: :finished}, %{match: %MatchView{status: :playing}}),
    do: true

  defp win_pending?(%MatchView{status: :finished}, %{win_pending?: pending?}), do: pending?
  defp win_pending?(_match, _assigns), do: false

  # The win waits for the last word's sheet to close, so it follows the last move's event.
  # It does not depend on Animações or reduced motion, unlike the confetti.
  defp push_win_once_revealed(
         %{assigns: %{win_pending?: true, word_completion: nil, word_unsolved: nil}} = socket
       ) do
    socket |> assign(:win_pending?, false) |> push_sound(~p"/sounds/win.mp3")
  end

  defp push_win_once_revealed(socket), do: socket

  defp next_overlay_states(match, viewer_id, prev_assigns) do
    {completion, show_draw?} =
      next_completion_state(
        match.word_completion,
        prev_assigns.dismissed_completion_tick,
        prev_assigns.show_draw?
      )

    {unsolved, show_draw?} =
      next_completion_state(
        match.word_unsolved,
        prev_assigns.dismissed_unsolved_tick,
        show_draw?
      )

    word_ended? = not is_nil(completion) or not is_nil(unsolved)

    {elimination, dismissed_elim_tick, show_draw?} =
      next_elimination_state(match, viewer_id, word_ended?, prev_assigns, show_draw?)

    all_out? = next_all_out?(match, prev_assigns)

    %{
      completion: completion,
      unsolved: unsolved,
      elimination: elimination,
      dismissed_elim_tick: dismissed_elim_tick,
      show_draw?: show_draw?,
      announcement:
        next_elimination_announcement(
          match,
          viewer_id,
          carried_announcement(prev_assigns.match, match, prev_assigns.elimination_announcement),
          MatchView.last_word?(match)
        ),
      all_out?: all_out?,
      match_menu: next_match_menu(match, word_ended?, all_out?, prev_assigns.match_menu),
      match_notice: next_match_notice(match, viewer_id)
    }
  end

  defp sync_move_log(socket, _prev_assigns, _match, true), do: socket

  defp sync_move_log(
         socket,
         %{match: prev_match, show_draw?: prev_draw?, last_move_tick: prev_tick},
         match,
         false
       ) do
    if prev_draw? or player_roster_changed?(prev_match, match) do
      socket
      |> stream(:moves, match.moves, reset: true)
      |> assign(:last_move_tick, newest_move_tick(match.moves))
    else
      new_moves =
        match.moves
        |> Enum.filter(&(&1.tick > (prev_tick || 0)))
        |> Enum.sort_by(& &1.tick, :asc)

      socket
      |> insert_moves_at_top(new_moves)
      |> assign(:last_move_tick, newest_move_tick(match.moves) || prev_tick)
    end
  end

  defp insert_moves_at_top(socket, []), do: socket

  defp insert_moves_at_top(socket, moves) do
    Enum.reduce(moves, socket, fn move, acc ->
      stream_insert(acc, :moves, move, at: 0)
    end)
  end

  defp player_roster_changed?(%MatchView{players: prev}, %MatchView{players: curr}) do
    Enum.map(prev, & &1.id) != Enum.map(curr, & &1.id)
  end

  defp newest_move_tick([%{tick: tick} | _]), do: tick
  defp newest_move_tick([]), do: nil

  defp next_match_menu(_match, true, _all_out?, _current), do: nil
  defp next_match_menu(_match, _word_ended?, true, _current), do: nil

  defp next_match_menu(%MatchView{status: status}, _word_ended?, _all_out?, :confirm)
       when status != :playing,
       do: nil

  defp next_match_menu(%MatchView{viewer_status: :dead}, _word_ended?, _all_out?, :confirm),
    do: nil

  defp next_match_menu(_match, _word_ended?, _all_out?, current), do: current

  defp next_match_notice(
         %MatchView{status: :playing, give_up: %{player_id: viewer_id}},
         viewer_id
       ) do
    gettext("You gave up. Your points are locked.")
  end

  defp next_match_notice(_match, _viewer_id), do: nil

  # Shown from the missed turn until the next move. Read from the match itself, so a screen
  # that mounts after the broadcast (a reload, a phone waking up) shows it too.
  defp assign_turn_timeout_notice(%{assigns: %{match: match, current_scope: scope}} = socket),
    do: assign(socket, :turn_timeout_notice, turn_timeout_notice(match, Scope.actor_id(scope)))

  defp turn_timeout_notice(
         %MatchView{turn_timer: %{timeout: %{offline?: true}}} = match,
         viewer_id
       ),
       do: offline_skip_text(match, viewer_id)

  defp turn_timeout_notice(
         %MatchView{status: :playing, turn_timer: %{timeout: %{player_id: viewer_id}}},
         viewer_id
       ),
       do: gettext("You ran out of time and lost your turn.")

  defp turn_timeout_notice(
         %MatchView{status: :playing, turn_timer: %{timeout: %{username: name}}},
         _viewer_id
       ),
       do: gettext("%{name} ran out of time and lost the turn.", name: name)

  defp turn_timeout_notice(_match, _viewer_id), do: nil

  # Opens on the live :playing -> :game_over step, stays as the viewer left it afterwards.
  defp next_all_out?(%MatchView{status: :game_over}, %{match: %MatchView{status: :playing}}),
    do: true

  defp next_all_out?(%MatchView{status: :game_over}, %{all_out?: open?}), do: open?
  defp next_all_out?(_match, _assigns), do: false

  defp next_elimination_state(
         %MatchView{status: status},
         _viewer_id,
         _word_ended?,
         assigns,
         show_draw?
       )
       when status != :playing do
    {nil, dismissed_tick(assigns), show_draw?}
  end

  defp next_elimination_state(
         %MatchView{viewer_status: :alive},
         _viewer_id,
         _word_ended?,
         assigns,
         show_draw?
       ) do
    {nil, dismissed_tick(assigns), show_draw?}
  end

  defp next_elimination_state(_match, _viewer_id, true, assigns, show_draw?) do
    {nil, dismissed_tick(assigns), show_draw?}
  end

  defp next_elimination_state(
         %MatchView{elimination: %{player_id: viewer_id, tick: tick} = elim},
         viewer_id,
         false,
         %{dismissed_elimination_tick: dismissed},
         _show_draw?
       )
       when tick != dismissed do
    {elim, dismissed, false}
  end

  defp next_elimination_state(_match, _viewer_id, false, assigns, show_draw?) do
    {assigns.elimination, assigns.dismissed_elimination_tick, show_draw?}
  end

  defp dismissed_tick(%{elimination: %{tick: tick}}), do: tick
  defp dismissed_tick(%{dismissed_elimination_tick: tick}), do: tick

  defp next_elimination_announcement(%{status: :playing, elimination: %{} = elim}, id, _p, true) do
    if elim.player_id == id do
      gettext(
        "Out for this word. Your %{points} pts still count. It was the last word.",
        points: elim.score
      )
    else
      gettext("%{name} is out for the last word.", name: elim.username)
    end
  end

  defp next_elimination_announcement(match, viewer_id, prev, _last_word?),
    do: next_elimination_announcement(match, viewer_id, prev)

  defp next_elimination_announcement(%MatchView{status: :game_over}, _viewer_id, _prev) do
    gettext("Everyone is out! Nobody was left to complete the word.")
  end

  defp next_elimination_announcement(
         %MatchView{word_unsolved: %{} = unsolved, give_up: give_up},
         viewer_id,
         prev
       ) do
    unsolved_text = unsolved_announcement(unsolved)

    case give_up_announcement(give_up, viewer_id) do
      nil -> unsolved_text || prev
      give_up_text when is_binary(unsolved_text) -> "#{give_up_text} #{unsolved_text}"
      give_up_text -> give_up_text
    end
  end

  defp next_elimination_announcement(
         %MatchView{elimination: %{player_id: viewer_id, score: score}},
         viewer_id,
         _prev
       ) do
    gettext(
      "Out for this word. Your %{points} pts still count. You return on the next word with a new rope.",
      points: score
    )
  end

  defp next_elimination_announcement(
         %MatchView{elimination: %{username: name}},
         _viewer_id,
         _prev
       ) do
    gettext("%{name} is out for this word and returns on the next word.", name: name)
  end

  defp next_elimination_announcement(%MatchView{give_up: give_up}, viewer_id, prev) do
    give_up_announcement(give_up, viewer_id) || prev
  end

  defp unsolved_announcement(%{word: word, final_word?: true}) do
    gettext("Nobody completed the word %{word}. Final word of the match!",
      word: String.upcase(word)
    )
  end

  defp unsolved_announcement(%{word: word, next_player_username: name}) when is_binary(name) do
    gettext("Nobody completed the word %{word}. %{name} starts the next one.",
      word: String.upcase(word),
      name: name
    )
  end

  defp unsolved_announcement(_unsolved), do: nil

  defp give_up_announcement(%{player_id: actor_id, username: name, score: score}, viewer_id)
       when actor_id != viewer_id do
    gettext("%{name} gave up the match with %{points} pts locked.",
      name: name,
      points: score
    )
  end

  defp give_up_announcement(_give_up, _viewer_id), do: nil

  # An announcement lasts for its word: a new word or the end of the Match clears it.
  defp carried_announcement(%MatchView{word_number: word}, %MatchView{word_number: word}, prev),
    do: prev

  defp carried_announcement(_prev_match, _match, _prev), do: nil

  defp next_completion_state(%{tick: tick} = completion, dismissed_tick, _show_draw?)
       when tick != dismissed_tick do
    {completion, false}
  end

  defp next_completion_state(%{tick: tick}, tick, show_draw?), do: {nil, show_draw?}
  defp next_completion_state(nil, _dismissed_tick, show_draw?), do: {nil, show_draw?}

  defp viewer_tries_restored(completion, scope),
    do: MatchView.tries_restored(completion, Scope.actor_id(scope))

  defp tries_restored_announcement(0), do: nil

  defp tries_restored_announcement(count),
    do: ngettext("You got 1 try back.", "You got %{count} tries back.", count)

  defp draw_offline_countdown?(%MatchView{} = match, seconds_left)
       when is_integer(seconds_left) do
    not is_nil(MatchView.offline_turn(match)) and is_integer(MatchView.countdown_seconds(match))
  end

  defp draw_offline_countdown?(_match, _seconds_left), do: false

  @impl true
  def render(%{match: nil} = assigns), do: ~H"<.match_pending state={@match_state} />"

  def render(%{match: %MatchView{status: status}} = assigns)
      when status in [:finished, :game_over] do
    ~H"""
    <div id="match-sounds" phx-hook="MatchSounds" hidden aria-hidden="true"></div>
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
    <.match_results
      match={@match}
      viewer_id={Scope.actor_id(@current_scope)}
      current_player={@current_player}
      celebrate?={@fresh_finish? and is_nil(@word_completion) and is_nil(@word_unsolved)}
    />
    <.word_complete_stage :if={@word_completion} completion={@word_completion} />
    <.word_unsolved_stage :if={@word_unsolved} unsolved={@word_unsolved} />
    <.all_out_stage :if={@all_out?} match={@match} />
    """
  end

  def render(assigns) do
    ~H"""
    <div id="match-sounds" phx-hook="MatchSounds" hidden aria-hidden="true"></div>
    <p id="match-word-complete-status" role="status" class="sr-only">
      <%= if @word_completion do %>
        {gettext("Word complete! %{name} guessed %{letter} and scored %{points} points.",
          name: @word_completion.closer_username,
          letter: @word_completion.letter,
          points: @word_completion.total_points
        )}
        {tries_restored_announcement(viewer_tries_restored(@word_completion, @current_scope))}
      <% end %>
    </p>
    <p id="match-elimination-status" role="status" class="sr-only">
      {@elimination_announcement}
    </p>
    <%= if @show_draw? do %>
      <main class="flex flex-1 flex-col items-center justify-center gap-4 px-4 py-6 sm:px-6">
        <div
          :if={draw_offline_countdown?(@match, @turn_seconds_left)}
          id="match-draw-offline-countdown"
          class="flex w-full min-w-0 max-w-lg flex-col items-center gap-3"
        >
          <.turn_timer
            id="match-turn-timer"
            seconds_left={@turn_seconds_left}
            limit={MatchView.countdown_seconds(@match)}
          />
          <.offline_turn_notice
            id="match-offline-turn-notice"
            match={@match}
            seconds_left={@turn_seconds_left}
          />
        </div>
        <.turn_order_draw match={@match} viewer_id={Scope.actor_id(@current_scope)} />
      </main>
    <% else %>
      <.match_header match={@match} current_player={@current_player} match_menu={@match_menu} />

      <div id="match-stage" class="flex min-h-0 flex-1 flex-col lg:flex-row">
        <aside
          aria-label={gettext("Players")}
          class="flex shrink-0 flex-col gap-3 px-3 pt-4 pb-2 sm:px-4 lg:w-72 lg:border-r-2 lg:border-line lg:px-6 lg:py-6 xl:w-68 xl:px-4"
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
              is_viewer?={player.id == Scope.actor_id(@current_scope)}
              playing?={@match.status == :playing}
              offline?={player.offline?}
            />
          </ol>
          <p id="match-players-order-rule" class="mt-auto hidden text-sm text-ink-subtle lg:block">
            {gettext("The order rotates each word: whoever comes next in order opens the next one.")}
          </p>
        </aside>

        <main
          id="match-stage-card"
          class="flex min-h-0 min-w-0 flex-1 flex-col items-center gap-3 px-3 py-3 sm:gap-6 sm:px-6 sm:py-6 lg:justify-center lg:gap-6 lg:px-6 lg:py-8"
        >
          <.turn_banner
            match={@match}
            seconds_left={@turn_seconds_left}
            announce_warning={@countdown_ticked?}
          />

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
            <.word_frame
              id="match-word"
              category={@match.current_word_clue.category}
              hint={@match.current_word_clue.hint}
              class={word_frame_width(@match.current_word_letters)}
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
            </.word_frame>
            <.status_toast
              :if={@match_notice}
              id="match-give-up-notice"
              tone="warning"
              class="max-w-full wrap-break-word text-center"
            >
              {@match_notice}
            </.status_toast>
            <.status_toast
              :if={@turn_timeout_notice}
              id="match-turn-timeout-notice"
              tone="warning"
              class="max-w-full wrap-anywhere text-center"
            >
              {@turn_timeout_notice}
            </.status_toast>
            <.offline_turn_notice
              id="match-offline-turn-notice"
              match={@match}
              seconds_left={@turn_seconds_left}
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
            waiting={not @match.your_turn? or @match.viewer_status != :alive}
            wait_message={keyboard_wait_message(@match, @last_word?)}
            phone_wait_message={keyboard_phone_wait_message(@match)}
            desktop_note={keyboard_desktop_note(@match, @last_word?)}
            shortcuts={@shortcuts?}
            on_toggle_shortcuts={if(@match.viewer_status == :alive, do: "toggle_shortcuts")}
            class="w-full max-w-3xl shrink-0"
          />
        </main>

        <.move_log moves={@streams.moves} />
      </div>

      <.word_complete_stage
        :if={@word_completion}
        completion={@word_completion}
        tries_restored={viewer_tries_restored(@word_completion, @current_scope)}
      />
      <.word_unsolved_stage :if={@word_unsolved} unsolved={@word_unsolved} />
      <.eliminated_stage
        :if={@elimination}
        match={@match}
        elimination={@elimination}
        viewer_id={Scope.actor_id(@current_scope)}
        last_word?={@last_word?}
      />
      <.all_out_stage :if={@all_out?} match={@match} />
      <.match_menu_sheet :if={@match_menu == :list} can_give_up?={can_give_up?(@match)} />
      <.give_up_confirm_sheet
        :if={@match_menu == :confirm}
        score={@match.viewer_score || 0}
      />
    <% end %>
    """
  end

  attr :state, :atom, required: true, values: [:loading, :failed]

  defp match_pending(%{state: :loading} = assigns) do
    ~H"""
    <main
      id="match-loading"
      aria-busy="true"
      class="flex flex-1 flex-col items-center justify-center gap-6 px-4 py-6 sm:px-6"
    >
      <div class="flex w-full max-w-md flex-col items-center gap-4 motion-safe:animate-pulse">
        <div class="h-8 w-56 rounded-md bg-sunken" />
        <div class="flex gap-2">
          <div :for={idx <- 1..6} :key={idx} class="size-10 rounded-sm bg-sunken" />
        </div>
        <div class="h-4 w-40 rounded-sm bg-sunken" />
      </div>
      <p role="status" class="text-sm text-ink-subtle">{gettext("Loading the match…")}</p>
    </main>
    """
  end

  defp match_pending(%{state: :failed} = assigns) do
    ~H"""
    <main
      id="match-load-failed"
      class="flex flex-1 items-center justify-center px-4 py-6 sm:px-6"
    >
      <.empty_state icon="hero-clock" title={gettext("The room is not answering")} class="max-w-md">
        {gettext("Your seat is safe. Try again in a moment.")}
        <:action>
          <div class="flex flex-wrap justify-center gap-3">
            <.button id="match-retry" type="button" phx-click="retry_match">
              {gettext("Try again")}
            </.button>
            <.button id="match-load-back" navigate={~p"/"} variant="secondary">
              {gettext("Back to rooms")}
            </.button>
          </div>
        </:action>
      </.empty_state>
    </main>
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

      <div class="flex shrink-0 items-center gap-1 md:order-last lg:gap-2">
        <.button
          id="match-menu-button"
          type="button"
          variant="adaptive"
          class="order-last lg:order-first"
          phx-click="open_match_menu"
          aria-label={gettext("Match menu")}
          aria-haspopup="dialog"
          aria-expanded={to_string(not is_nil(@match_menu))}
        >
          <.icon name="hero-ellipsis-vertical" class="size-5 lg:hidden" />
          <span class="hidden lg:inline">{gettext("Match menu")}</span>
        </.button>
        <Layouts.theme_toggle />
        <div :if={@current_player} class="hidden lg:block">
          <Layouts.player_account_menu current_player={@current_player} />
        </div>
      </div>
    </header>
    """
  end

  # D5: a single word of up to 8 letters gets a narrow frame on desktop, so the frame hugs it.
  defp word_frame_width(letters) do
    case Enum.split_with(letters, &(&1 == {:found, " "})) do
      {[], word} when length(word) <= 8 -> "lg:max-w-md"
      _phrase_or_long_word -> "lg:max-w-3xl"
    end
  end

  defp player_grid_class(count) when count <= 2, do: "grid-cols-2"
  defp player_grid_class(3), do: "grid-cols-2 min-[420px]:grid-cols-3"
  defp player_grid_class(_count), do: "grid-cols-2 min-[420px]:grid-cols-3 sm:grid-cols-4"

  defp keyboard_phone_wait_message(%MatchView{viewer_status: :out_for_word}),
    do: gettext("Out for this word")

  defp keyboard_phone_wait_message(%MatchView{viewer_status: :dead}),
    do: gettext("You are out")

  defp keyboard_phone_wait_message(_match), do: gettext("Wait for your turn")

  defp keyboard_wait_message(
         %MatchView{viewer_status: :out_for_word, current_player_username: name},
         true
       ) do
    if is_binary(name),
      do:
        gettext("Out for this word. Watch %{name} live until the end of the match.", name: name),
      else: gettext("Out for this word. It was the last word.")
  end

  defp keyboard_wait_message(match, _last_word?), do: keyboard_wait_message(match)

  defp keyboard_wait_message(%MatchView{
         viewer_status: :out_for_word,
         current_player_username: name
       })
       when is_binary(name) do
    gettext("Out for this word. You return on the next word while watching %{name} live.",
      name: name
    )
  end

  defp keyboard_wait_message(%MatchView{viewer_status: :out_for_word}) do
    gettext("Out for this word. You return on the next word with a new rope.")
  end

  defp keyboard_wait_message(%MatchView{viewer_status: :dead, current_player_username: name})
       when is_binary(name) do
    gettext("You are out. You are watching %{name}'s letters live.", name: name)
  end

  defp keyboard_wait_message(%MatchView{viewer_status: :dead}) do
    gettext("You are out for the rest of the match.")
  end

  defp keyboard_wait_message(%MatchView{current_player_username: name})
       when is_binary(name) do
    gettext("Wait for your turn. %{name}'s letters appear here live.", name: name)
  end

  defp keyboard_wait_message(_match), do: gettext("Wait for your turn")

  defp keyboard_desktop_note(%MatchView{your_turn?: true}, _last_word?),
    do:
      gettext("Click a letter or type on your keyboard. Accents and Ç count as the base letter.")

  defp keyboard_desktop_note(match, last_word?), do: keyboard_wait_message(match, last_word?)
end
