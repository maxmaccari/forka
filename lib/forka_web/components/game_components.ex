defmodule ForkaWeb.GameComponents do
  @moduledoc """
  Stateless, pure presentation components for Forka's game pieces and keyboard.

  Includes `<.rope>`, `<.word_tiles>`, `<.letter_key>`, and `<.keyboard>`.
  """
  use Phoenix.Component
  use Gettext, backend: ForkaWeb.Gettext
  use ForkaWeb, :verified_routes

  import ForkaWeb.CoreComponents

  alias Forka.Games.MatchView
  alias Forka.WordText
  alias ForkaWeb.Layouts
  alias Phoenix.LiveView.JS

  @alphabet WordText.supported_letters()
  @neck_half_heights {0.0, 1.0, 1.8, 2.6, 3.4, 4.2, 5.0}

  @doc """
  Renders the Forka twisted rope SVG that wears out over 6 tries and snaps at 0.
  """
  attr :id, :string, default: nil
  attr :tries, :integer, required: true
  attr :size, :atom, default: :md, values: [:lg, :md, :sm]
  attr :label, :boolean, default: true
  attr :on_dark, :boolean, default: false
  attr :class, :string, default: nil

  def rope(assigns) do
    t = assigns.tries |> max(0) |> min(6)
    {svg_w, svg_h} = rope_dimensions(assigns.size)
    neck_h = elem(@neck_half_heights, t)

    aria_label =
      if t == 0 do
        "Corda rompida: sem tentativas"
      else
        "Corda: #{t} de 6 tentativas"
      end

    assigns =
      assigns
      |> assign(:t, t)
      |> assign(:state, rope_state(t))
      |> assign(:svg_w, svg_w)
      |> assign(:svg_h, svg_h)
      |> assign(:aria_label, aria_label)
      |> assign(:body_path, rope_body_path(neck_h))
      |> assign(:twists, rope_twists(t))
      |> assign(:frays, rope_frays(t, neck_h))

    ~H"""
    <span
      id={@id}
      role="img"
      aria-label={@aria_label}
      phx-hook={@id && "RopeFeedback"}
      data-tries={@t}
      data-state={@state}
      class={["inline-flex items-center gap-2 leading-none align-middle", @class]}
    >
      <svg
        viewBox="0 0 120 24"
        width={@svg_w}
        height={@svg_h}
        class="block shrink-0 overflow-visible"
        aria-hidden="true"
      >
        <%= if @t > 0 do %>
          <path
            d={@body_path}
            class="fill-rope stroke-rope-edge"
            stroke-width="1.1"
            stroke-linejoin="round"
          />
          <g class="stroke-rope-twist" stroke-width="1.2" stroke-linecap="round">
            <line
              :for={x <- @twists}
              :key={x}
              x1={x}
              y1="16.2"
              x2={fmt_coord(x + 3.6)}
              y2="7.8"
            />
          </g>
          <g class="stroke-rope-edge" fill="none" stroke-width="0.9" stroke-linecap="round">
            <path
              :for={{d, idx} <- Enum.with_index(@frays)}
              :key={idx}
              d={d}
              class="forka-rope-fray"
            />
          </g>
        <% else %>
          <g class="forka-rope-snap-l">
            <path
              d={snap_left_body()}
              class="fill-rope stroke-rope-edge"
              stroke-width="1.1"
              stroke-linejoin="round"
            />
            <g class="stroke-rope-twist" stroke-width="1.2" stroke-linecap="round">
              <line
                :for={x <- snap_left_twists()}
                :key={x}
                x1={x}
                y1="16.2"
                x2={fmt_coord(x + 3.6)}
                y2="7.8"
              />
            </g>
            <path
              d={snap_left_fibers()}
              class="stroke-rope-edge"
              fill="none"
              stroke-width="0.9"
              stroke-linecap="round"
            />
          </g>
          <g class="forka-rope-snap-r">
            <path
              d={snap_right_body()}
              class="fill-rope stroke-rope-edge"
              stroke-width="1.1"
              stroke-linejoin="round"
            />
            <g class="stroke-rope-twist" stroke-width="1.2" stroke-linecap="round">
              <line
                :for={x <- snap_right_twists()}
                :key={x}
                x1={x}
                y1="16.2"
                x2={fmt_coord(x + 3.6)}
                y2="7.8"
              />
            </g>
            <path
              d={snap_right_fibers()}
              class="stroke-rope-edge"
              fill="none"
              stroke-width="0.9"
              stroke-linecap="round"
            />
          </g>
        <% end %>
      </svg>

      <span
        :if={@label}
        class={[
          "font-sans font-extrabold tabular-nums whitespace-nowrap",
          rope_label_size(@size),
          rope_label_color(@t, @on_dark)
        ]}
      >
        {rope_label_text(@t, @size)}
      </span>
    </span>
    """
  end

  defp rope_dimensions(:lg), do: {240, 48}
  defp rope_dimensions(:md), do: {132, 26}
  defp rope_dimensions(:sm), do: {52, 13}

  defp rope_state(6), do: "intact"
  defp rope_state(1), do: "critical"
  defp rope_state(0), do: "snapped"
  defp rope_state(_t), do: "frayed"

  defp rope_body_path(h) do
    top = fmt_coord(12 - h)
    bot = fmt_coord(12 + h)

    "M8 7 H50 C56 7 56 #{top} 60 #{top} C64 #{top} 64 7 70 7 H112 A5 5 0 0 1 112 17 H70 C64 17 64 #{bot} 60 #{bot} C56 #{bot} 56 17 50 17 H8 A5 5 0 0 1 8 7 Z"
  end

  defp rope_twists(6), do: Enum.to_list(10..108//5)
  defp rope_twists(t) when t > 0, do: for(x <- 10..108//5, x <= 46 or x >= 70, do: x)
  defp rope_twists(_t), do: []

  defp rope_frays(t, _h) when t <= 0 or t >= 6, do: []

  defp rope_frays(t, h) do
    count = (6 - t) * 2

    for i <- 0..(count - 1) do
      side = if rem(i, 2) == 1, do: 1, else: -1
      x = 53 + i * 14 / count
      y0 = 12 + side * h
      len = 2.6 + rem(i, 3) * 1.1 + (6 - t) * 0.25
      dx = if rem(i, 4) < 2, do: -1.6, else: 1.6

      "M#{fmt_fixed(x)} #{fmt_fixed(y0)} q #{fmt_fixed(dx / 2)} #{fmt_fixed(side * len * 0.6)} #{fmt_fixed(dx)} #{fmt_fixed(side * len)}"
    end
  end

  defp fmt_coord(val) do
    rounded = Float.round(val * 1.0, 1)

    if rounded == trunc(rounded) * 1.0 do
      Integer.to_string(trunc(rounded))
    else
      :erlang.float_to_binary(rounded, decimals: 1)
    end
  end

  defp fmt_fixed(val), do: :erlang.float_to_binary(val * 1.0, decimals: 1)

  defp snap_left_body do
    "M8 7 H54 L56.5 8.8 L54.5 10.4 L57 12 L54.5 13.6 L56.5 15.2 L54 17 H8 A5 5 0 0 1 8 7 Z"
  end

  defp snap_right_body do
    "M66 7 L63.5 8.8 L65.5 10.4 L63 12 L65.5 13.6 L63.5 15.2 L66 17 H112 A5 5 0 0 0 112 7 Z"
  end

  defp snap_left_twists, do: Enum.to_list(10..48//5)
  defp snap_right_twists, do: Enum.to_list(70..108//5)

  defp snap_left_fibers do
    "M56 9 L59.5 6.5 M57 12 L61 12.6 M56 15 L59 18 M55 10.5 L58 9.5"
  end

  defp snap_right_fibers do
    "M64 9 L60.5 6.5 M63 12 L59 11.4 M64 15 L61 18 M65 13.5 L62 14.5"
  end

  defp rope_label_size(:lg), do: "text-lg"
  defp rope_label_size(:md), do: "text-sm"
  defp rope_label_size(:sm), do: "text-xs"

  defp rope_label_color(_t, true), do: "text-hero-ink"
  defp rope_label_color(t, false) when t <= 1, do: "text-danger-ink"
  defp rope_label_color(_t, false), do: "text-ink-muted"

  defp rope_label_text(0, _size), do: "rompida"
  defp rope_label_text(t, :sm), do: "#{t}/6"
  defp rope_label_text(t, _size), do: "#{t} de 6"

  @doc """
  Renders masked word tiles grouped by words so wrapping never splits a word.
  """
  attr :letters, :list, required: true
  attr :id, :string, default: nil
  attr :last_letter, :string, default: nil
  attr :completed, :boolean, default: false
  attr :size, :atom, default: :auto, values: [:auto, :lg, :md, :sm, :xs]
  attr :wrap, :boolean, default: false
  attr :on_dark, :boolean, default: false
  attr :split_eight, :boolean, default: false
  attr :class, :string, default: nil

  def word_tiles(assigns) do
    words = split_word_groups(assigns.letters)
    resolved_size = resolve_tile_size(assigns.size, words)
    folded_last = fold_ascii(assigns.last_letter)

    assigns =
      assigns
      |> assign(:words, words)
      |> assign(:resolved_size, resolved_size)
      |> assign(:folded_last, folded_last)
      |> assign(:spoken_text, build_spoken_text(words))

    ~H"""
    <div id={@id} data-word-count={length(@words)} class={["@container w-full", @class]}>
      <p class="sr-only" aria-live="polite" aria-atomic="true">Palavra: {@spoken_text}</p>
      <div
        aria-hidden="true"
        class={[
          "flex flex-wrap items-center justify-center",
          if(@wrap, do: "gap-x-6 gap-y-4", else: "gap-3")
        ]}
      >
        <div
          :for={word <- @words}
          data-word-group=""
          class={word_group_classes(@wrap, bp_len(word, @resolved_size, @split_eight), @on_dark)}
        >
          <div
            :for={
              {row, row_idx} <-
                Enum.with_index(
                  chunk_word_rows(word, @wrap, bp_len(word, @resolved_size, @split_eight))
                )
            }
            data-word-row=""
            class={word_row_classes(@wrap, bp_len(word, @resolved_size, @split_eight))}
          >
            <.word_continuation_mark
              :if={@wrap and row_idx > 0}
              len={bp_len(word, @resolved_size, @split_eight)}
              on_dark={@on_dark}
            />
            <span
              :for={cell <- row}
              class={[
                "inline-flex shrink-0 items-center justify-center font-display font-bold uppercase select-none",
                tile_size_class(@resolved_size),
                tile_state_class(cell, @folded_last, @completed)
              ]}
            >
              {tile_char(cell)}
            </span>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Frames the masked word with its clue. Above 360px the word sits in a fieldset whose
  legend is the category (design C). At 360px and below the frame drops away and the
  category is an accent pill above the word (design A). A long category truncates, and
  the legend keeps the full text for assistive technology.
  The hint, when the word has one, sits under the tiles with a spoken "Dica:" label. Its
  polite live region is always rendered, so a screen reader hears each new word's hint
  once; guesses don't change it, and a word without a hint stays silent.
  """
  attr :id, :string, required: true
  attr :category, :string, default: nil
  attr :hint, :string, default: nil
  attr :class, :any, default: nil, doc: "layout only (width)"
  slot :inner_block, required: true, doc: "the letter count and the word tiles"

  def word_frame(assigns) do
    ~H"""
    <fieldset
      id={@id}
      class={[
        "w-full min-w-0 rounded-md border-2 border-line-strong bg-surface px-1 pt-3 pb-4",
        "max-xs:border-0 max-xs:bg-transparent max-xs:p-0 lg:pt-4 lg:pb-6",
        @class
      ]}
    >
      <legend
        :if={@category}
        id={"#{@id}-category"}
        title={@category}
        class="ml-1 max-w-full truncate px-2 text-xs font-extrabold uppercase tracking-wider text-ink-muted max-xs:sr-only lg:text-sm"
      >
        {@category}
      </legend>
      <div class="flex min-w-0 flex-col items-center">
        <div class="flex w-full min-w-0 flex-col items-center gap-3">
          <div
            :if={@category}
            id={"#{@id}-category-pill"}
            aria-hidden="true"
            title={@category}
            class="flex min-w-0 max-w-full justify-center xs:hidden"
          >
            <.badge tone="accent" class="max-w-full [&>span]:min-w-0 [&>span]:truncate">
              {@category}
            </.badge>
          </div>
          {render_slot(@inner_block)}
        </div>
        <div
          id={"#{@id}-hint-live"}
          aria-live="polite"
          aria-atomic="true"
          class="flex w-full min-w-0 justify-center"
        >
          <p
            :if={@hint}
            id={"#{@id}-hint"}
            class="flex min-w-0 max-w-prose items-start justify-center gap-2 pt-3 text-center text-sm italic text-ink-subtle"
          >
            <span aria-hidden="true" class="flex h-5 shrink-0 items-center">
              <.icon name="hero-light-bulb-micro" class="size-4" />
            </span>
            <span class="min-w-0 text-pretty wrap-break-word">
              <span class="sr-only">{gettext("Hint:")}</span> {@hint}
            </span>
          </p>
        </div>
      </div>
    </fieldset>
    """
  end

  attr :len, :integer, required: true
  attr :on_dark, :boolean, default: false

  defp word_continuation_mark(assigns) do
    {_group_bp, _row_bp, mark_bp} = word_breakpoint_classes(assigns.len)
    assigns = assign(assigns, :mark_bp, mark_bp)

    ~H"""
    <svg
      data-word-continuation=""
      aria-hidden="true"
      viewBox="0 0 16 16"
      width="14"
      height="14"
      fill="none"
      class={["shrink-0", if(@on_dark, do: "text-hero-muted", else: "text-ink-subtle"), @mark_bp]}
    >
      <path
        d="M3 3v6h9m-2.5-2.5L12 9l-2.5 2.5"
        stroke="currentColor"
        stroke-width="2"
        stroke-linecap="round"
        stroke-linejoin="round"
      />
    </svg>
    """
  end

  defp word_group_classes(false, _len, _on_dark),
    do: "flex max-w-full flex-nowrap gap-1 overflow-x-auto pb-1"

  defp word_group_classes(true, len, on_dark) do
    {group_bp, _row_bp, _mark_bp} = word_breakpoint_classes(len)

    [
      "flex max-w-full flex-col items-center gap-2 rounded-md px-1 py-2 ring-1 ring-inset sm:px-2",
      if(on_dark,
        do: "bg-hero-2/70 ring-hero-muted/30",
        else: "bg-surface/70 ring-line"
      ),
      group_bp
    ]
  end

  defp word_row_classes(false, _len),
    do: "flex max-w-full items-center justify-center gap-1 flex-nowrap"

  defp word_row_classes(true, len) do
    {_group_bp, row_bp, _mark_bp} = word_breakpoint_classes(len)
    ["flex max-w-full items-center justify-center gap-1 flex-wrap", row_bp]
  end

  defp word_breakpoint_classes(8) do
    {"@word-8:flex-row @word-8:flex-wrap @word-8:justify-center @word-8:gap-1",
     "@word-8:contents", "@word-8:hidden"}
  end

  defp word_breakpoint_classes(9) do
    {"@word-9:flex-row @word-9:flex-wrap @word-9:justify-center @word-9:gap-1",
     "@word-9:contents", "@word-9:hidden"}
  end

  defp word_breakpoint_classes(10) do
    {"@word-10:flex-row @word-10:flex-wrap @word-10:justify-center @word-10:gap-1",
     "@word-10:contents", "@word-10:hidden"}
  end

  defp word_breakpoint_classes(len) when len <= 12 do
    {"@lg:flex-row @lg:flex-wrap @lg:justify-center @lg:gap-1", "@lg:contents", "@lg:hidden"}
  end

  defp word_breakpoint_classes(len) when len <= 14 do
    {"@xl:flex-row @xl:flex-wrap @xl:justify-center @xl:gap-1", "@xl:contents", "@xl:hidden"}
  end

  defp word_breakpoint_classes(len) when len <= 16 do
    {"@word-16:flex-row @word-16:flex-wrap @word-16:justify-center @word-16:gap-1",
     "@word-16:contents", "@word-16:hidden"}
  end

  defp word_breakpoint_classes(len) when len <= 18 do
    {"@word-18:flex-row @word-18:flex-wrap @word-18:justify-center @word-18:gap-1",
     "@word-18:contents", "@word-18:hidden"}
  end

  defp word_breakpoint_classes(_len) do
    {"@4xl:flex-row @4xl:flex-wrap @4xl:justify-center @4xl:gap-1", "@4xl:contents",
     "@4xl:hidden"}
  end

  defp split_word_groups(letters) do
    letters
    |> Enum.chunk_by(&(&1 == {:found, " "}))
    |> Enum.reject(&match?([{:found, " "} | _], &1))
  end

  # At :xs, 9–11 fit at 320 px; at :sm or without split_eight, 8 stays one row.
  defp bp_len(word, :xs, _split_eight) when length(word) <= 11, do: 1
  defp bp_len(word, :sm, _split_eight) when length(word) <= 8, do: 1
  defp bp_len(word, _size, false) when length(word) == 8, do: 1
  defp bp_len(word, _size, _split_eight), do: length(word)

  defp chunk_word_rows(word, false, _len), do: [word]
  defp chunk_word_rows(word, true, len) when len <= 7, do: [word]

  defp chunk_word_rows(word, true, len) when len <= 11,
    do: Enum.chunk_every(word, div(len + 1, 2))

  defp chunk_word_rows(word, true, len) do
    row_count = div(len + 9, 10)
    chunk_size = div(len + row_count - 1, row_count)
    Enum.chunk_every(word, chunk_size)
  end

  defp resolve_tile_size(:auto, []), do: :md

  defp resolve_tile_size(:auto, words) do
    max_len = words |> Enum.map(&length/1) |> Enum.max()

    cond do
      max_len <= 8 -> :md
      max_len <= 10 -> :sm
      true -> :xs
    end
  end

  defp resolve_tile_size(size, _words), do: size

  defp tile_size_class(:lg), do: "w-12 h-14 text-3xl rounded-md"
  defp tile_size_class(:md), do: "w-8 h-10 text-xl rounded-sm lg:w-11 lg:h-14 lg:text-3xl"
  defp tile_size_class(:sm), do: "w-7 h-9 text-lg rounded-sm lg:w-10 lg:h-12 lg:text-2xl"

  defp tile_size_class(:xs),
    do: "w-5 h-8 text-sm rounded-sm sm:w-6 sm:h-8 sm:text-base lg:w-9 lg:h-12 lg:text-2xl"

  defp tile_state_class(_cell, _folded_last, true) do
    "bg-success-300 text-success-900 shadow-lip-success"
  end

  defp tile_state_class(:hidden, _folded_last, false) do
    "bg-sunken shadow-lip-tile ring-2 ring-inset ring-line"
  end

  defp tile_state_class({:found, ch}, folded_last, false) do
    if folded_last != nil and fold_ascii(ch) == folded_last do
      "bg-accent text-on-player shadow-lip-accent forka-pop"
    else
      "bg-tile text-ink shadow-lip-tile ring-2 ring-inset ring-line"
    end
  end

  defp tile_char(:hidden), do: ""
  defp tile_char({:found, ch}), do: String.upcase(ch)

  defp fold_ascii(nil), do: nil
  defp fold_ascii(""), do: nil

  defp fold_ascii(str) do
    str
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.upcase()
  end

  defp build_spoken_text(words) do
    Enum.map_join(words, ", espaço, ", fn word ->
      Enum.map_join(word, ", ", fn
        :hidden -> "oculta"
        {:found, ch} -> String.upcase(ch)
      end)
    end)
  end

  @doc """
  Renders a single A–Z letter key button.
  """
  attr :letter, :string, required: true
  attr :state, :atom, default: :free, values: [:free, :correct, :wrong]
  attr :waiting, :boolean, default: false
  attr :size, :atom, default: :md, values: [:md, :lg]
  attr :class, :string, default: nil

  attr :rest, :global,
    include: ~w(disabled phx-click phx-value-letter phx-value-word aria-describedby)

  def letter_key(assigns) do
    upcase = String.upcase(assigns.letter)
    is_disabled = assigns.state != :free or assigns.waiting or assigns.rest[:disabled] == true

    aria_label = key_aria_label(assigns.state, upcase)

    assigns =
      assigns
      |> assign(:upcase, upcase)
      |> assign(:is_disabled, is_disabled)
      |> assign(:aria_label, aria_label)

    ~H"""
    <button
      type="button"
      data-letter={@upcase}
      disabled={@is_disabled}
      aria-label={@aria_label}
      class={[
        "inline-flex items-center justify-center rounded-sm font-display font-semibold transition select-none",
        key_size_class(@size),
        key_state_class(@state, @waiting),
        @class
      ]}
      {@rest}
    >
      {@upcase}
    </button>
    """
  end

  defp key_aria_label(:free, upcase), do: upcase
  defp key_aria_label(:correct, upcase), do: gettext("%{letter}, correct", letter: upcase)
  defp key_aria_label(:wrong, upcase), do: gettext("%{letter}, wrong", letter: upcase)

  defp key_size_class(:md), do: "min-h-12 text-lg"
  defp key_size_class(:lg), do: "h-14 text-lg"

  defp key_state_class(:correct, _waiting) do
    "bg-success-soft text-success-ink ring-2 ring-inset ring-success-ink cursor-default"
  end

  defp key_state_class(:wrong, _waiting) do
    "bg-sunken text-ink-subtle line-through decoration-2 cursor-default"
  end

  defp key_state_class(:free, true) do
    "bg-sunken text-ink-subtle ring-1 ring-inset ring-line cursor-not-allowed"
  end

  defp key_state_class(:free, false) do
    "bg-surface text-ink shadow-lip-tile ring-1 ring-inset ring-line hover:bg-canvas active:translate-y-0.5 active:shadow-none"
  end

  @doc """
  Renders the responsive A–Z 26-key game keyboard with physical keyboard hook.
  """
  attr :id, :string, required: true
  attr :guesses, :any, default: []
  attr :disabled, :boolean, default: false
  attr :waiting, :boolean, default: false
  attr :wait_message, :string, default: nil
  attr :phone_wait_message, :string, default: nil
  attr :desktop_note, :string, default: nil
  attr :on_guess, :string, default: "guess_letter"

  attr :word_number, :integer,
    default: nil,
    doc: "number of the word on screen; each key sends it as phx-value-word"

  attr :shortcuts, :boolean, default: true, doc: "whether typing a letter guesses it (WCAG 2.1.4)"
  attr :on_toggle_shortcuts, :string, default: nil, doc: "event that turns the shortcut on or off"
  attr :size, :atom, default: :md, values: [:md, :lg]
  attr :class, :string, default: nil

  def keyboard(assigns) do
    state_map = normalize_guesses(assigns.guesses)
    is_waiting = assigns.waiting or assigns.disabled
    wait_note_id = "#{assigns.id}-wait-note"

    assigns =
      assigns
      |> assign(:alphabet, @alphabet)
      |> assign(:state_map, state_map)
      |> assign(:is_waiting, is_waiting)
      |> assign(:wait_note_id, wait_note_id)
      |> assign(:sr_wait_text, assigns.wait_message || gettext("Wait for your turn"))
      |> assign(:phone_wait_text, assigns.phone_wait_message || gettext("Wait for your turn"))

    ~H"""
    <section
      id={@id}
      aria-label={gettext("Letters")}
      phx-hook="GameKeyboard"
      data-disabled={to_string(@is_waiting)}
      data-shortcuts={if(@shortcuts, do: "on", else: "off")}
      class={["@container flex flex-col", @class]}
    >
      <p :if={@is_waiting} id={@wait_note_id} aria-live="polite" class="sr-only">
        {@sr_wait_text}
      </p>
      <div class="grid grid-cols-6 gap-1 @kb-7:grid-cols-7 @kb-13:grid-cols-13 @kb-13:gap-2">
        <.letter_key
          :for={letter <- @alphabet}
          :key={letter}
          letter={letter}
          state={Map.get(@state_map, letter, :free)}
          waiting={@is_waiting}
          size={@size}
          aria-describedby={
            key_described_by(Map.get(@state_map, letter, :free), @is_waiting, @wait_note_id)
          }
          phx-click={@on_guess}
          phx-value-letter={letter}
          phx-value-word={@word_number}
        />
        <p
          :if={@is_waiting}
          data-keyboard-phone-wait=""
          aria-hidden="true"
          class="col-span-4 flex items-center justify-center text-center text-xs font-extrabold leading-tight text-ink-muted @kb-7:col-span-2 @kb-13:hidden"
        >
          {@phone_wait_text}
        </p>
      </div>
      <p
        :if={@desktop_note}
        data-keyboard-desktop-note=""
        aria-hidden={if(@is_waiting, do: "true")}
        class="hidden pt-3 text-center text-sm text-ink-subtle @kb-13:block"
      >
        {@desktop_note}
      </p>
      <div
        :if={@on_toggle_shortcuts}
        class="order-first flex justify-center pb-2 @kb-13:order-none @kb-13:pt-2 @kb-13:pb-0"
      >
        <button
          type="button"
          id={"#{@id}-shortcuts-toggle"}
          phx-click={@on_toggle_shortcuts}
          aria-pressed={to_string(@shortcuts)}
          class="min-h-11 rounded-md px-3 text-center text-sm font-semibold text-brand-ink underline decoration-2 underline-offset-4 hover:text-ink"
        >
          {if @shortcuts,
            do: gettext("Typing shortcut: on. Turn off"),
            else: gettext("Typing shortcut: off. Turn on")}
        </button>
      </div>
    </section>
    """
  end

  defp key_described_by(:free, true, wait_note_id), do: wait_note_id
  defp key_described_by(_state, _waiting, _wait_note_id), do: nil

  defp normalize_guesses(guesses) when is_map(guesses) do
    Map.new(guesses, fn {k, v} -> {String.upcase(to_string(k)), v} end)
  end

  defp normalize_guesses(guesses) when is_list(guesses) do
    Map.new(guesses, fn guess ->
      state = if guess.correct?, do: :correct, else: :wrong
      {String.upcase(to_string(guess.letter)), state}
    end)
  end

  @doc "Renders the one-time turn-order draw stage (Sorteio.dc.html) with CSS-only stagger."
  attr :match, Forka.Games.MatchView, required: true
  attr :viewer_id, :string, required: true

  def turn_order_draw(assigns) do
    ~H"""
    <section
      id="match-draw-stage"
      aria-labelledby="match-draw-heading"
      class="mx-auto flex w-full min-w-0 max-w-lg flex-col gap-8 rounded-xl bg-hero px-6 py-8 text-hero-ink shadow-4 dark:shadow-none sm:p-12"
    >
      <div class="flex flex-col items-center gap-3 text-center">
        <svg width="72" height="72" viewBox="0 0 72 72" aria-hidden="true" class="shrink-0">
          <g transform="rotate(-8 36 36)">
            <rect
              x="10"
              y="10"
              width="52"
              height="52"
              rx="14"
              class="fill-brand stroke-brand-lip"
              stroke-width="3"
            />
            <circle cx="26" cy="26" r="5" class="fill-on-brand" />
            <circle cx="36" cy="36" r="5" class="fill-on-brand" />
            <circle cx="46" cy="46" r="5" class="fill-on-brand" />
          </g>
        </svg>
        <h1
          id="match-draw-heading"
          class="font-display text-3xl font-bold leading-tight text-hero-ink sm:text-4xl"
        >
          {gettext("Drawing turn order")}
        </h1>
        <p id="match-draw-subtitle" class="max-w-prose text-base text-hero-muted">
          {gettext("The order rotates each word: whoever comes next in order opens the next one.")}
        </p>
      </div>

      <ol id="match-draw-order" aria-live="polite" class="flex flex-col gap-3">
        <li
          :for={{player, idx} <- Enum.with_index(@match.players, 1)}
          :key={player.id}
          id={"match-draw-slot-#{idx}"}
          data-draw-position={idx}
          class={[
            "forka-draw-rise flex items-center gap-3 rounded-lg border-b-4 border-hero bg-hero-2 px-4 py-3 sm:gap-4",
            draw_stagger_class(idx)
          ]}
        >
          <span class="grid size-11 shrink-0 place-items-center rounded-md bg-accent font-display text-xl font-bold text-on-player shadow-lip-accent tabular-nums">
            <span class="sr-only">{gettext("Position")} </span>{idx}º
          </span>
          <.avatar name={player.username} player_index={idx} size="md" />
          <div class="flex min-w-0 flex-1 flex-col">
            <span class="font-display [overflow-wrap:anywhere] text-xl font-bold leading-tight text-hero-ink">
              {player.username}
            </span>
            <span
              :if={idx == 1}
              id="match-draw-first-opener"
              class="text-xs font-extrabold leading-tight text-accent"
            >
              {gettext("opens word 1")}
            </span>
          </div>
          <span :if={player.id == @viewer_id} class="shrink-0 text-sm font-bold text-hero-muted">
            {gettext("you")}
          </span>
        </li>
      </ol>

      <div class="flex flex-col gap-3">
        <.button
          id="draw-continue-button"
          type="button"
          variant="primary"
          size="lg"
          full
          phx-click="dismiss_draw"
        >
          {gettext("Let's play!")}
        </.button>
        <p id="match-draw-summary" class="text-center text-sm text-hero-muted">
          {Enum.join(
            [
              ngettext("%{count} player", "%{count} players", @match.player_count),
              ngettext("%{count} word", "%{count} words", @match.total_words),
              ForkaWeb.RoomComponents.room_categories_label(@match.category_names)
            ],
            " · "
          )}
        </p>
      </div>
    </section>
    """
  end

  defp draw_stagger_class(1), do: "forka-rise-1"
  defp draw_stagger_class(2), do: "forka-rise-2"
  defp draw_stagger_class(3), do: "forka-rise-3"
  defp draw_stagger_class(4), do: "forka-rise-4"
  defp draw_stagger_class(5), do: "forka-rise-5"
  defp draw_stagger_class(_), do: "forka-rise-6"

  @doc """
  Renders a responsive player card for the mobile chip strip and desktop sidebar.

  An offline player (MAX-40) gets a warning "no connection" badge under the status, the
  same on phone and desktop.
  """
  attr :player, :map, required: true
  attr :position, :integer, required: true
  attr :is_current?, :boolean, required: true
  attr :is_viewer?, :boolean, required: true
  attr :playing?, :boolean, required: true
  attr :offline?, :boolean, default: false, doc: "no screen of this player is open"

  def player_card(assigns) do
    ~H"""
    <li
      id={"match-player-#{@player.id}"}
      data-turn-position={@position}
      aria-current={if(@playing? and @is_current?, do: "true", else: "false")}
      class={[
        "relative flex flex-col items-center gap-1 rounded-lg px-2 pt-3 pb-2 text-center shadow-2 dark:shadow-none lg:items-stretch lg:gap-2 lg:px-4 lg:py-3 lg:text-left",
        if(@player.status != :alive, do: "bg-sunken shadow-none", else: "bg-surface"),
        if(@playing? and @is_current? and @player.status == :alive,
          do: "ring-3 ring-inset ring-brand",
          else: "ring-1 ring-inset ring-line"
        )
      ]}
    >
      <span
        :if={@playing? and @is_current?}
        class="absolute -top-3 left-1/2 -translate-x-1/2 rounded-full bg-brand px-2 py-1 text-xs font-extrabold whitespace-nowrap text-on-brand lg:hidden"
      >
        {if(@is_viewer?, do: gettext("You"), else: gettext("Turn"))}
      </span>
      <div class="flex w-full flex-col items-center gap-1 lg:flex-row lg:flex-wrap lg:items-center lg:gap-x-3 lg:gap-y-1">
        <.avatar
          name={@player.username}
          player_index={@position}
          size="sm"
          eliminated={@player.status != :alive}
        />
        <span class="max-w-full max-lg:[overflow-wrap:anywhere] text-sm font-extrabold leading-tight text-ink lg:min-w-0 lg:flex-1 lg:wrap-break-word lg:text-base">
          {@player.username}<span
            :if={@is_viewer?}
            class="hidden font-normal text-ink-subtle lg:inline"
          > · {gettext("you")}</span>
        </span>
        <span class="hidden lg:block lg:basis-full" aria-hidden="true" />
        <span :if={@playing? and @is_current?} class="hidden lg:inline-flex lg:order-last">
          <.badge tone="success">{gettext("On turn")}</.badge>
        </span>
        <span
          id={"match-player-score-#{@player.id}"}
          class="inline-flex items-center gap-1 text-xs font-extrabold tabular-nums text-ink-subtle whitespace-nowrap lg:mr-auto lg:text-sm lg:text-ink-muted"
        >
          <.icon
            :if={@player.status == :dead}
            name="hero-lock-closed-micro"
            class="size-4 shrink-0 text-danger-ink"
          />
          <span :if={@player.status == :dead} class="sr-only">{gettext("locked score")}</span>
          {gettext("%{points} pts", points: @player.score)}
        </span>
      </div>
      <%= cond do %>
        <% @player.status == :alive -> %>
          <span class="lg:hidden">
            <.rope id={"match-player-rope-sm-#{@player.id}"} tries={@player.lives} size={:sm} />
          </span>
          <span class="hidden lg:inline-flex">
            <.rope id={"match-player-rope-md-#{@player.id}"} tries={@player.lives} size={:md} />
          </span>
        <% @player.status == :out_for_word -> %>
          <div class="max-w-full">
            <.badge tone="warning" class="max-w-full text-center">
              {gettext("Out for this word")}
            </.badge>
          </div>
        <% true -> %>
          <div>
            <.badge tone="danger">{gettext("Out")}</.badge>
          </div>
      <% end %>
      <div :if={@offline?} id={"match-player-offline-#{@player.id}"} class="max-w-full">
        <.badge tone="warning" icon="hero-signal-slash-micro" class="max-w-full text-center">
          {gettext("no connection")}
        </.badge>
      </div>
    </li>
    """
  end

  @doc """
  Renders the word-complete celebration dialog (`Cura.dc.html`) over the match board.

  A viewer who got tries back for the letters they found (`tries_restored`) reads it under
  the subtitle. Nobody else sees that line.

  On open, focus moves to the continue button and the dialog is announced by its heading,
  subtitle and tries line; on close (button, Escape or auto-clear), focus returns to the turn heading.
  The live announcement lives in `MatchLive`'s persistent `#match-word-complete-status`.

  Uses enabled UI profile exceptions (`.agents/rules/ui-profile.md` §6):
  - `EX-02`: vertical hero gradient (`from-hero to-hero-2`) for the Cura moment only.
  - `EX-08`: single tilted `+pts` sticker tag (`-rotate-2 bg-accent text-on-player`).
  """
  attr :completion, :map, required: true

  attr :tries_restored, :integer,
    default: 0,
    doc: "tries this viewer got back (`MatchView.tries_restored/2`)"

  def word_complete_stage(assigns) do
    ~H"""
    <.bottom_sheet
      id="match-word-complete-stage"
      show
      variant="cura"
      on_cancel={JS.push("dismiss_word_completion")}
      aria_labelledby="word-complete-heading"
      aria_describedby={
        if(@tries_restored > 0,
          do: "word-complete-subtitle word-complete-tries-restored",
          else: "word-complete-subtitle"
        )
      }
      focus_on_open="#word-complete-continue-button"
      focus_on_close={
        if(@completion.final_word?, do: "#match-results-heading", else: "#match-turn-heading")
      }
    >
      <div class="flex w-full min-w-0 flex-col items-center gap-6">
        <div class="flex flex-col items-center gap-3">
          <span
            id="word-complete-gain"
            class="inline-block -rotate-2 rounded-sm bg-accent px-3 py-1 font-display text-base font-bold text-on-player shadow-lip-accent tabular-nums"
          >
            {gettext("+%{points} pts", points: @completion.total_points)}
          </span>
          <h2
            id="word-complete-heading"
            class="font-display text-3xl font-bold leading-tight text-accent sm:text-4xl"
          >
            {gettext("Word complete!")}
          </h2>
          <p
            id="word-complete-subtitle"
            class="w-full max-w-prose wrap-anywhere text-base text-hero-muted"
          >
            {gettext("%{name} guessed %{letter} and completed the word.",
              name: @completion.closer_username,
              letter: @completion.letter
            )}
          </p>
          <p
            :if={@tries_restored > 0}
            id="word-complete-tries-restored"
            class="text-base font-extrabold text-hero-ink"
          >
            {ngettext("You got 1 try back.", "You got %{count} tries back.", @tries_restored)}
          </p>
        </div>

        <.word_tiles
          id="word-complete-word-tiles"
          letters={@completion.letters}
          completed
          wrap
          on_dark
          split_eight
          class="w-full min-w-0"
        />

        <section
          id="word-complete-heal-card"
          aria-labelledby="word-complete-heal-heading"
          class="forka-rise flex w-full min-w-0 flex-col items-center gap-4 rounded-xl border-b-4 border-hero bg-hero-2 p-4 sm:p-6"
        >
          <div class="flex w-full min-w-0 items-center justify-center gap-3">
            <.avatar
              name={@completion.closer_username}
              player_index={@completion.closer_position}
              size="lg"
            />
            <div class="min-w-0 text-left">
              <h3
                id="word-complete-heal-heading"
                class="font-display text-2xl font-bold leading-tight text-hero-ink"
              >
                {gettext("Heal!")}
              </h3>
              <p class="wrap-anywhere text-sm text-hero-muted">
                {gettext("%{name} earned a new rope", name: @completion.closer_username)}
              </p>
            </div>
          </div>

          <span class="sm:hidden">
            <.rope id="word-complete-rope-md" tries={6} size={:md} on_dark />
          </span>
          <span class="hidden sm:inline-flex">
            <.rope id="word-complete-rope-lg" tries={6} size={:lg} on_dark />
          </span>

          <dl id="word-complete-scores" class="grid w-full min-w-0 grid-cols-3 gap-2 pt-2 text-center">
            <div
              id="word-complete-letter-points"
              class="flex min-w-0 flex-col-reverse items-center gap-1"
            >
              <dt class="w-full wrap-anywhere text-xs leading-tight text-hero-muted">
                {gettext("letter %{letter}", letter: @completion.letter)}
              </dt>
              <dd class="font-display text-xl font-bold text-hero-ink tabular-nums sm:text-2xl">
                +{@completion.letter_points}
              </dd>
            </div>
            <div
              id="word-complete-bonus-points"
              class="flex min-w-0 flex-col-reverse items-center gap-1"
            >
              <dt class="w-full wrap-anywhere text-xs leading-tight text-hero-muted">
                {ngettext(
                  "bonus, 1 letter",
                  "bonus, %{count} letters",
                  @completion.letter_count
                )}
              </dt>
              <dd class="font-display text-xl font-bold text-hero-ink tabular-nums sm:text-2xl">
                +{@completion.bonus_points}
              </dd>
            </div>
            <div
              id="word-complete-closer-total"
              class="flex min-w-0 flex-col-reverse items-center gap-1"
            >
              <dt class="w-full wrap-anywhere text-xs leading-tight text-hero-muted">
                {gettext("%{name}'s total", name: @completion.closer_username)}
              </dt>
              <dd class="font-display text-xl font-bold text-accent tabular-nums sm:text-2xl">
                {@completion.closer_score}
              </dd>
            </div>
          </dl>
        </section>

        <.word_complete_next_order
          :if={not @completion.final_word? and is_binary(@completion.next_player_username)}
          completion={@completion}
        />

        <section
          :if={@completion.final_word?}
          id="word-complete-final-note"
          aria-labelledby="word-complete-final-heading"
          class="flex w-full flex-col gap-1 rounded-lg p-4 ring-2 ring-inset ring-hero-muted/40"
        >
          <h3
            id="word-complete-final-heading"
            class="font-display text-lg font-bold leading-tight text-hero-ink"
          >
            {gettext("Final word of the match!")}
          </h3>
        </section>
      </div>

      <:actions>
        <.button
          id="word-complete-continue-button"
          type="button"
          variant="primary"
          size="lg"
          full
          phx-click="dismiss_word_completion"
        >
          {if @completion.final_word?,
            do: gettext("View final score"),
            else: gettext("Next word")}
        </.button>
      </:actions>
    </.bottom_sheet>
    """
  end

  attr :completion, :map, required: true

  defp word_complete_next_order(assigns) do
    ~H"""
    <section
      id="word-complete-next-word"
      aria-labelledby="word-complete-next-heading"
      class="flex w-full min-w-0 flex-col items-center gap-3 rounded-lg p-4 text-center ring-2 ring-inset ring-hero-muted/40"
    >
      <h3
        id="word-complete-next-heading"
        class="font-display text-lg font-bold leading-tight text-hero-muted"
      >
        {gettext("Next word, new order")}
      </h3>
      <ol
        :if={@completion.next_order != []}
        id="word-complete-next-order"
        aria-label={gettext("Next word turn order")}
        class="flex w-full flex-wrap items-center justify-center gap-x-2 gap-y-3 pt-1"
      >
        <li
          :for={{entry, idx} <- Enum.with_index(@completion.next_order)}
          :key={entry.id}
          id={"word-complete-order-#{entry.id}"}
          data-order-position={idx + 1}
          data-next-opener={if(idx == 0, do: "true", else: "false")}
          class="flex max-w-full items-center gap-2"
        >
          <span
            :if={idx > 0}
            aria-hidden="true"
            class="select-none text-base font-bold text-hero-muted"
          >
            ›
          </span>
          <div class="flex min-w-0 max-w-24 flex-col items-center gap-1">
            <.avatar
              name={entry.username}
              player_index={entry.position}
              size={if(idx == 0, do: "md", else: "sm")}
              class={if(idx == 0, do: "ring-3 ring-brand", else: nil)}
            />
            <span class={[
              "max-w-full text-center text-xs leading-tight [overflow-wrap:anywhere]",
              if(idx == 0,
                do: "font-extrabold text-hero-ink",
                else: "font-bold text-hero-muted"
              )
            ]}>
              {entry.username}
            </span>
          </div>
        </li>
      </ol>
      <div class="flex w-full min-w-0 flex-col items-center gap-1">
        <p
          id="word-complete-next-opener"
          class="w-full wrap-anywhere font-display text-base font-bold leading-tight text-hero-ink"
        >
          {gettext("%{name} starts the next word", name: @completion.next_player_username)}
        </p>
        <p class="text-sm text-hero-muted">
          {gettext("Word %{current} of %{total}.",
            current: @completion.next_word_number,
            total: @completion.total_words
          )}
        </p>
      </div>
    </section>
    """
  end

  @doc """
  Renders the turn countdown chip (`Partida.dc.html`, `cenario="tempo"`): a ring and `m:ss`,
  in danger tones at 10 seconds or less. `role="timer"` is never read aloud on each tick;
  `turn_banner/1` announces the warning window once to the player on turn.
  """
  attr :id, :string, required: true

  attr :seconds_left, :integer,
    required: true,
    doc: "whole seconds left, from the server's deadline"

  attr :limit, :integer, required: true, doc: "the room's limit in seconds"

  def turn_timer(assigns) do
    assigns =
      assigns
      |> assign(:warning?, assigns.seconds_left <= 10)
      |> assign(:dash, Float.round(min(assigns.seconds_left / assigns.limit, 1.0) * 94.2, 1))

    ~H"""
    <span
      id={@id}
      role="timer"
      aria-label={
        ngettext("Turn time: %{count} second", "Turn time: %{count} seconds", @seconds_left)
      }
      data-warning={to_string(@warning?)}
      class={[
        "inline-flex items-center gap-2 rounded-full py-1 pl-2 pr-3 text-sm font-extrabold tabular-nums",
        if(@warning?, do: "bg-danger-soft text-danger-ink", else: "bg-sunken text-ink-muted")
      ]}
    >
      <svg viewBox="0 0 36 36" class="size-6 -rotate-90" aria-hidden="true">
        <circle cx="18" cy="18" r="15" fill="none" stroke-width="5" class="stroke-line" />
        <circle
          cx="18"
          cy="18"
          r="15"
          fill="none"
          stroke="currentColor"
          stroke-width="5"
          stroke-linecap="round"
          stroke-dasharray={"#{@dash} 94.2"}
        />
      </svg>
      <span aria-hidden="true">{format_clock(@seconds_left)}</span>
    </span>
    """
  end

  defp format_clock(seconds) do
    "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  @doc "Renders the match turn banner with an active-player avatar and waiting dots for other turns."
  attr :match, Forka.Games.MatchView, required: true

  attr :seconds_left, :integer,
    default: nil,
    doc: "seconds left in the turn, nil without a countdown"

  attr :announce_warning, :boolean,
    default: false,
    doc:
      "true once the screen has ticked, so a mount inside the window changes the status instead of starting with it"

  def turn_banner(assigns) do
    current_index =
      case Enum.find_index(assigns.match.players, &(&1.id == assigns.match.current_player_id)) do
        nil -> 1
        idx -> idx + 1
      end

    other_turn? =
      assigns.match.status == :playing and not assigns.match.your_turn? and
        not is_nil(assigns.match.current_player_username)

    assigns =
      assigns
      |> assign(:current_index, current_index)
      |> assign(:other_turn?, other_turn?)
      |> assign(
        :countdown?,
        is_integer(assigns[:seconds_left]) and is_map(assigns.match.turn_timer)
      )
      |> assign(
        :warn_viewer?,
        assigns[:announce_warning] == true and assigns.match.your_turn? == true and
          is_integer(assigns[:seconds_left]) and assigns[:seconds_left] in 1..10
      )

    ~H"""
    <div id="match-turn-banner" class="flex flex-wrap items-center justify-center gap-3 text-center">
      <.avatar
        :if={@other_turn?}
        name={@match.current_player_username}
        player_index={@current_index}
        size="sm"
        class="ring-3 ring-brand"
      />
      <h1
        id="match-turn-heading"
        tabindex="-1"
        aria-live="polite"
        class="font-display text-2xl font-bold leading-tight wrap-anywhere text-ink sm:text-3xl lg:text-4xl"
      >
        {turn_heading(@match)}
      </h1>
      <span
        :if={@other_turn?}
        class="forka-dots inline-flex items-center gap-1 text-ink-subtle"
        aria-hidden="true"
      >
        <i /><i /><i />
      </span>
      <.turn_timer
        :if={@countdown?}
        id="match-turn-timer"
        seconds_left={@seconds_left}
        limit={MatchView.countdown_seconds(@match)}
      />
      <p :if={@countdown?} id="match-turn-timer-status" role="status" class="sr-only">
        <span :if={@warn_viewer?}>{gettext("Your turn ends in 10 seconds or less.")}</span>
      </p>
    </div>
    """
  end

  defp turn_heading(%{status: :playing, your_turn?: true, current_player_username: name}) do
    gettext("Your turn, %{name}!", name: name)
  end

  defp turn_heading(%{
         status: :playing,
         viewer_status: status,
         current_player_username: name
       })
       when status in [:dead, :out_for_word] and is_binary(name) do
    gettext("You are watching · %{name}'s turn", name: name)
  end

  defp turn_heading(%{status: :playing, current_player_username: name}) when is_binary(name) do
    gettext("%{name}'s turn", name: name)
  end

  defp turn_heading(%{status: :finished}), do: gettext("Match finished")
  defp turn_heading(%{status: :game_over}), do: gettext("Everyone is out!")
  defp turn_heading(_match), do: gettext("Match")

  @doc """
  Renders the notice of an offline player's turn (MAX-102, `Partida.dc.html` scenario
  `desconectado`): who lost the connection, the time left from the room's deadline and who
  plays next. The ticking sentence is hidden from screen readers; a fixed one is announced
  once. Renders nothing unless the player on turn is offline in `match` and the turn has a
  countdown.
  """
  attr :id, :string, required: true
  attr :match, MatchView, required: true

  attr :seconds_left, :integer,
    default: nil,
    doc: "seconds left in the turn, nil without a countdown"

  def offline_turn_notice(assigns) do
    assigns = assign(assigns, :offline, offline_notice(assigns.match, assigns.seconds_left))

    ~H"""
    <.status_toast
      :if={@offline}
      id={@id}
      tone="warning"
      class="max-w-full wrap-anywhere text-center"
    >
      <.icon name="hero-signal-slash-micro" class="size-4 shrink-0" />
      <span id={"#{@id}-announcement"} class="sr-only">{offline_announcement(@offline)}</span>
      <span id={"#{@id}-countdown"} class="min-w-0 wrap-anywhere" aria-hidden="true">
        {offline_countdown(@offline, @seconds_left)}
      </span>
    </.status_toast>
    """
  end

  defp offline_notice(%MatchView{} = match, seconds_left) when is_integer(seconds_left),
    do: MatchView.offline_turn(match)

  defp offline_notice(_match, _seconds_left), do: nil

  defp offline_announcement(%{name: name, next: nil}),
    do:
      gettext("%{name} lost the connection. If not back in time, they lose the turn.", name: name)

  defp offline_announcement(%{name: name, next: next}),
    do:
      gettext("%{name} lost the connection. If not back in time, the turn passes to %{next}.",
        name: name,
        next: next
      )

  defp offline_countdown(%{name: name, next: nil}, seconds),
    do:
      gettext("%{name} lost the connection. If not back in %{time}, they lose the turn.",
        name: name,
        time: format_clock(seconds)
      )

  defp offline_countdown(%{name: name, next: next}, seconds),
    do:
      gettext("%{name} lost the connection. If not back in %{time}, the turn passes to %{next}.",
        name: name,
        time: format_clock(seconds),
        next: next
      )

  @doc """
  Returns the line that explains an offline player's skipped turn: to that player, or to
  everyone else. `nil` when the last missed turn was not an offline skip.
  """
  def offline_skip_text(
        %MatchView{status: :playing, turn_timer: %{timeout: %{offline?: true} = timeout}},
        viewer_id
      ) do
    case timeout do
      %{player_id: ^viewer_id} -> gettext("You were offline and lost your turn.")
      %{username: name} -> gettext("%{name} was offline and lost the turn.", name: name)
    end
  end

  def offline_skip_text(%MatchView{}, _viewer_id), do: nil

  @doc """
  Renders the sit-out moment (`F2Fora.dc.html`, `Eliminado.dc.html` with `modo="palavra"`)
  on the shared `bottom_sheet/1` (`variant="moment"`, solid `bg-hero`).

  Focus moves to the primary CTA on open and returns to `#match-turn-heading` on close.
  """
  attr :match, MatchView, required: true
  attr :elimination, :map, required: true
  attr :viewer_id, :string, required: true
  attr :last_word?, :boolean, default: nil

  def eliminated_stage(assigns) do
    last_word? = assigns.last_word? || MatchView.last_word?(assigns.match)

    assigns =
      assign(assigns, standings: MatchView.standings(assigns.match), last_word?: last_word?)

    ~H"""
    <.bottom_sheet
      id="match-eliminated-stage"
      show
      variant="moment"
      on_cancel={JS.push("dismiss_elimination")}
      aria_labelledby="eliminated-heading"
      aria_describedby="eliminated-subtitle"
      focus_on_open="#eliminated-watch-button"
      focus_on_close="#match-turn-heading"
    >
      <div class="flex w-full min-w-0 flex-col items-center gap-6">
        <.rope id="eliminated-rope" tries={0} size={:lg} label={false} on_dark />

        <div class="flex flex-col items-center gap-2 text-center">
          <h2
            id="eliminated-heading"
            class="font-display text-3xl font-bold leading-tight text-accent sm:text-4xl"
          >
            {gettext("Out for this word")}
          </h2>
          <p id="eliminated-subtitle" class="max-w-full wrap-anywhere text-base text-hero-muted">
            {eliminated_body(@elimination.username, @last_word?)}
          </p>
        </div>

        <div
          id="eliminated-score"
          class="flex w-full flex-wrap items-center justify-center gap-3 rounded-xl border-b-4 border-hero bg-hero-2 px-4 py-3 text-center text-base font-bold text-hero-ink"
        >
          <.rope id="eliminated-next-rope" tries={6} size={:md} label={false} on_dark />
          <span class="tabular-nums">
            {gettext("Your %{points} pts still count", points: @elimination.score)}
          </span>
        </div>

        <section
          id="eliminated-standings"
          aria-labelledby="eliminated-standings-heading"
          class="flex w-full flex-col gap-2 text-left"
        >
          <h3
            id="eliminated-standings-heading"
            class="font-display text-lg font-bold text-hero-muted"
          >
            {gettext("Live standings")}
          </h3>
          <.standings_list entries={@standings} viewer_id={@viewer_id} last_word?={@last_word?} />
        </section>
      </div>

      <:actions>
        <.button
          id="eliminated-watch-button"
          type="button"
          variant="primary"
          size="lg"
          full
          phx-click="dismiss_elimination"
        >
          {gettext("Watch this word")}
        </.button>
      </:actions>
    </.bottom_sheet>
    """
  end

  defp eliminated_body(name, true),
    do:
      gettext(
        "You used all 6 tries, %{name}. It was the last word: watch the end of the match.",
        name: name
      )

  defp eliminated_body(name, false),
    do:
      gettext(
        "You used all 6 tries, %{name}. Watch the rest of the word: on the next one you return with a new rope.",
        name: name
      )

  @doc """
  Renders the unsolved-word moment on the shared `bottom_sheet/1` (`variant="moment"`,
  solid `bg-hero`) when every non-gave-up player runs out on the same word.
  """
  attr :unsolved, :map, required: true

  def word_unsolved_stage(assigns) do
    ~H"""
    <.bottom_sheet
      id="match-word-unsolved-stage"
      show
      variant="moment"
      on_cancel={JS.push("dismiss_word_unsolved")}
      aria_labelledby="word-unsolved-heading"
      aria_describedby="word-unsolved-subtitle"
      focus_on_open="#word-unsolved-continue-button"
      focus_on_close={
        if(@unsolved.final_word?, do: "#match-results-heading", else: "#match-turn-heading")
      }
    >
      <div class="flex w-full min-w-0 flex-col items-center gap-6">
        <.rope id="word-unsolved-rope" tries={0} size={:md} label={false} on_dark />

        <div class="flex flex-col items-center gap-2 text-center">
          <h2
            id="word-unsolved-heading"
            class="font-display text-3xl font-bold leading-tight text-accent sm:text-4xl"
          >
            {gettext("Nobody got this word")}
          </h2>
          <p id="word-unsolved-subtitle" class="max-w-prose text-base text-hero-muted">
            <%= if @unsolved.final_word? do %>
              {gettext("The last word went unsolved.")}
            <% else %>
              {gettext(
                "This word went unsolved. Everyone still in the match gets a new rope for the next one."
              )}
            <% end %>
          </p>
        </div>

        <.word_tiles
          id="word-unsolved-word-tiles"
          letters={@unsolved.letters}
          wrap
          on_dark
          split_eight
          class="w-full min-w-0"
        />

        <section
          :if={not @unsolved.final_word? and is_binary(@unsolved.next_player_username)}
          id="word-unsolved-next-word"
          aria-labelledby="word-unsolved-next-heading"
          class="flex w-full items-center gap-3 rounded-lg p-4 text-left ring-2 ring-inset ring-hero-muted/40"
        >
          <.avatar
            name={@unsolved.next_player_username}
            player_index={@unsolved.next_player_position || 1}
            size="md"
            class="ring-3 ring-brand"
          />
          <div class="min-w-0 flex-1">
            <h3
              id="word-unsolved-next-heading"
              class="wrap-anywhere font-display text-lg font-bold leading-tight text-hero-ink"
            >
              {gettext("%{name} starts the next word", name: @unsolved.next_player_username)}
            </h3>
            <p class="text-sm text-hero-muted">
              {gettext("Word %{current} of %{total}.",
                current: @unsolved.next_word_number,
                total: @unsolved.total_words
              )}
            </p>
          </div>
        </section>

        <section
          :if={@unsolved.final_word?}
          id="word-unsolved-final-note"
          aria-labelledby="word-unsolved-final-heading"
          class="flex w-full flex-col gap-1 rounded-lg p-4 ring-2 ring-inset ring-hero-muted/40"
        >
          <h3
            id="word-unsolved-final-heading"
            class="font-display text-lg font-bold leading-tight text-hero-ink"
          >
            {gettext("Final word of the match!")}
          </h3>
          <p class="text-sm text-hero-muted">
            {gettext("No words left. Check the final score.")}
          </p>
        </section>
      </div>

      <:actions>
        <.button
          id="word-unsolved-continue-button"
          type="button"
          variant="primary"
          size="lg"
          full
          phx-click="dismiss_word_unsolved"
        >
          {if @unsolved.final_word?,
            do: gettext("View final score"),
            else: gettext("Next word")}
        </.button>
      </:actions>
    </.bottom_sheet>
    """
  end

  @doc """
  Renders the all-out ending (`Partida.dc.html` end sheet, "Todo mundo caiu!") on the
  shared `bottom_sheet/1` (`variant="moment"`, solid `bg-hero`) with one primary action.

  The action closes the sheet onto the board, where the turn heading and
  `all_out_summary/1` keep the ending until MAX-34 adds the results screen.
  """
  attr :match, MatchView, required: true

  def all_out_stage(assigns) do
    ~H"""
    <.bottom_sheet
      id="match-all-out-stage"
      show
      variant="moment"
      on_cancel={JS.push("dismiss_all_out")}
      aria_labelledby="all-out-heading"
      aria_describedby="all-out-subtitle"
      focus_on_open="#all-out-continue-button"
      focus_on_close="#match-results-heading"
    >
      <div class="flex flex-col items-center gap-3">
        <h2
          id="all-out-heading"
          class="font-display text-3xl font-bold leading-tight text-accent sm:text-4xl"
        >
          {gettext("Everyone is out!")}
        </h2>
        <.all_out_summary id="all-out-subtitle" match={@match} on_dark />
      </div>

      <:actions>
        <.button
          id="all-out-continue-button"
          type="button"
          variant="primary"
          size="lg"
          full
          phx-click="dismiss_all_out"
        >
          {gettext("View final score")}
        </.button>
      </:actions>
    </.bottom_sheet>
    """
  end

  @doc "Renders the all-out sentence: nobody is left, plus the sole leader's score when one player leads."
  attr :id, :string, required: true
  attr :match, MatchView, required: true
  attr :on_dark, :boolean, default: false

  def all_out_summary(assigns) do
    assigns = assign(assigns, :leaders, MatchView.leaders(assigns.match))

    ~H"""
    <p
      id={@id}
      class={[
        "w-full max-w-prose wrap-anywhere text-center text-base",
        if(@on_dark, do: "text-hero-muted", else: "text-ink-muted")
      ]}
    >
      {all_out_sentence(@leaders)}
    </p>
    """
  end

  attr :id, :string, default: nil
  attr :entries, :list, required: true
  attr :viewer_id, :string, required: true
  attr :tone, :string, default: "hero", values: ~w(hero surface)
  attr :item_id_prefix, :string, default: nil
  attr :show_details?, :boolean, default: false
  attr :last_word?, :boolean, default: false

  defp standings_list(assigns) do
    assigns = assign(assigns, :theme, standing_theme(assigns.tone))

    ~H"""
    <ol id={@id} class={@theme.list}>
      <li
        :for={entry <- @entries}
        :key={entry.id}
        id={@item_id_prefix && "#{@item_id_prefix}-#{entry.id}"}
        data-rank={entry.rank}
        class={standing_row_class(@tone, entry.id == @viewer_id)}
      >
        <span class={@theme.rank}>
          <span class="sr-only">{gettext("Position")} </span>{entry.rank}º
        </span>
        <.avatar
          name={entry.username}
          player_index={entry.player_index}
          size="sm"
          eliminated={if(@show_details?, do: entry.status == :dead, else: entry.status != :alive)}
          on_dark={@tone == "hero"}
        />
        <div class="flex min-w-0 flex-1 flex-col gap-1">
          <span class={@theme.name}>
            {entry.username}<span
              :if={standing_tag(entry, @viewer_id, @show_details?, @last_word?)}
              class={@theme.tag}
            > · {standing_tag(entry, @viewer_id, @show_details?, @last_word?)}</span>
          </span>
          <span :if={@show_details?} class="wrap-anywhere text-sm text-ink-subtle">
            {standing_detail(entry)}
          </span>
          <span
            :if={@show_details? and entry.status == :dead}
            class="wrap-anywhere text-sm text-ink-subtle"
          >
            {standing_elimination_detail(entry)}
          </span>
        </div>
        <.icon
          :if={@show_details? and entry.status == :dead}
          name="hero-lock-closed-micro"
          class="size-4 shrink-0 text-danger-ink"
        />
        <span class={@theme.score}>
          {entry.score}<span :if={@show_details?} class="sr-only">{gettext("points")}</span>
        </span>
      </li>
    </ol>
    """
  end

  defp standing_theme("surface") do
    %{
      list: "divide-y divide-line",
      rank: "w-8 shrink-0 font-display text-lg font-bold text-ink-muted tabular-nums",
      name: "min-w-0 wrap-anywhere font-extrabold leading-tight text-ink",
      tag: "font-normal text-ink-subtle",
      score: "shrink-0 font-display text-xl font-bold text-ink tabular-nums"
    }
  end

  defp standing_theme("hero") do
    %{
      list: "flex flex-col gap-2",
      rank: "w-6 shrink-0 font-display text-base font-bold text-hero-ink tabular-nums",
      name: "min-w-0 wrap-anywhere text-sm font-bold leading-tight text-hero-ink sm:text-base",
      tag: "font-normal text-hero-muted",
      score: "shrink-0 font-display text-base font-bold text-hero-ink tabular-nums"
    }
  end

  defp standing_row_class("surface", _viewer?), do: "flex items-center gap-3 px-4 py-3"

  defp standing_row_class("hero", true),
    do:
      "flex items-center gap-3 rounded-lg bg-transparent px-3 py-2 ring-2 ring-inset ring-hero-muted/40 sm:px-4"

  defp standing_row_class("hero", false),
    do: "flex items-center gap-3 rounded-lg bg-hero-2 px-3 py-2 sm:px-4"

  defp standing_tag(%{status: :out_for_word} = entry, viewer_id, false, true) do
    if entry.id == viewer_id,
      do: gettext("you, out for this word"),
      else: gettext("out for this word")
  end

  defp standing_tag(entry, viewer_id, show_details?, _last_word?),
    do: standing_tag(entry, viewer_id, show_details?)

  defp standing_tag(%{id: id}, id, true), do: gettext("you")
  defp standing_tag(_entry, _viewer_id, true), do: nil

  defp standing_tag(%{id: id, status: :out_for_word}, id, false),
    do: gettext("you, back on the next one")

  defp standing_tag(%{id: id, status: :dead}, id, false), do: gettext("you, out")
  defp standing_tag(%{id: id}, id, false), do: gettext("you")

  defp standing_tag(%{status: :out_for_word}, _viewer_id, false),
    do: gettext("back on the next one")

  defp standing_tag(%{status: :dead}, _viewer_id, false), do: gettext("out")
  defp standing_tag(_entry, _viewer_id, false), do: nil

  defp standing_detail(%{status: :dead} = entry), do: standing_words_part(entry)

  defp standing_detail(entry) do
    sat_out = Map.get(entry, :words_sat_out_count, 0)
    words = standing_words_part(entry)

    suffix =
      if sat_out > 0 do
        ngettext("sat out %{count} word", "sat out %{count} words", sat_out)
      else
        standing_right_letters_part(Map.get(entry, :correct_letters_count, 0))
      end

    "#{words} · #{suffix}"
  end

  defp standing_words_part(%{completed_words_count: count}) when count > 0 do
    ngettext("%{count} word closed", "%{count} words closed", count)
  end

  defp standing_words_part(_entry), do: gettext("No words closed")

  defp standing_right_letters_part(0), do: gettext("0 right letters")

  defp standing_right_letters_part(count) when is_integer(count) and count > 0 do
    ngettext("%{count} right letter", "%{count} right letters", count)
  end

  defp standing_right_letters_part(_other), do: gettext("0 right letters")

  defp standing_elimination_detail(%{
         elimination_reason: :rope_snapped,
         eliminated_on_word: n
       })
       when is_integer(n) do
    gettext("Rope snapped on word %{number} · locked score", number: n)
  end

  defp standing_elimination_detail(%{elimination_reason: :gave_up, eliminated_on_word: n})
       when is_integer(n) do
    gettext("Gave up on word %{number} · locked score", number: n)
  end

  defp standing_elimination_detail(_entry) do
    gettext("Out · locked score")
  end

  defp all_out_sentence([%{username: name, score: score}]) do
    gettext(
      "Nobody was left to complete the word. %{name} finishes ahead with %{points} points.",
      name: name,
      points: score
    )
  end

  defp all_out_sentence(_tied_or_empty) do
    gettext("Nobody was left to complete the word.")
  end

  @doc """
  Renders the in-game rules and actions menu (`Partida.dc.html`) on the shared
  light `bottom_sheet/1`. Focus opens on `#match-menu-sheet-close` and returns
  to `#match-menu-button` on close.
  """
  attr :can_give_up?, :boolean, required: true

  def match_menu_sheet(assigns) do
    ~H"""
    <.bottom_sheet
      id="match-menu-sheet"
      show
      tone="light"
      close_label={gettext("Close menu")}
      aria_describedby="match-menu-rules"
      focus_on_open="#match-menu-sheet-close"
      focus_on_close="#match-menu-button"
      on_cancel={JS.push("close_match_menu", value: %{sheet: "list"})}
    >
      <:title>{gettext("Match menu")}</:title>
      <div id="match-menu-rules" class="flex flex-col gap-2 text-base text-ink-muted">
        <p>
          <strong class="font-extrabold text-ink">{gettext("Correct guess:")}</strong>
          {" "}
          {gettext("10 points per letter and you play again.")}
        </p>
        <p>
          <strong class="font-extrabold text-ink">{gettext("Wrong guess:")}</strong>
          {" "}
          {gettext("the rope wears out and the turn passes.")}
        </p>
        <p>
          <strong class="font-extrabold text-ink">{gettext("Completed the word:")}</strong>
          {" "}
          {gettext("10-point bonus per letter and a new rope.")}
        </p>
        <p>
          <strong class="font-extrabold text-ink">
            {gettext("Found letters, but did not complete the word:")}
          </strong>
          {" "}
          {gettext("1 try back per letter, up to 5 of 6.")}
        </p>
        <p>
          <strong class="font-extrabold text-ink">{gettext("New word:")}</strong>
          {" "}
          {gettext("The order rotates each word: whoever comes next in order opens the next one.")}
        </p>
      </div>
      <.match_preferences />
      <div :if={@can_give_up?} class="sticky bottom-0 z-10 mt-2 bg-surface">
        <.button
          id="match-menu-give-up-button"
          type="button"
          variant="danger-link"
          phx-click="ask_give_up"
          class="justify-start px-0"
        >
          {gettext("Give up match")}
        </.button>
      </div>
    </.bottom_sheet>
    """
  end

  # The choices live in the browser: the server renders the defaults and the `MatchPreferences`
  # hook shows and saves the player's own. The vibration row stays hidden until the hook finds
  # a device that can vibrate.
  defp match_preferences(assigns) do
    ~H"""
    <div
      id="match-preferences"
      phx-hook="MatchPreferences"
      phx-update="ignore"
      class="mt-4 flex flex-col gap-3 border-t border-line pt-3"
    >
      <.switch
        id="match-sound-switch"
        label={gettext("Sounds")}
        description={gettext("Correct, wrong, snapped rope and win. Off by default.")}
        data-preference="sound"
      />
      <div id="match-vibration-row" data-vibration-row hidden>
        <.switch
          id="match-vibration-switch"
          label={gettext("Vibration")}
          description={gettext("A short buzz when your rope wears out (phone).")}
          data-preference="vibration"
        />
      </div>
      <.switch
        id="match-animations-switch"
        checked
        label={gettext("Animations")}
        description={
          gettext("Rope, confetti and podium. With “reduce motion” on your device, they stay still.")
        }
        data-preference="animations"
      />
    </div>
    """
  end

  @doc """
  Renders the give-up confirmation dialog (`MenuDesistir.dc.html` / `Partida.dc.html`)
  on the shared light `bottom_sheet/1` (`variant="confirm"`, `role="alertdialog"`).

  Keeps the design's visual order (destructive button above cancel) while placing initial
  focus on `#give-up-cancel-button` per `.agents/rules/ui-components.md` §4.2.
  """
  attr :score, :integer, required: true

  def give_up_confirm_sheet(assigns) do
    ~H"""
    <.bottom_sheet
      id="match-give-up-sheet"
      show
      variant="confirm"
      tone="light"
      role="alertdialog"
      aria_labelledby="give-up-heading"
      aria_describedby="give-up-description"
      focus_on_open="#give-up-cancel-button"
      focus_on_close="#match-menu-button"
      on_cancel={JS.push("close_match_menu", value: %{sheet: "confirm"})}
    >
      <div class="flex flex-col gap-3">
        <h2 id="give-up-heading" class="font-display text-2xl font-bold leading-tight text-ink">
          {gettext("Give up match?")}
        </h2>
        <p id="give-up-description" class="text-base text-ink-muted">
          {gettext(
            "You will be out until the end of this match and your %{points} points will be locked. You can't come back.",
            points: @score
          )}
        </p>
      </div>

      <:actions>
        <.button
          id="give-up-confirm-button"
          type="button"
          variant="danger"
          size="lg"
          full
          phx-click="confirm_give_up"
          phx-disable-with={gettext("Giving up...")}
        >
          {gettext("Give up")}
        </.button>
        <.button
          id="give-up-cancel-button"
          type="button"
          variant="secondary"
          size="lg"
          full
          phx-click="close_match_menu"
          phx-value-sheet="confirm"
        >
          {gettext("Keep playing")}
        </.button>
      </:actions>
    </.bottom_sheet>
    """
  end

  @doc """
  Renders the desktop move log panel (`PartidaDesktop.dc.html`, `Lances`) beside the board.

  Hidden below `xl` (`1280px`) so phone and narrow desktop boards remain unchanged.
  Wraps the `<ol>` in a `relative min-h-0 flex-1` container with `absolute inset-0 overflow-y-auto`
  so the aside stretches to the board row's height without growing or bounding the page.
  Newest moves appear at the top of the stream list so a scrolling panel keeps the latest
  move in view with pure CSS (no client hook). Uses `CoreComponents.avatar/1` and
  `CoreComponents.badge/1`.
  """
  attr :moves, :any,
    required: true,
    doc: "LiveView stream (or `{dom_id, move}` list) ordered newest first"

  def move_log(assigns) do
    ~H"""
    <aside
      id="match-move-log-panel"
      aria-labelledby="match-move-log-heading"
      class="hidden xl:flex xl:w-68 xl:shrink-0 xl:flex-col xl:gap-3 xl:border-l-2 xl:border-line xl:px-4 xl:py-6"
    >
      <h2 id="match-move-log-heading" class="shrink-0 font-display text-xl font-bold text-ink">
        {gettext("Moves")}
      </h2>
      <div class="relative min-h-0 flex-1">
        <ol
          id="match-move-log"
          phx-update="stream"
          aria-live="polite"
          aria-labelledby="match-move-log-heading"
          tabindex="0"
          class="absolute inset-0 flex flex-col gap-2 overflow-y-auto"
        >
          <li
            id="match-move-log-empty"
            class="hidden only:block rounded-md bg-sunken px-3 py-4 text-center text-sm text-ink-subtle ring-1 ring-inset ring-line"
          >
            {gettext("No moves yet.")}
          </li>
          <.move_log_item :for={{dom_id, move} <- @moves} id={dom_id} move={move} />
        </ol>
      </div>
    </aside>
    """
  end

  attr :id, :string, required: true
  attr :move, :map, required: true

  defp move_log_item(assigns) do
    ~H"""
    <li
      id={@id}
      data-move-tick={@move.tick}
      data-move-kind={@move.kind}
      class="flex shrink-0 items-center gap-2 rounded-md bg-sunken px-3 py-2 text-sm ring-1 ring-inset ring-line"
    >
      <.avatar name={@move.username} player_index={@move.player_index} size="xs" />
      <span class="min-w-0 flex-1 wrap-break-word leading-snug text-ink-muted">
        <strong class="font-extrabold text-ink">{@move.username}</strong>{" "}{gettext(
          "guessed %{letter}",
          letter: @move.letter
        )}
      </span>
      <.badge tone={move_badge_tone(@move.kind)} class="shrink-0 tabular-nums">
        {move_badge_label(@move)}
      </.badge>
    </li>
    """
  end

  defp move_badge_tone(:correct), do: "success"
  defp move_badge_tone(:wrong), do: "danger"

  defp move_badge_label(%{kind: :correct, points: points}), do: "+#{points}"
  defp move_badge_label(%{kind: :wrong}), do: gettext("missed")

  @doc """
  Renders the final results screen (`Resultado.dc.html` / `ResultadoDesk.dc.html`) for
  a `:finished` or `:game_over` match.

  Uses enabled UI profile exception `EX-08` (`.agents/rules/ui-profile.md` §6): a single
  tilted `"1º lugar!"` sticker tag (`-rotate-2 bg-accent text-on-player`) shown only for
  a sole `:finished` winner.

  `celebrate?` drops confetti over the hero once: the caller sets it only for a win or a tie
  the viewer has just seen happen.
  """
  attr :match, MatchView, required: true
  attr :viewer_id, :string, required: true
  attr :current_player, :any, default: nil
  attr :celebrate?, :boolean, default: false

  def match_results(assigns) do
    assigns =
      assigns
      |> assign(:standings, MatchView.standings(assigns.match))
      |> assign(:leaders, MatchView.leaders(assigns.match))

    ~H"""
    <div id="match-results" class="flex min-h-dvh flex-1 flex-col bg-canvas">
      <Layouts.player_header
        current_player={@current_player}
        full_width
        class="hidden shrink-0 lg:block"
      />

      <div class="flex min-h-0 flex-1 flex-col lg:flex-row">
        <.results_hero
          match={@match}
          standings={@standings}
          leaders={@leaders}
          viewer_id={@viewer_id}
          celebrate?={@celebrate?}
        />

        <aside
          aria-labelledby="results-standings-heading"
          class="flex flex-1 flex-col gap-6 px-4 py-6 sm:px-6 lg:w-md lg:flex-none lg:shrink-0 lg:overflow-y-auto lg:border-l lg:border-line lg:p-8"
        >
          <.results_standings_card standings={@standings} viewer_id={@viewer_id} />
          <.results_words_card words={@match.completed_words} />
          <.results_footer match={@match} />
        </aside>
      </div>
    </div>
    """
  end

  @doc """
  Renders the decorative results podium for up to the top three standing entries.

  Marked `aria-hidden="true"` because the standings list carries the exact same places
  and scores for assistive technology.
  """
  attr :id, :string, default: "results-podium"
  attr :standings, :list, required: true
  attr :all_out?, :boolean, default: false
  attr :sole_winner_id, :string, default: nil

  def podium(assigns) do
    assigns = assign(assigns, :slots, podium_slots(assigns.standings))

    ~H"""
    <div
      :if={@slots != []}
      id={@id}
      aria-hidden="true"
      class={["mt-4 grid w-full items-end gap-2 sm:gap-3", podium_grid_class(length(@slots))]}
    >
      <div
        :for={{entry, slot_idx} <- Enum.with_index(@slots, 1)}
        :key={entry.id}
        data-podium-rank={entry.rank}
        class="flex min-w-0 flex-col items-center gap-2"
      >
        <span
          :if={@sole_winner_id == entry.id}
          id="results-winner-sticker"
          class="inline-block -rotate-2 rounded-sm bg-accent px-3 py-1 font-display text-sm font-bold text-on-player shadow-lip-accent"
        >
          {gettext("1st place!")}
        </span>
        <.avatar
          name={entry.username}
          player_index={entry.player_index}
          size={if(entry.rank == 1, do: "lg", else: "md")}
          eliminated={@all_out? or entry.status == :dead}
          on_dark
        />
        <div class={[
          "forka-rise flex w-full flex-col items-center rounded-t-lg pt-3",
          podium_height_class(entry.rank),
          podium_fill_class(entry, @all_out?),
          draw_stagger_class(slot_idx)
        ]}>
          <span class="font-display text-2xl font-bold tabular-nums lg:text-3xl">
            {entry.rank}º
          </span>
          <span class="font-sans text-sm font-extrabold tabular-nums lg:text-base">
            {entry.score}
          </span>
        </div>
      </div>
    </div>
    """
  end

  attr :match, MatchView, required: true
  attr :standings, :list, required: true
  attr :leaders, :list, required: true
  attr :viewer_id, :string, required: true
  attr :celebrate?, :boolean, required: true

  defp results_hero(assigns) do
    ~H"""
    <section
      aria-labelledby="match-results-heading"
      class="relative flex flex-col items-center gap-3 bg-hero px-4 pt-8 pb-0 text-center text-hero-ink sm:px-6 lg:flex-1 lg:justify-end lg:px-12 lg:pt-12"
    >
      <.confetti :if={@celebrate?} />
      <.rope
        :if={@match.status == :game_over}
        id="results-all-out-rope"
        tries={0}
        size={:md}
        label={false}
        on_dark
      />

      <p
        id="results-eyebrow"
        class="max-w-full wrap-anywhere text-xs font-extrabold uppercase tracking-wider text-hero-muted"
      >
        {@match.name} · {results_eyebrow_words(@match)}
      </p>

      <h1
        id="match-results-heading"
        tabindex="-1"
        class="max-w-full wrap-anywhere font-display text-3xl font-bold leading-tight text-hero-ink sm:text-4xl lg:text-5xl"
      >
        {results_heading(@match, @leaders, @viewer_id)}
      </h1>

      <%= cond do %>
        <% @match.status == :game_over -> %>
          <.all_out_summary id="match-all-out-summary" match={@match} on_dark />
        <% match?([_], @leaders) -> %>
          <p
            id="results-subtitle"
            class="max-w-prose wrap-anywhere text-base text-hero-muted lg:text-lg"
          >
            {winner_subtitle(hd(@leaders))}
          </p>
        <% match?([_, _ | _], @leaders) -> %>
          <p
            id="results-subtitle"
            class="max-w-prose wrap-anywhere text-base text-hero-muted lg:text-lg"
          >
            {tie_subtitle(@leaders)}
          </p>
        <% true -> %>
      <% end %>

      <.podium
        id="results-podium"
        standings={@standings}
        all_out?={@match.status == :game_over}
        sole_winner_id={sole_winner_id(@match, @leaders)}
      />
    </section>
    """
  end

  # The 18 pieces of `Resultado.dc.html`, in the player colours. They fall once, in CSS.
  defp confetti(assigns) do
    ~H"""
    <div
      id="results-confetti"
      phx-hook="ResultsConfetti"
      phx-update="ignore"
      aria-hidden="true"
      class="forka-confetti pointer-events-none absolute inset-0 overflow-hidden"
    >
      <i
        :for={i <- 0..17}
        :key={i}
        class={podium_player_bg(rem(i, 6) + 1)}
        style={confetti_position(i)}
      />
    </div>
    """
  end

  defp confetti_position(i) do
    "--confetti-x: #{rem(i * 37, 100)}%; --confetti-y: #{rem(i * 53, 70)}%; " <>
      "--confetti-turn: #{i * 40}deg; --confetti-wait: #{rem(i, 6) * 250}ms"
  end

  attr :standings, :list, required: true
  attr :viewer_id, :string, required: true

  defp results_standings_card(assigns) do
    ~H"""
    <section class="flex flex-col gap-3">
      <h2
        id="results-standings-heading"
        class="font-display text-xl font-bold text-ink lg:text-2xl"
      >
        {gettext("Final standings")}
      </h2>
      <.card id="results-standings-card" padding="none">
        <.standings_list
          id="results-standings-list"
          entries={@standings}
          viewer_id={@viewer_id}
          tone="surface"
          item_id_prefix="results-standing"
          show_details?
        />
      </.card>
    </section>
    """
  end

  attr :words, :list, required: true

  defp results_words_card(assigns) do
    ~H"""
    <section aria-labelledby="results-words-heading" class="flex flex-col gap-3">
      <h2 id="results-words-heading" class="font-display text-xl font-bold text-ink lg:text-2xl">
        {gettext("Completed words")}
      </h2>
      <.card id="results-words-card" padding="none">
        <%= if @words == [] do %>
          <p id="results-words-empty" class="px-4 py-4 text-sm text-ink-subtle">
            {gettext("No words were completed.")}
          </p>
        <% else %>
          <ol id="results-words-list" class="divide-y divide-line">
            <li
              :for={word <- @words}
              :key={word.position}
              id={"results-word-#{word.position}"}
              class="flex flex-wrap items-center justify-between gap-2 px-4 py-3"
            >
              <div class="flex min-w-0 flex-1 flex-col gap-1">
                <span class="wrap-anywhere font-display text-base font-bold text-ink">
                  {String.upcase(word.text)}
                </span>
                <span :if={word.closer_username} class="wrap-anywhere text-xs text-ink-subtle">
                  {gettext("Closed by %{name}", name: word.closer_username)}
                </span>
              </div>
              <.badge
                :if={word.category}
                tone="accent"
                class="max-w-full [&>span]:min-w-0 [&>span]:truncate"
              >
                {word.category}
              </.badge>
            </li>
          </ol>
        <% end %>
      </.card>
    </section>
    """
  end

  attr :match, MatchView, required: true

  defp results_footer(assigns) do
    ~H"""
    <footer id="results-actions" class="mt-auto flex flex-col gap-3 pt-2">
      <%= if @match.is_owner? do %>
        <.results_owner_actions />
      <% else %>
        <.results_waiting_actions owner_username={@match.owner_username} />
      <% end %>
    </footer>
    """
  end

  defp results_owner_actions(assigns) do
    ~H"""
    <div class="grid grid-cols-2 gap-3 lg:grid-cols-1">
      <.button
        id="results-back-to-rooms"
        navigate={~p"/"}
        variant="secondary"
        size="sm"
        full
        class="text-center"
      >
        {gettext("View other rooms")}
      </.button>
      <.button
        id="results-rematch-button"
        type="button"
        variant="primary"
        size="sm"
        full
        phx-click="restart_match"
        phx-disable-with={gettext("Restarting...")}
        class="text-center"
      >
        {gettext("Play again")}
      </.button>
    </div>
    <p id="results-rematch-note" class="text-center text-sm text-ink-subtle">
      {gettext("\"Play again\" takes everyone back to the room, with scores and ropes reset.")}
    </p>
    """
  end

  attr :owner_username, :string, default: ""

  defp results_waiting_actions(assigns) do
    ~H"""
    <p
      id="results-waiting-status"
      role="status"
      class="flex min-h-12 flex-wrap items-center justify-center gap-2 rounded-md bg-sunken px-4 py-3 text-center text-sm font-extrabold text-ink-muted ring-2 ring-inset ring-line"
    >
      <span class="min-w-0 wrap-anywhere">{results_waiting_label(@owner_username)}</span>
      <span class="forka-dots inline-flex shrink-0 items-center gap-1" aria-hidden="true">
        <i /><i /><i />
      </span>
    </p>
    <.button id="results-back-to-rooms" navigate={~p"/"} variant="link" full>
      {gettext("View other rooms")}
    </.button>
    """
  end

  defp results_waiting_label(name) when is_binary(name) and name != "" do
    gettext("Waiting for %{name} to restart the room", name: name)
  end

  defp results_waiting_label(_name) do
    gettext("Waiting for the host to restart the room")
  end

  defp results_eyebrow_words(%{completed_words: words, total_words: total}) do
    gettext("%{completed} of %{total} words",
      completed: length(words),
      total: total || 0
    )
  end

  # Reuses the existing `"Everyone is out!"` msgid ("Todo mundo caiu!" in default.po).
  defp results_heading(%{status: :game_over}, _leaders, _viewer_id) do
    gettext("Everyone is out!")
  end

  defp results_heading(_match, [%{id: viewer_id, username: name}], viewer_id) do
    gettext("You won, %{name}!", name: name)
  end

  defp results_heading(_match, [%{username: name}], _viewer_id) do
    gettext("%{name} won!", name: name)
  end

  defp results_heading(_match, [_first, _second | _rest], _viewer_id) do
    gettext("Tie for 1st place!")
  end

  defp results_heading(_match, [], _viewer_id) do
    gettext("Results")
  end

  defp winner_subtitle(%{completed_words_count: count, lives: 6}) when count > 0 do
    ngettext(
      "Closed 1 word and finished with an intact rope.",
      "Closed %{count} words and finished with an intact rope.",
      count
    )
  end

  defp winner_subtitle(%{completed_words_count: count}) when count > 0 do
    ngettext("Closed 1 word.", "Closed %{count} words.", count)
  end

  defp winner_subtitle(%{score: score}) do
    gettext("Finished with %{points} points.", points: score)
  end

  defp tie_subtitle([%{score: score} | _] = leaders) do
    names = leaders |> Enum.map(& &1.username) |> format_name_list()
    gettext("%{names} tied with %{points} points.", names: names, points: score)
  end

  defp format_name_list([only]), do: only
  defp format_name_list([a, b]), do: gettext("%{a} and %{b}", a: a, b: b)

  defp format_name_list(names) do
    {leading, [last]} = Enum.split(names, -1)
    gettext("%{a} and %{b}", a: Enum.join(leading, ", "), b: last)
  end

  defp sole_winner_id(%{status: :finished}, [%{id: id}]), do: id
  defp sole_winner_id(_match, _leaders), do: nil

  defp podium_slots(standings) do
    case Enum.take(standings, 3) do
      [first, second, third] -> [second, first, third]
      other -> other
    end
  end

  defp podium_grid_class(1), do: "grid-cols-1 max-w-44"
  defp podium_grid_class(2), do: "grid-cols-2 max-w-xs"
  defp podium_grid_class(_), do: "grid-cols-3 max-w-xl"

  defp podium_height_class(1), do: "h-32 sm:h-36 lg:h-52"
  defp podium_height_class(2), do: "h-24 sm:h-28 lg:h-36"
  defp podium_height_class(_), do: "h-16 sm:h-20 lg:h-28"

  defp podium_fill_class(_entry, true),
    do: "bg-hero-2 text-hero-ink ring-2 ring-inset ring-hero-muted/30"

  defp podium_fill_class(%{status: :dead}, false),
    do: "bg-hero-2 text-hero-ink ring-2 ring-inset ring-hero-muted/30"

  defp podium_fill_class(%{rank: 1}, false), do: "bg-accent text-on-player"

  defp podium_fill_class(%{player_index: idx}, false),
    do: ["text-on-player", podium_player_bg(idx)]

  defp podium_player_bg(1), do: "bg-player-1"
  defp podium_player_bg(2), do: "bg-player-2"
  defp podium_player_bg(3), do: "bg-player-3"
  defp podium_player_bg(4), do: "bg-player-4"
  defp podium_player_bg(5), do: "bg-player-5"
  defp podium_player_bg(_), do: "bg-player-6"
end
