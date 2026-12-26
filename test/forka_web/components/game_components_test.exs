defmodule ForkaWeb.GameComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest
  import ForkaWeb.GameComponents

  setup do
    Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")
    :ok
  end

  describe "rope/1" do
    test "renders tries 6..1 with expected fray count and accessible label" do
      for tries <- [6, 5, 4, 2, 1] do
        html = render_component(&rope/1, %{id: "rope-#{tries}", tries: tries, size: :md})
        doc = LazyHTML.from_fragment(html)
        root = LazyHTML.query(doc, "#rope-#{tries}")

        assert LazyHTML.attribute(root, "role") == ["img"]
        assert LazyHTML.attribute(root, "aria-label") == ["Corda: #{tries} de 6 tentativas"]
        assert LazyHTML.attribute(root, "phx-hook") == ["RopeFeedback"]
        assert LazyHTML.attribute(root, "data-tries") == ["#{tries}"]
        assert LazyHTML.text(root) =~ "#{tries} de 6"

        frays = LazyHTML.query(doc, "path.forka-rope-fray")
        assert Enum.count(frays) == (6 - tries) * 2
      end
    end

    test "renders snapped halves at 0 tries and clamps out-of-bounds values" do
      snapped = render_component(&rope/1, %{tries: -2, size: :sm})
      doc = LazyHTML.from_fragment(snapped)

      assert LazyHTML.attribute(LazyHTML.query(doc, "[role=img]"), "aria-label") == [
               "Corda rompida: sem tentativas"
             ]

      assert LazyHTML.text(doc) =~ "rompida"
      assert Enum.count(LazyHTML.query(doc, "g.forka-rope-snap-l")) == 1
      assert Enum.count(LazyHTML.query(doc, "g.forka-rope-snap-r")) == 1

      clamped_high =
        render_component(&rope/1, %{tries: 99, size: :lg, label: false, on_dark: true})

      high_doc = LazyHTML.from_fragment(clamped_high)

      assert LazyHTML.attribute(LazyHTML.query(high_doc, "[role=img]"), "aria-label") == [
               "Corda: 6 de 6 tentativas"
             ]

      refute LazyHTML.text(high_doc) =~ "6 de 6"
    end

    test "renders Corda.dc.html capsule body, diagonal twists, neck-anchored frays, and data-state for tries 6..1" do
      expected_states = %{
        6 => "intact",
        5 => "frayed",
        4 => "frayed",
        3 => "frayed",
        2 => "frayed",
        1 => "critical"
      }

      for tries <- 6..1//-1 do
        html = render_component(&rope/1, %{tries: tries, size: :md})
        doc = LazyHTML.from_fragment(html)
        root = LazyHTML.query(doc, "span[role=img]")

        assert Enum.count(root) == 1
        assert LazyHTML.attribute(root, "data-tries") == ["#{tries}"]
        assert LazyHTML.attribute(root, "data-state") == [expected_states[tries]]
        assert LazyHTML.attribute(root, "phx-hook") == []

        body = LazyHTML.query(doc, "svg > path.fill-rope.stroke-rope-edge")
        assert Enum.count(body) == 1
        assert LazyHTML.attribute(body, "stroke-width") == ["1.1"]
        [body_d] = LazyHTML.attribute(body, "d")
        assert body_d =~ "M8 7 H50 C56 7 56 "
        assert body_d =~ "H112 A5 5 0 0 1 112 17 H70"
        assert body_d =~ "H8 A5 5 0 0 1 8 7 Z"

        twist_group = LazyHTML.query(doc, "svg > g.stroke-rope-twist")
        assert LazyHTML.attribute(twist_group, "stroke-width") == ["1.2"]
        twist_lines = LazyHTML.query(doc, "svg > g.stroke-rope-twist > line")
        assert Enum.count(twist_lines) == if(tries == 6, do: 20, else: 16)
        assert LazyHTML.attribute(twist_lines, "y1") |> Enum.uniq() == ["16.2"]
        assert LazyHTML.attribute(twist_lines, "y2") |> Enum.uniq() == ["7.8"]

        fray_group = LazyHTML.query(doc, "svg > g.stroke-rope-edge")
        assert LazyHTML.attribute(fray_group, "stroke-width") == ["0.9"]
        frays = LazyHTML.query(doc, "path.forka-rope-fray")
        assert Enum.count(frays) == (6 - tries) * 2
      end

      # Spot-check neck-anchored fray origin coordinates match Corda.dc.html at 5 and 1 tries
      doc5 = LazyHTML.from_fragment(render_component(&rope/1, %{tries: 5}))

      assert LazyHTML.attribute(LazyHTML.query(doc5, "path.forka-rope-fray"), "d") == [
               "M53.0 7.8 q -0.8 -1.7 -1.6 -2.9",
               "M60.0 16.2 q -0.8 2.4 -1.6 4.0"
             ]

      doc1 = LazyHTML.from_fragment(render_component(&rope/1, %{tries: 1}))
      frays1 = LazyHTML.attribute(LazyHTML.query(doc1, "path.forka-rope-fray"), "d")

      assert Enum.take(frays1, 2) == [
               "M53.0 11.0 q -0.8 -2.3 -1.6 -3.9",
               "M54.4 13.0 q -0.8 3.0 -1.6 5.0"
             ]
    end

    test "renders Corda.dc.html jagged snapped halves, 8 twists per half, and 4 torn end fibers per side at 0 tries" do
      html = render_component(&rope/1, %{tries: 0, size: :lg, label: false})
      doc = LazyHTML.from_fragment(html)
      root = LazyHTML.query(doc, "span[role=img]")

      assert LazyHTML.attribute(root, "data-tries") == ["0"]
      assert LazyHTML.attribute(root, "data-state") == ["snapped"]
      assert LazyHTML.attribute(root, "aria-label") == ["Corda rompida: sem tentativas"]
      assert Enum.empty?(LazyHTML.query(doc, "path.forka-rope-fray"))

      left_body = LazyHTML.query(doc, "g.forka-rope-snap-l > path.fill-rope.stroke-rope-edge")

      assert LazyHTML.attribute(left_body, "d") == [
               "M8 7 H54 L56.5 8.8 L54.5 10.4 L57 12 L54.5 13.6 L56.5 15.2 L54 17 H8 A5 5 0 0 1 8 7 Z"
             ]

      assert LazyHTML.attribute(left_body, "stroke-width") == ["1.1"]

      left_twists = LazyHTML.query(doc, "g.forka-rope-snap-l > g.stroke-rope-twist > line")
      assert Enum.count(left_twists) == 8
      assert LazyHTML.attribute(left_twists, "x1") == ~w(10 15 20 25 30 35 40 45)
      assert LazyHTML.attribute(left_twists, "y1") |> Enum.uniq() == ["16.2"]
      assert LazyHTML.attribute(left_twists, "y2") |> Enum.uniq() == ["7.8"]

      left_fibers = LazyHTML.query(doc, "g.forka-rope-snap-l > path.stroke-rope-edge[fill=none]")

      assert LazyHTML.attribute(left_fibers, "d") == [
               "M56 9 L59.5 6.5 M57 12 L61 12.6 M56 15 L59 18 M55 10.5 L58 9.5"
             ]

      assert LazyHTML.attribute(left_fibers, "stroke-width") == ["0.9"]

      right_body = LazyHTML.query(doc, "g.forka-rope-snap-r > path.fill-rope.stroke-rope-edge")

      assert LazyHTML.attribute(right_body, "d") == [
               "M66 7 L63.5 8.8 L65.5 10.4 L63 12 L65.5 13.6 L63.5 15.2 L66 17 H112 A5 5 0 0 0 112 7 Z"
             ]

      assert LazyHTML.attribute(right_body, "stroke-width") == ["1.1"]

      right_twists = LazyHTML.query(doc, "g.forka-rope-snap-r > g.stroke-rope-twist > line")
      assert Enum.count(right_twists) == 8
      assert LazyHTML.attribute(right_twists, "x1") == ~w(70 75 80 85 90 95 100 105)
      assert LazyHTML.attribute(right_twists, "y1") |> Enum.uniq() == ["16.2"]
      assert LazyHTML.attribute(right_twists, "y2") |> Enum.uniq() == ["7.8"]

      right_fibers = LazyHTML.query(doc, "g.forka-rope-snap-r > path.stroke-rope-edge[fill=none]")

      assert LazyHTML.attribute(right_fibers, "d") == [
               "M64 9 L60.5 6.5 M63 12 L59 11.4 M64 15 L61 18 M65 13.5 L62 14.5"
             ]

      assert LazyHTML.attribute(right_fibers, "stroke-width") == ["0.9"]
    end

    test "renders lg/md/sm dimensions, Nunito extrabold labels, danger and dark tones, and label: false" do
      cases = [
        {:lg, "240", "48", "text-lg", 4, "4 de 6", "text-ink-muted"},
        {:md, "132", "26", "text-sm", 4, "4 de 6", "text-ink-muted"},
        {:sm, "52", "13", "text-xs", 3, "3/6", "text-ink-muted"},
        {:lg, "240", "48", "text-lg", 1, "1 de 6", "text-danger-ink"},
        {:sm, "52", "13", "text-xs", 1, "1/6", "text-danger-ink"},
        {:md, "132", "26", "text-sm", 0, "rompida", "text-danger-ink"},
        {:sm, "52", "13", "text-xs", 0, "rompida", "text-danger-ink"}
      ]

      for {size, w, h, text_cls, tries, expected_label, color_cls} <- cases do
        html = render_component(&rope/1, %{tries: tries, size: size})
        doc = LazyHTML.from_fragment(html)
        svg = LazyHTML.query(doc, "svg")
        lbl = LazyHTML.query(doc, "span[role=img] > span")

        assert LazyHTML.attribute(svg, "width") == [w]
        assert LazyHTML.attribute(svg, "height") == [h]
        assert String.trim(LazyHTML.text(lbl)) == expected_label

        [lbl_class] = LazyHTML.attribute(lbl, "class")
        assert lbl_class =~ "font-sans"
        assert lbl_class =~ "font-extrabold"
        refute lbl_class =~ "font-display"
        assert lbl_class =~ "tabular-nums"
        assert lbl_class =~ text_cls
        assert lbl_class =~ color_cls
      end

      # Dark stage/sheet surface keeps readable hero ink even at critical/snapped tries
      dark_doc =
        LazyHTML.from_fragment(render_component(&rope/1, %{tries: 0, size: :md, on_dark: true}))

      [dark_lbl_class] =
        LazyHTML.attribute(LazyHTML.query(dark_doc, "span[role=img] > span"), "class")

      assert dark_lbl_class =~ "text-hero-ink"
      refute dark_lbl_class =~ "text-danger-ink"

      # label: false hides visual counter while preserving aria-label (Eliminado / moment sheets)
      hidden_doc =
        LazyHTML.from_fragment(render_component(&rope/1, %{tries: 0, size: :lg, label: false}))

      assert Enum.empty?(LazyHTML.query(hidden_doc, "span[role=img] > span"))

      assert LazyHTML.attribute(LazyHTML.query(hidden_doc, "span[role=img]"), "aria-label") == [
               "Corda rompida: sem tentativas"
             ]
    end
  end

  describe "word_tiles/1" do
    test "the spoken word is a persistent polite live region" do
      html = render_component(&word_tiles/1, %{letters: [{:found, "c"}, :hidden]})

      matches =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s|p.sr-only[aria-live="polite"][aria-atomic="true"]|)

      assert length(LazyHTML.to_tree(matches)) == 1
    end

    test "groups multi-word phrases, preserves hyphens and accents, and reads sr-only text" do
      letters = [
        {:found, "a"},
        {:found, "r"},
        :hidden,
        {:found, "o"},
        {:found, "-"},
        {:found, "í"},
        {:found, "r"},
        {:found, "i"},
        {:found, "s"},
        {:found, " "},
        {:found, "ç"}
      ]

      html = render_component(&word_tiles/1, %{letters: letters, last_letter: "c"})
      doc = LazyHTML.from_fragment(html)

      sr = LazyHTML.text(LazyHTML.query(doc, ".sr-only"))
      assert sr =~ "Palavra: A, R, oculta, O, -, Í, R, I, S, espaço, Ç"

      word_groups = LazyHTML.query(doc, "div[aria-hidden=true] > div")
      assert Enum.count(word_groups) == 2

      Enum.each(LazyHTML.attribute(word_groups, "class"), fn group_class ->
        assert group_class =~ "max-w-full"
        assert group_class =~ "overflow-x-auto"
      end)

      highlighted = LazyHTML.query(doc, "span.bg-accent.forka-pop")
      assert Enum.count(highlighted) == 1
      assert LazyHTML.text(highlighted) =~ "Ç"
    end

    test "selects tile size automatically based on longest word length" do
      short = List.duplicate(:hidden, 8)
      medium = List.duplicate(:hidden, 10)
      long = List.duplicate(:hidden, 14)

      assert hd(
               LazyHTML.attribute(
                 LazyHTML.query(
                   LazyHTML.from_fragment(render_component(&word_tiles/1, %{letters: short})),
                   "span"
                 ),
                 "class"
               )
             ) =~ "w-8 h-10"

      assert hd(
               LazyHTML.attribute(
                 LazyHTML.query(
                   LazyHTML.from_fragment(render_component(&word_tiles/1, %{letters: medium})),
                   "span"
                 ),
                 "class"
               )
             ) =~ "w-7 h-9"

      assert hd(
               LazyHTML.attribute(
                 LazyHTML.query(
                   LazyHTML.from_fragment(render_component(&word_tiles/1, %{letters: long})),
                   "span"
                 ),
                 "class"
               )
             ) =~ "w-5 h-8"
    end

    test "renders completed state with success tiles" do
      html =
        render_component(&word_tiles/1, %{
          letters: [{:found, "f"}, {:found, "o"}, {:found, "r"}, {:found, "k"}, {:found, "a"}],
          completed: true
        })

      tiles = LazyHTML.query(LazyHTML.from_fragment(html), "span.bg-success-300")
      assert Enum.count(tiles) == 5
    end

    test "wrapped 18-letter single word renders inside one framed word group with a non-hyphen continuation mark between rows" do
      single_18 = List.duplicate(:hidden, 18)
      html = render_component(&word_tiles/1, %{id: "wt-18", letters: single_18, wrap: true})
      doc = LazyHTML.from_fragment(html)

      root = LazyHTML.query(doc, "#wt-18")
      assert LazyHTML.attribute(root, "data-word-count") == ["1"]
      assert hd(LazyHTML.attribute(root, "class")) =~ "@container"

      outer = LazyHTML.query(doc, "#wt-18 > div[aria-hidden=true]")
      [outer_class] = LazyHTML.attribute(outer, "class")
      assert outer_class =~ "gap-x-6"
      assert outer_class =~ "gap-y-4"

      groups = LazyHTML.query(doc, "#wt-18 [data-word-group]")
      assert Enum.count(groups) == 1
      [group_class] = LazyHTML.attribute(groups, "class")
      assert group_class =~ "rounded-md"
      assert group_class =~ "ring-1"
      assert group_class =~ "ring-line"
      assert group_class =~ "@word-18:flex-row"

      rows = LazyHTML.query(doc, "#wt-18 [data-word-group] [data-word-row]")
      assert Enum.count(rows) == 2
      assert hd(LazyHTML.attribute(rows, "class")) =~ "flex-wrap"

      # Non-hyphen continuation SVG appears between wrapped rows (leading row 2), never as a span or "-"
      marks = LazyHTML.query(doc, "#wt-18 [data-word-group] svg[data-word-continuation]")
      assert Enum.count(marks) == 1
      assert LazyHTML.attribute(marks, "aria-hidden") == ["true"]
      assert hd(LazyHTML.attribute(marks, "class")) =~ "@word-18:hidden"
      refute hd(LazyHTML.attribute(marks, "class")) =~ "lg:hidden"
      refute LazyHTML.text(groups) =~ "-"

      # Only letter tiles are <span> elements inside div[aria-hidden=true] (keeps MAX-25 tileCount exact)
      tiles = LazyHTML.query(doc, "#wt-18 div[aria-hidden=true] span")
      assert Enum.count(tiles) == 18

      # Two-word phrase ("computação quântica", 10 + 8): 2 framed groups,
      # the mark only inside the 10-letter word
      phrase = [
        {:found, "c"},
        {:found, "o"},
        {:found, "m"},
        {:found, "p"},
        {:found, "u"},
        {:found, "t"},
        {:found, "a"},
        {:found, "ç"},
        {:found, "ã"},
        {:found, "o"},
        {:found, " "},
        {:found, "q"},
        {:found, "u"},
        {:found, "â"},
        {:found, "n"},
        {:found, "t"},
        {:found, "i"},
        {:found, "c"},
        {:found, "a"}
      ]

      phrase_doc =
        LazyHTML.from_fragment(
          render_component(&word_tiles/1, %{id: "wt-2w", letters: phrase, wrap: true})
        )

      assert LazyHTML.attribute(LazyHTML.query(phrase_doc, "#wt-2w"), "data-word-count") == ["2"]
      assert Enum.count(LazyHTML.query(phrase_doc, "#wt-2w [data-word-group]")) == 2
      # Only the 10-letter word can continue; nothing sits between the two words.
      assert Enum.count(LazyHTML.query(phrase_doc, "#wt-2w [data-word-continuation]")) == 1

      assert Enum.count(
               LazyHTML.query(
                 phrase_doc,
                 "#wt-2w [data-word-group]:first-child [data-word-continuation]"
               )
             ) == 1

      sr = LazyHTML.text(LazyHTML.query(phrase_doc, ".sr-only"))
      assert sr =~ "Ç, Ã, O, espaço, Q, U, Â"
    end
  end

  describe "word_tiles/1 mid-length words on narrow phones" do
    defp wrapped_rows(count) do
      html = render_component(&word_tiles/1, %{id: "wt", letters: hidden(count), wrap: true})
      doc = LazyHTML.from_fragment(html)
      rows = LazyHTML.query(doc, "#wt [data-word-group] [data-word-row]")

      row_sizes =
        Enum.map(rows, fn row -> row |> LazyHTML.query("span") |> Enum.count() end)

      {doc, row_sizes}
    end

    defp hidden(count), do: List.duplicate(:hidden, count)

    test "10-letter word splits in two balanced rows with a hideable mark" do
      {doc, sizes} = wrapped_rows(10)
      assert sizes == [5, 5]

      marks = LazyHTML.query(doc, "#wt svg[data-word-continuation]")
      assert Enum.count(marks) == 1
      assert hd(LazyHTML.attribute(marks, "class")) =~ "@word-10:hidden"
    end

    test "11-letter word stays on one row with no mark" do
      {doc, sizes} = wrapped_rows(11)
      assert sizes == [11]
      assert Enum.empty?(LazyHTML.query(doc, "#wt [data-word-continuation]"))
    end

    test "word that fits on one line gets no continuation mark" do
      {doc, sizes} = wrapped_rows(7)
      assert sizes == [7]
      assert Enum.empty?(LazyHTML.query(doc, "#wt [data-word-continuation]"))
    end

    test "8-letter word at :sm stays on one row with no mark" do
      html =
        render_component(&word_tiles/1, %{id: "wt", letters: hidden(8), size: :sm, wrap: true})

      doc = LazyHTML.from_fragment(html)
      rows = LazyHTML.query(doc, "#wt [data-word-group] [data-word-row]")
      row_sizes = Enum.map(rows, fn row -> row |> LazyHTML.query("span") |> Enum.count() end)

      assert row_sizes == [8]
      assert Enum.empty?(LazyHTML.query(doc, "#wt [data-word-continuation]"))
    end

    test "8-letter board word keeps one row with no mark" do
      letters = "abacates" |> String.graphemes() |> Enum.map(&{:found, &1})
      html = render_component(&word_tiles/1, %{id: "wt", letters: letters, wrap: true})
      doc = LazyHTML.from_fragment(html)
      rows = LazyHTML.query(doc, "#wt [data-word-group] [data-word-row]")
      row_sizes = Enum.map(rows, fn row -> row |> LazyHTML.query("span") |> Enum.count() end)

      assert row_sizes == [8]

      refute hd(LazyHTML.attribute(LazyHTML.query(doc, "#wt [data-word-group]"), "class")) =~
               "@word-8"

      assert Enum.empty?(LazyHTML.query(doc, "#wt [data-word-continuation]"))
    end

    test "two-word answer keeps its gap and has no mark between words" do
      letters =
        List.duplicate({:found, "a"}, 4) ++ [{:found, " "}] ++ List.duplicate({:found, "b"}, 4)

      doc =
        LazyHTML.from_fragment(
          render_component(&word_tiles/1, %{id: "wt", letters: letters, wrap: true})
        )

      assert Enum.count(LazyHTML.query(doc, "#wt [data-word-group]")) == 2
      assert Enum.empty?(LazyHTML.query(doc, "#wt [data-word-continuation]"))
    end

    test "seeded phrase keeps artificial on one row with no mark" do
      letters =
        Enum.map(String.graphemes("inteligência artificial"), fn
          " " -> {:found, " "}
          _ -> :hidden
        end)

      doc =
        LazyHTML.from_fragment(
          render_component(&word_tiles/1, %{id: "wt", letters: letters, wrap: true})
        )

      assert Enum.count(LazyHTML.query(doc, "#wt [data-word-group]")) == 2

      second_group = "#wt [data-word-group]:last-child"
      rows = LazyHTML.query(doc, "#{second_group} [data-word-row]")
      row_sizes = Enum.map(rows, fn row -> row |> LazyHTML.query("span") |> Enum.count() end)

      assert row_sizes == [10]
      assert Enum.empty?(LazyHTML.query(doc, "#{second_group} [data-word-continuation]"))
    end
  end

  describe "word_frame/1" do
    defp frame_doc(attrs) do
      slot = [%{__slot__: :inner_block, inner_block: fn _, _ -> "TILES" end}]

      render_component(
        &word_frame/1,
        Map.merge(%{id: "wf", inner_block: slot}, attrs)
      )
      |> LazyHTML.from_fragment()
    end

    defp classes(node), do: node |> LazyHTML.attribute("class") |> Enum.join(" ")

    test "names the frame with the category and adds a pill for the narrowest phones" do
      doc = frame_doc(%{category: "Animais"})

      legend = LazyHTML.query(doc, "fieldset#wf > legend#wf-category")
      assert String.trim(LazyHTML.text(legend)) == "Animais"
      assert LazyHTML.attribute(legend, "title") == ["Animais"]
      assert classes(legend) =~ "max-xs:sr-only"
      assert classes(legend) =~ "truncate"

      pill = LazyHTML.query(doc, "fieldset#wf #wf-category-pill")
      assert LazyHTML.attribute(pill, "aria-hidden") == ["true"]
      assert LazyHTML.attribute(pill, "title") == ["Animais"]
      assert classes(pill) =~ "xs:hidden"
      assert String.trim(LazyHTML.text(pill)) == "Animais"

      frame = LazyHTML.query(doc, "fieldset#wf")
      assert classes(frame) =~ "max-xs:border-0"
      assert LazyHTML.text(frame) =~ "TILES"
    end

    test "without a category, shows only the word" do
      doc = frame_doc(%{})

      assert Enum.count(LazyHTML.query(doc, "fieldset#wf")) == 1
      assert Enum.empty?(LazyHTML.query(doc, "#wf-category"))
      assert Enum.empty?(LazyHTML.query(doc, "#wf-category-pill"))
      assert LazyHTML.text(LazyHTML.query(doc, "fieldset#wf")) =~ "TILES"
    end

    test "puts the hint after the word with a spoken label, and keeps the category the same" do
      hint_text = "Mamífero que come formigas"
      with_hint = frame_doc(%{category: "Animais", hint: hint_text})
      without_hint = frame_doc(%{category: "Animais"})

      hint = LazyHTML.query(with_hint, "fieldset#wf p#wf-hint")
      assert hint |> LazyHTML.text() |> String.split() |> Enum.join(" ") == "Dica: #{hint_text}"
      assert String.trim(LazyHTML.text(LazyHTML.query(hint, ".sr-only"))) == "Dica:"

      assert Enum.count(LazyHTML.query(hint, ~s|[aria-hidden="true"] .hero-light-bulb-micro|)) ==
               1

      frame_text = LazyHTML.text(LazyHTML.query(with_hint, "fieldset#wf"))
      {tiles_at, _} = :binary.match(frame_text, "TILES")
      {hint_at, _} = :binary.match(frame_text, hint_text)
      assert tiles_at < hint_at

      assert Enum.empty?(LazyHTML.query(without_hint, "#wf-hint"))

      live = ~s|fieldset#wf #wf-hint-live[aria-live="polite"][aria-atomic="true"]|
      assert Enum.count(LazyHTML.query(with_hint, "#{live} p#wf-hint")) == 1
      assert String.trim(LazyHTML.text(LazyHTML.query(without_hint, live))) == ""
      assert Enum.count(LazyHTML.query(without_hint, live)) == 1

      for selector <- ["#wf-category", "#wf-category-pill"] do
        assert LazyHTML.to_html(LazyHTML.query(with_hint, selector)) ==
                 LazyHTML.to_html(LazyHTML.query(without_hint, selector))
      end
    end
  end

  describe "letter_key/1" do
    test "renders free, correct, wrong, and waiting states with aria-labels" do
      free_doc = LazyHTML.from_fragment(render_component(&letter_key/1, %{letter: "a"}))
      free_btn = LazyHTML.query(free_doc, "button")
      assert LazyHTML.attribute(free_btn, "aria-label") == ["A"]
      assert LazyHTML.attribute(free_btn, "disabled") == []

      ok_doc =
        LazyHTML.from_fragment(render_component(&letter_key/1, %{letter: "e", state: :correct}))

      ok_btn = LazyHTML.query(ok_doc, "button")
      assert LazyHTML.attribute(ok_btn, "aria-label") == ["E, certa"]
      assert LazyHTML.attribute(ok_btn, "disabled") == [""]

      bad_doc =
        LazyHTML.from_fragment(render_component(&letter_key/1, %{letter: "x", state: :wrong}))

      bad_btn = LazyHTML.query(bad_doc, "button")
      assert LazyHTML.attribute(bad_btn, "aria-label") == ["X, errada"]
      assert LazyHTML.attribute(bad_btn, "disabled") == [""]

      wait_doc =
        LazyHTML.from_fragment(render_component(&letter_key/1, %{letter: "b", waiting: true}))

      assert LazyHTML.attribute(LazyHTML.query(wait_doc, "button"), "disabled") == [""]
    end

    test "uses text-lg on md keys and passes aria-describedby through" do
      html =
        render_component(&letter_key/1, %{
          letter: "m",
          waiting: true,
          "aria-describedby": "kb-1-wait-note"
        })

      doc = LazyHTML.from_fragment(html)
      btn = LazyHTML.query(doc, "button")
      assert LazyHTML.attribute(btn, "aria-label") == ["M"]
      assert LazyHTML.attribute(btn, "aria-describedby") == ["kb-1-wait-note"]
      assert LazyHTML.attribute(btn, "disabled") == [""]
      assert hd(LazyHTML.attribute(btn, "class")) =~ "min-h-12 text-lg"
    end
  end

  describe "keyboard/1" do
    test "renders 26 A-Z keys, supports Guess structs and maps, and handles waiting state" do
      guesses = [%{letter: "a", correct?: true}, %{letter: "z", correct?: false}]

      html =
        render_component(&keyboard/1, %{
          id: "kb-1",
          guesses: guesses,
          waiting: true,
          wait_message: "Aguarde: vez de Bruno"
        })

      doc = LazyHTML.from_fragment(html)
      root = LazyHTML.query(doc, "#kb-1")
      assert LazyHTML.attribute(root, "phx-hook") == ["GameKeyboard"]
      assert LazyHTML.attribute(root, "data-disabled") == ["true"]
      assert hd(LazyHTML.attribute(root, "class")) =~ "@container"
      grid_class = hd(LazyHTML.attribute(LazyHTML.query(doc, "#kb-1 > div.grid"), "class"))
      assert grid_class =~ "grid-cols-6"
      assert grid_class =~ "gap-1"
      assert grid_class =~ "@kb-7:grid-cols-7"
      assert grid_class =~ "@kb-13:grid-cols-13"
      assert grid_class =~ "@kb-13:gap-2"
      refute grid_class =~ "md:grid-cols-13"
      assert LazyHTML.text(doc) =~ "Aguarde: vez de Bruno"

      keys = LazyHTML.query(doc, "button[data-letter]")
      assert Enum.count(keys) == 26
      assert LazyHTML.attribute(keys, "data-letter") == Forka.WordText.supported_letters()

      assert LazyHTML.attribute(LazyHTML.query(doc, ~s|button[data-letter="A"]|), "aria-label") ==
               ["A, certa"]

      assert LazyHTML.attribute(LazyHTML.query(doc, ~s|button[data-letter="Z"]|), "aria-label") ==
               ["Z, errada"]

      assert LazyHTML.attribute(LazyHTML.query(doc, ~s|button[data-letter="M"]|), "disabled") == [
               ""
             ]

      map_html =
        render_component(&keyboard/1, %{
          id: "kb-2",
          guesses: %{"c" => :correct}
        })

      map_doc = LazyHTML.from_fragment(map_html)

      assert LazyHTML.attribute(
               LazyHTML.query(map_doc, ~s|button[data-letter="C"]|),
               "aria-label"
             ) == ["C, certa"]

      assert LazyHTML.attribute(LazyHTML.query(map_doc, ~s|button[data-letter="D"]|), "disabled") ==
               []
    end

    test "matches the design section landmark, phone trailing wait slot, desktop helper note, and aria-describedby" do
      guesses = %{"A" => :correct, "Z" => :wrong}

      # Waiting state (PartidaOutro.dc.html + PartidaDesktopOutro.dc.html)
      wait_html =
        render_component(&keyboard/1, %{
          id: "kb-wait",
          guesses: guesses,
          waiting: true,
          wait_message: "Aguarde sua vez. As letras de bruno aparecem aqui ao vivo.",
          phone_wait_message: "Aguarde sua vez",
          desktop_note: "Aguarde sua vez. As letras de bruno aparecem aqui ao vivo."
        })

      wait_doc = LazyHTML.from_fragment(wait_html)
      section = LazyHTML.query(wait_doc, "section#kb-wait")
      assert Enum.count(section) == 1
      assert LazyHTML.attribute(section, "aria-label") == ["Letras"]
      assert LazyHTML.attribute(section, "phx-hook") == ["GameKeyboard"]
      assert LazyHTML.attribute(section, "data-disabled") == ["true"]

      sr_note = LazyHTML.query(wait_doc, "#kb-wait-wait-note")
      assert LazyHTML.attribute(sr_note, "aria-live") == ["polite"]
      assert hd(LazyHTML.attribute(sr_note, "class")) =~ "sr-only"

      assert LazyHTML.text(sr_note) =~
               "Aguarde sua vez. As letras de bruno aparecem aqui ao vivo."

      # Phone trailing slot sits inside the grid; hidden at @kb-13
      phone_slot = LazyHTML.query(wait_doc, "#kb-wait > div.grid > p[data-keyboard-phone-wait]")
      assert Enum.count(phone_slot) == 1
      assert LazyHTML.attribute(phone_slot, "aria-hidden") == ["true"]
      assert hd(LazyHTML.attribute(phone_slot, "class")) =~ "col-span-4"
      assert hd(LazyHTML.attribute(phone_slot, "class")) =~ "@kb-7:col-span-2"
      assert hd(LazyHTML.attribute(phone_slot, "class")) =~ "@kb-13:hidden"
      assert LazyHTML.text(phone_slot) =~ "Aguarde sua vez"

      # Desktop note sits below the grid; shown at @kb-13
      desktop_note = LazyHTML.query(wait_doc, "#kb-wait > p[data-keyboard-desktop-note]")
      assert Enum.count(desktop_note) == 1
      assert hd(LazyHTML.attribute(desktop_note, "class")) =~ "hidden"
      assert hd(LazyHTML.attribute(desktop_note, "class")) =~ "@kb-13:block"

      assert LazyHTML.text(desktop_note) =~
               "Aguarde sua vez. As letras de bruno aparecem aqui ao vivo."

      # Free waiting key links to sr_note via aria-describedby; used keys keep certa/errada without describedby
      m_btn = LazyHTML.query(wait_doc, ~s|button[data-letter="M"]|)
      assert LazyHTML.attribute(m_btn, "disabled") == [""]
      assert LazyHTML.attribute(m_btn, "aria-label") == ["M"]
      assert LazyHTML.attribute(m_btn, "aria-describedby") == ["kb-wait-wait-note"]

      a_btn = LazyHTML.query(wait_doc, ~s|button[data-letter="A"]|)
      assert LazyHTML.attribute(a_btn, "aria-label") == ["A, certa"]
      assert LazyHTML.attribute(a_btn, "aria-describedby") == []

      z_btn = LazyHTML.query(wait_doc, ~s|button[data-letter="Z"]|)
      assert LazyHTML.attribute(z_btn, "aria-label") == ["Z, errada"]
      assert LazyHTML.attribute(z_btn, "aria-describedby") == []

      # Active turn state (Partida.dc.html + PartidaDesktop.dc.html)
      active_html =
        render_component(&keyboard/1, %{
          id: "kb-turn",
          guesses: guesses,
          waiting: false,
          desktop_note:
            "Clique numa letra ou digite no teclado. Acentos e Ç contam como a letra base."
        })

      active_doc = LazyHTML.from_fragment(active_html)

      assert LazyHTML.attribute(LazyHTML.query(active_doc, "section#kb-turn"), "data-disabled") ==
               ["false"]

      assert Enum.empty?(LazyHTML.query(active_doc, "#kb-turn-wait-note"))
      assert Enum.empty?(LazyHTML.query(active_doc, "[data-keyboard-phone-wait]"))

      active_m = LazyHTML.query(active_doc, ~s|button[data-letter="M"]|)
      assert LazyHTML.attribute(active_m, "disabled") == []
      assert LazyHTML.attribute(active_m, "aria-describedby") == []

      active_note = LazyHTML.query(active_doc, "[data-keyboard-desktop-note]")
      assert LazyHTML.text(active_note) =~ "Clique numa letra ou digite no teclado."
    end
  end

  describe "turn_order_draw/1" do
    test "renders full drawn order in server markup with CSS stagger, zero scripts, and reduced-motion rule" do
      match = %Forka.Games.MatchView{
        id: "game-1",
        name: "Noite de palavras",
        status: :playing,
        max_players: 4,
        player_count: 2,
        players: [
          %{id: "p2", username: "bruno", score: 0, lives: 6, status: :alive},
          %{id: "p1", username: "lia", score: 0, lives: 6, status: :alive}
        ],
        category_names: ["Clima"],
        total_words: 4,
        word_number: 1,
        current_word_letters: [:hidden, :hidden],
        current_word_clue: %{category: "Clima", hint: nil},
        current_word_letter_count: 2,
        current_player_id: "p2",
        current_player_username: "bruno",
        your_turn?: false,
        viewer_lives: 6,
        viewer_status: :alive
      }

      html = render_component(&turn_order_draw/1, %{match: match, viewer_id: "p1"})
      doc = LazyHTML.from_fragment(html)

      assert Enum.count(LazyHTML.query(doc, "#match-draw-stage")) == 1
      assert Enum.empty?(LazyHTML.query(doc, "script"))
      assert LazyHTML.text(LazyHTML.query(doc, "#match-draw-heading")) =~ "Sorteando a ordem"

      assert LazyHTML.text(LazyHTML.query(doc, "#match-draw-subtitle")) =~
               "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."

      refute html =~ "Fase 2"
      refute html =~ "Quem fechar uma palavra começa a próxima"

      slot1 = LazyHTML.query(doc, "#match-draw-slot-1")
      slot2 = LazyHTML.query(doc, "#match-draw-slot-2")
      assert LazyHTML.text(slot1) =~ "1º"
      assert LazyHTML.text(slot1) =~ "bruno"
      assert LazyHTML.text(slot1) =~ "começa a 1ª palavra"
      refute LazyHTML.text(slot1) =~ "você"
      assert LazyHTML.attribute(slot1, "class") |> hd() =~ "forka-draw-rise"
      assert LazyHTML.attribute(slot1, "class") |> hd() =~ "forka-rise-1"
      assert LazyHTML.attribute(slot1, "class") |> hd() =~ "border-hero"
      refute LazyHTML.attribute(slot1, "class") |> hd() =~ "border-night-"

      assert LazyHTML.text(slot2) =~ "2º"
      assert LazyHTML.text(slot2) =~ "lia"
      assert LazyHTML.text(slot2) =~ "você"
      refute LazyHTML.text(slot2) =~ "começa a 1ª palavra"
      assert LazyHTML.attribute(slot2, "class") |> hd() =~ "forka-rise-2"

      assert LazyHTML.text(LazyHTML.query(doc, "#draw-continue-button")) =~ "Bora jogar!"

      assert LazyHTML.text(LazyHTML.query(doc, "#match-draw-summary")) =~
               "2 jogadores · 4 palavras · Clima"

      # CSS reduced-motion rule disables .forka-draw-rise animation and delay
      css = File.read!("assets/css/app.css")
      assert css =~ ".forka-rise-1"
      assert css =~ ".forka-rise-6"
      assert css =~ ".forka-draw-rise"

      assert css =~
               ~r/@media \(prefers-reduced-motion: reduce\)[\s\S]*\.forka-draw-rise[\s\S]*animation:\s*none !important/
    end
  end

  describe "player_card/1" do
    test "renders single responsive player item with avatar, name, score, ropes, and active turn marker" do
      player = %{id: "p1", username: "bruno", score: 150, lives: 5, status: :alive}

      html =
        render_component(&player_card/1, %{
          player: player,
          position: 1,
          is_current?: true,
          is_viewer?: true,
          playing?: true
        })

      doc = LazyHTML.from_fragment(html)
      item = LazyHTML.query(doc, "#match-player-p1")
      assert Enum.count(item) == 1
      assert LazyHTML.attribute(item, "data-turn-position") == ["1"]
      assert LazyHTML.attribute(item, "aria-current") == ["true"]
      assert hd(LazyHTML.attribute(item, "class")) =~ "ring-brand"
      assert LazyHTML.text(item) =~ "bruno"
      assert LazyHTML.text(item) =~ "150 pts"
      assert LazyHTML.text(item) =~ "Na vez"
      assert Enum.count(LazyHTML.query(doc, "#match-player-rope-sm-p1")) == 1
      assert Enum.count(LazyHTML.query(doc, "#match-player-rope-md-p1")) == 1

      # Eliminated player shows "Fora" badge and no intact rope
      out_player = %{id: "p2", username: "lia", score: 40, lives: 0, status: :dead}

      out_doc =
        LazyHTML.from_fragment(
          render_component(&player_card/1, %{
            player: out_player,
            position: 2,
            is_current?: false,
            is_viewer?: false,
            playing?: true
          })
        )

      out_item = LazyHTML.query(out_doc, "#match-player-p2")
      assert LazyHTML.attribute(out_item, "aria-current") == ["false"]
      assert LazyHTML.text(out_item) =~ "40 pts"
      assert LazyHTML.text(out_item) =~ "Fora"
      assert Enum.empty?(LazyHTML.query(out_doc, "#match-player-rope-sm-p2"))
    end

    test "eliminated player card shows locked-score indicator and sr-only label alongside Fora badge" do
      out_player = %{id: "p2", username: "duda", score: 40, lives: 0, status: :dead}

      doc =
        LazyHTML.from_fragment(
          render_component(&player_card/1, %{
            player: out_player,
            position: 2,
            is_current?: false,
            is_viewer?: false,
            playing?: true
          })
        )

      score_el = LazyHTML.query(doc, "#match-player-score-p2")
      assert LazyHTML.text(score_el) =~ "40 pts"
      assert LazyHTML.text(score_el) =~ "pontos travados"
      assert Enum.count(LazyHTML.query(score_el, ".hero-lock-closed-micro")) == 1
      assert LazyHTML.text(LazyHTML.query(doc, "#match-player-p2")) =~ "Fora"
    end

    test "out_for_word player card shows badge without lock icon" do
      sat_out = %{id: "p2", username: "duda", score: 40, lives: 0, status: :out_for_word}

      doc =
        LazyHTML.from_fragment(
          render_component(&player_card/1, %{
            player: sat_out,
            position: 2,
            is_current?: false,
            is_viewer?: false,
            playing?: true
          })
        )

      card = LazyHTML.query(doc, "#match-player-p2")
      score_el = LazyHTML.query(doc, "#match-player-score-p2")
      assert LazyHTML.text(card) =~ "Fora desta palavra"
      assert LazyHTML.text(score_el) =~ "40 pts"
      refute LazyHTML.text(score_el) =~ "pontos travados"
      assert Enum.empty?(LazyHTML.query(score_el, ".hero-lock-closed-micro"))
      assert Enum.empty?(LazyHTML.query(doc, "#match-player-rope-sm-p2"))
    end

    test "DONE-3: an offline player's card shows the sem conexão badge under the rope" do
      player = %{
        id: "p2",
        username: String.duplicate("W", 18),
        score: 30,
        lives: 4,
        status: :alive
      }

      doc =
        LazyHTML.from_fragment(
          render_component(&player_card/1, %{
            player: player,
            position: 2,
            is_current?: false,
            is_viewer?: false,
            playing?: true,
            offline?: true
          })
        )

      badge = LazyHTML.query(doc, "#match-player-p2 #match-player-offline-p2")
      assert Enum.count(badge) == 1
      assert LazyHTML.text(badge) =~ "sem conexão"
      assert Enum.count(LazyHTML.query(badge, ".hero-signal-slash-micro")) == 1
      assert Enum.count(LazyHTML.query(doc, "#match-player-rope-sm-p2")) == 1
    end

    test "DONE-3: a card shows no offline badge unless offline? is set" do
      player = %{id: "p2", username: "lia", score: 30, lives: 4, status: :alive}

      doc =
        LazyHTML.from_fragment(
          render_component(&player_card/1, %{
            player: player,
            position: 2,
            is_current?: false,
            is_viewer?: false,
            playing?: true
          })
        )

      assert Enum.empty?(LazyHTML.query(doc, "#match-player-offline-p2"))
    end

    test "DONE-3: an out-for-word player who is offline shows both badges, out first" do
      player = %{id: "p2", username: "lia", score: 30, lives: 0, status: :out_for_word}

      doc =
        LazyHTML.from_fragment(
          render_component(&player_card/1, %{
            player: player,
            position: 2,
            is_current?: false,
            is_viewer?: false,
            playing?: true,
            offline?: true
          })
        )

      assert Enum.count(LazyHTML.query(doc, "#match-player-offline-p2")) == 1

      assert LazyHTML.text(LazyHTML.query(doc, "#match-player-p2")) =~
               ~r/Fora desta palavra.*sem conexão/s
    end
  end

  describe "turn_banner/1" do
    test "renders h1 turn heading for viewer turn and avatar plus waiting dots for another player's turn" do
      base = %Forka.Games.MatchView{
        id: "g1",
        name: "Sala",
        status: :playing,
        max_players: 4,
        player_count: 2,
        players: [
          %{id: "p1", username: "bruno", score: 0, lives: 6, status: :alive},
          %{id: "p2", username: "lia", score: 0, lives: 6, status: :alive}
        ],
        category_names: ["Clima"],
        total_words: 4,
        word_number: 1,
        current_word_letters: [:hidden],
        current_word_clue: %{category: "Clima", hint: nil},
        current_word_letter_count: 1,
        current_player_id: "p1",
        current_player_username: "bruno",
        your_turn?: true,
        viewer_lives: 6,
        viewer_status: :alive
      }

      my_doc = LazyHTML.from_fragment(render_component(&turn_banner/1, %{match: base}))
      assert LazyHTML.text(LazyHTML.query(my_doc, "h1#match-turn-heading")) =~ "Sua vez, bruno!"

      assert LazyHTML.attribute(LazyHTML.query(my_doc, "h1#match-turn-heading"), "aria-live") == [
               "polite"
             ]

      assert Enum.empty?(LazyHTML.query(my_doc, ".forka-dots"))

      other_doc =
        LazyHTML.from_fragment(
          render_component(&turn_banner/1, %{match: %{base | your_turn?: false}})
        )

      assert LazyHTML.text(LazyHTML.query(other_doc, "h1#match-turn-heading")) =~ "Vez de bruno"
      assert Enum.count(LazyHTML.query(other_doc, ".forka-dots")) == 1
    end

    test "shows watching copy for eliminated viewer" do
      base = %Forka.Games.MatchView{
        id: "g1",
        name: "Sala",
        status: :playing,
        max_players: 4,
        player_count: 2,
        players: [
          %{id: "p1", username: "bruno", score: 50, lives: 4, status: :alive},
          %{id: "p2", username: "duda", score: 40, lives: 0, status: :dead}
        ],
        category_names: ["Clima"],
        total_words: 4,
        word_number: 1,
        current_word_letters: [:hidden],
        current_word_clue: %{category: "Clima", hint: nil},
        current_word_letter_count: 1,
        current_player_id: "p1",
        current_player_username: "bruno",
        your_turn?: false,
        viewer_lives: 0,
        viewer_status: :dead
      }

      watching_doc = LazyHTML.from_fragment(render_component(&turn_banner/1, %{match: base}))

      assert LazyHTML.text(LazyHTML.query(watching_doc, "h1#match-turn-heading")) =~
               "Você está assistindo · vez de bruno"
    end

    test "shows Todo mundo caiu! on :game_over" do
      match = %Forka.Games.MatchView{
        id: "g1",
        name: "Sala",
        status: :game_over,
        max_players: 4,
        player_count: 2,
        players: [
          %{id: "p1", username: "bruno", score: 50, lives: 0, status: :dead},
          %{id: "p2", username: "duda", score: 40, lives: 0, status: :dead}
        ],
        category_names: ["Clima"],
        total_words: 4,
        word_number: nil,
        current_word_letters: [],
        current_word_clue: %{category: nil, hint: nil},
        current_word_letter_count: 0,
        current_player_id: nil,
        current_player_username: nil,
        your_turn?: false,
        viewer_lives: 0,
        viewer_status: :dead
      }

      doc = LazyHTML.from_fragment(render_component(&turn_banner/1, %{match: match}))

      assert LazyHTML.text(LazyHTML.query(doc, "h1#match-turn-heading")) =~ "Todo mundo caiu!"
    end

    test "turn_banner/1 shows Partida terminada on :finished" do
      match = %Forka.Games.MatchView{
        id: "g1",
        name: "Sala",
        status: :finished,
        max_players: 4,
        player_count: 2,
        players: [
          %{id: "p1", username: "bruno", score: 50, lives: 6, status: :alive},
          %{id: "p2", username: "duda", score: 40, lives: 5, status: :alive}
        ],
        category_names: ["Clima"],
        total_words: 4,
        word_number: nil,
        current_word_letters: [],
        current_word_clue: %{category: nil, hint: nil},
        current_word_letter_count: 0,
        current_player_id: nil,
        current_player_username: nil,
        your_turn?: false,
        viewer_lives: 6,
        viewer_status: :alive
      }

      Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")
      pt_doc = LazyHTML.from_fragment(render_component(&turn_banner/1, %{match: match}))
      assert LazyHTML.text(LazyHTML.query(pt_doc, "h1#match-turn-heading")) =~ "Partida terminada"

      Gettext.put_locale(ForkaWeb.Gettext, "en")
      en_doc = LazyHTML.from_fragment(render_component(&turn_banner/1, %{match: match}))
      assert LazyHTML.text(LazyHTML.query(en_doc, "h1#match-turn-heading")) =~ "Match finished"
    end
  end

  describe "word_tiles/1 on_dark" do
    test "wrapped completed tiles on dark hero stage use hero-2 surface and hero-muted continuation mark" do
      letters = "desenvolvimentista" |> String.graphemes() |> Enum.map(&{:found, &1})

      html =
        render_component(&word_tiles/1, %{
          id: "wt-dark-18",
          letters: letters,
          completed: true,
          wrap: true,
          on_dark: true
        })

      doc = LazyHTML.from_fragment(html)
      group = LazyHTML.query(doc, "#wt-dark-18 [data-word-group]")
      [group_class] = LazyHTML.attribute(group, "class")
      assert group_class =~ "bg-hero-2/70"
      refute group_class =~ "bg-surface/70"

      mark = LazyHTML.query(doc, "#wt-dark-18 svg[data-word-continuation]")
      assert Enum.count(mark) == 1
      assert hd(LazyHTML.attribute(mark, "class")) =~ "text-hero-muted"

      tiles = LazyHTML.query(doc, "#wt-dark-18 span.bg-success-300")
      assert Enum.count(tiles) == 18
    end
  end

  describe "keyboard/1 word_number" do
    test "every letter key names the word it guesses on" do
      html = render_component(&keyboard/1, %{id: "kb-word", word_number: 2})
      doc = LazyHTML.from_fragment(html)

      keys = LazyHTML.query(doc, "#kb-word button[data-letter]")
      assert Enum.count(keys) == 26
      assert Enum.uniq(LazyHTML.attribute(keys, "phx-value-word")) == ["2"]

      no_word_html = render_component(&keyboard/1, %{id: "kb-no-word"})
      no_word_doc = LazyHTML.from_fragment(no_word_html)
      assert Enum.empty?(LazyHTML.query(no_word_doc, "#kb-no-word button[phx-value-word]"))
    end
  end

  describe "word_complete_stage/1" do
    defp sample_completion(overrides \\ %{}) do
      Map.merge(
        %{
          tick: 7,
          word: "sinfônico",
          letters: "sinfônico" |> String.graphemes() |> Enum.map(&{:found, &1}),
          category: "Música",
          letter: "C",
          letter_count: 9,
          letter_points: 10,
          bonus_points: 90,
          total_points: 100,
          closer_id: "p1",
          closer_username: "lia",
          closer_position: 1,
          closer_score: 150,
          rope_renewed?: true,
          next_player_id: "p2",
          next_player_username: "caio",
          next_player_position: 2,
          next_order: [
            %{id: "p2", username: "caio", position: 2},
            %{id: "p3", username: "bruno", position: 3},
            %{id: "p4", username: "duda", position: 4},
            %{id: "p1", username: "lia", position: 1}
          ],
          next_word_number: 2,
          total_words: 8,
          final_word?: false
        },
        overrides
      )
    end

    test "renders Cura.dc.html dialog with sticker, final letter, completed tiles, renewed rope, score breakdown, and closer-starts-next" do
      html = render_component(&word_complete_stage/1, %{completion: sample_completion()})
      doc = LazyHTML.from_fragment(html)

      root = LazyHTML.query(doc, "#match-word-complete-stage")
      dialog = LazyHTML.query(doc, ~s|#match-word-complete-stage [role="dialog"]|)
      container = LazyHTML.query(doc, "#match-word-complete-stage-container")

      assert LazyHTML.attribute(dialog, "aria-modal") == ["true"]
      assert LazyHTML.attribute(dialog, "aria-labelledby") == ["word-complete-heading"]
      assert LazyHTML.attribute(dialog, "aria-describedby") == ["word-complete-subtitle"]
      assert hd(LazyHTML.attribute(dialog, "class")) =~ "items-end"
      assert Enum.count(LazyHTML.query(doc, "#match-word-complete-stage-bg")) == 1
      assert LazyHTML.attribute(container, "phx-key") == ["escape"]
      refute Enum.empty?(LazyHTML.attribute(container, "phx-click-away"))
      refute Enum.empty?(LazyHTML.attribute(container, "phx-window-keydown"))
      assert Enum.count(LazyHTML.query(doc, "#match-word-complete-stage button")) == 1

      # Opening moves focus to the continue button; closing hands it to the turn heading
      [on_mount] = LazyHTML.attribute(root, "phx-mounted")
      assert on_mount =~ "focus"
      assert on_mount =~ "#word-complete-continue-button"
      [on_remove] = LazyHTML.attribute(root, "phx-remove")
      assert on_remove =~ "focus"
      assert on_remove =~ "#match-turn-heading"
      [on_cancel] = LazyHTML.attribute(root, "data-cancel")
      assert on_cancel =~ "dismiss_word_completion"

      # No live region is inserted with the dialog (MatchLive owns a persistent one)
      assert Enum.empty?(LazyHTML.query(doc, ~s|#match-word-complete-stage [role="status"]|))

      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-gain")) =~ "+100 pts"
      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-heading")) =~ "Palavra completa!"

      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-subtitle")) =~
               "lia acertou o C e fechou a palavra."

      assert Enum.count(LazyHTML.query(doc, "#word-complete-word-tiles span.bg-success-300")) == 9

      heal = LazyHTML.query(doc, "#word-complete-heal-card")
      assert LazyHTML.text(heal) =~ "Cura!"
      assert LazyHTML.text(heal) =~ "lia ganhou uma corda nova"

      assert LazyHTML.attribute(LazyHTML.query(doc, "#word-complete-rope-md"), "data-tries") == [
               "6"
             ]

      assert LazyHTML.attribute(LazyHTML.query(doc, "#word-complete-rope-lg"), "data-tries") == [
               "6"
             ]

      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-letter-points")) =~ "+10"
      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-letter-points")) =~ "letra C"
      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-bonus-points")) =~ "+90"

      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-bonus-points")) =~
               "bônus, 9 letras"

      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-closer-total")) =~ "150"
      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-closer-total")) =~ "total de lia"

      next_box = LazyHTML.query(doc, "#word-complete-next-word")

      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-next-heading")) =~
               "Próxima palavra, nova ordem"

      assert LazyHTML.text(LazyHTML.query(doc, "#word-complete-next-opener")) =~
               "caio começa a próxima"

      assert LazyHTML.text(next_box) =~ "Palavra 2 de 8."
      refute LazyHTML.text(next_box) =~ "Quem fecha a palavra abre a seguinte."
      refute LazyHTML.text(next_box) =~ "Fase 2"

      order_items = LazyHTML.query(doc, "#word-complete-next-order > li")
      assert Enum.count(order_items) == 4

      assert LazyHTML.attribute(order_items, "id") == [
               "word-complete-order-p2",
               "word-complete-order-p3",
               "word-complete-order-p4",
               "word-complete-order-p1"
             ]

      assert LazyHTML.attribute(order_items, "data-next-opener") == [
               "true",
               "false",
               "false",
               "false"
             ]

      assert hd(
               LazyHTML.attribute(
                 LazyHTML.query(doc, "#word-complete-order-p2 span.rounded-full"),
                 "class"
               )
             ) =~
               "ring-brand"

      assert Enum.empty?(LazyHTML.query(doc, "#word-complete-final-note"))

      btn = LazyHTML.query(doc, "#word-complete-continue-button")
      assert LazyHTML.attribute(btn, "type") == ["button"]
      assert LazyHTML.attribute(btn, "phx-click") == ["dismiss_word_completion"]
      assert LazyHTML.text(btn) =~ "Próxima palavra"
    end

    test "tells the viewer the tries they got back, in both languages and in the dialog's description" do
      for {locale, count, sentence} <- [
            {"pt_BR", 1, "Você recuperou 1 tentativa."},
            {"pt_BR", 2, "Você recuperou 2 tentativas."},
            {"en", 1, "You got 1 try back."},
            {"en", 2, "You got 2 tries back."}
          ] do
        Gettext.put_locale(ForkaWeb.Gettext, locale)

        doc =
          (&word_complete_stage/1)
          |> render_component(%{completion: sample_completion(), tries_restored: count})
          |> LazyHTML.from_fragment()

        line = LazyHTML.query(doc, "p#word-complete-tries-restored")
        assert line |> LazyHTML.text() |> String.trim() == sentence

        assert doc
               |> LazyHTML.query(~s|#match-word-complete-stage [role="dialog"]|)
               |> LazyHTML.attribute("aria-describedby") ==
                 ["word-complete-subtitle word-complete-tries-restored"]
      end
    end

    test "says nothing about tries to a viewer who got none back" do
      doc =
        (&word_complete_stage/1)
        |> render_component(%{completion: sample_completion(), tries_restored: 0})
        |> LazyHTML.from_fragment()

      assert Enum.empty?(LazyHTML.query(doc, "#word-complete-tries-restored"))
      refute LazyHTML.text(doc) =~ "recuperou"

      assert doc
             |> LazyHTML.query(~s|#match-word-complete-stage [role="dialog"]|)
             |> LazyHTML.attribute("aria-describedby") == ["word-complete-subtitle"]
    end

    test "renders final-word variant with Ver placar final CTA and no closer-starts-next box" do
      html =
        render_component(&word_complete_stage/1, %{
          completion:
            sample_completion(%{
              final_word?: true,
              next_word_number: nil,
              next_player_id: nil,
              next_player_username: nil,
              next_player_position: nil,
              next_order: []
            })
        })

      doc = LazyHTML.from_fragment(html)
      assert Enum.empty?(LazyHTML.query(doc, "#word-complete-next-word"))
      assert Enum.empty?(LazyHTML.query(doc, "#word-complete-next-order"))

      final_note = LazyHTML.text(LazyHTML.query(doc, "#word-complete-final-note"))
      assert final_note =~ "Última palavra da partida!"

      # An earlier word may have ended unsolved, so the note never claims every word was completed.
      refute final_note =~ "Todas as palavras foram concluídas"

      btn = LazyHTML.query(doc, "#word-complete-continue-button")
      assert LazyHTML.text(btn) =~ "Ver placar final"
    end

    test "splits 8-letter word into 4+4 rows with @word-8 mark" do
      letters = "elefante" |> String.graphemes() |> Enum.map(&{:found, &1})

      html =
        render_component(&word_complete_stage/1, %{
          completion: sample_completion(%{word: "elefante", letters: letters, letter_count: 8})
        })

      doc = LazyHTML.from_fragment(html)
      rows = LazyHTML.query(doc, "#word-complete-word-tiles [data-word-group] [data-word-row]")
      row_sizes = Enum.map(rows, fn row -> row |> LazyHTML.query("span") |> Enum.count() end)

      assert row_sizes == [4, 4]

      group = LazyHTML.query(doc, "#word-complete-word-tiles [data-word-group]")
      assert hd(LazyHTML.attribute(group, "class")) =~ "@word-8:flex-row"

      marks = LazyHTML.query(doc, "#word-complete-word-tiles svg[data-word-continuation]")
      assert Enum.count(marks) == 1
      assert hd(LazyHTML.attribute(marks, "class")) =~ "@word-8:hidden"
    end
  end

  describe "eliminated_stage/1" do
    test "eliminated_stage renders Fora desta palavra sheet" do
      match = %Forka.Games.MatchView{
        id: "g1",
        name: "Noite de palavras",
        status: :playing,
        max_players: 4,
        player_count: 3,
        players: [
          %{id: "p1", username: "lia", score: 150, lives: 5, status: :alive},
          %{id: "p2", username: "duda", score: 40, lives: 0, status: :out_for_word},
          %{id: "p3", username: "caio", score: 70, lives: 3, status: :alive}
        ],
        category_names: ["Jogos"],
        total_words: 6,
        word_number: 2,
        current_word_letters: [:hidden],
        current_word_clue: %{category: "Jogos", hint: nil},
        current_word_letter_count: 1,
        current_player_id: "p3",
        current_player_username: "caio",
        your_turn?: false,
        viewer_lives: 0,
        viewer_status: :out_for_word
      }

      elimination = %{tick: 9, player_id: "p2", username: "duda", score: 40}

      html =
        render_component(&eliminated_stage/1, %{
          match: match,
          elimination: elimination,
          viewer_id: "p2"
        })

      doc = LazyHTML.from_fragment(html)
      root = LazyHTML.query(doc, "#match-eliminated-stage")
      panel = LazyHTML.query(doc, "#match-eliminated-stage-container")
      dialog = LazyHTML.query(doc, ~s|#match-eliminated-stage [role="dialog"]|)

      assert Enum.count(root) == 1
      assert hd(LazyHTML.attribute(root, "phx-mounted")) =~ "#eliminated-watch-button"
      assert hd(LazyHTML.attribute(root, "phx-remove")) =~ "#match-turn-heading"
      assert LazyHTML.attribute(dialog, "aria-labelledby") == ["eliminated-heading"]
      assert LazyHTML.attribute(dialog, "aria-describedby") == ["eliminated-subtitle"]
      refute hd(LazyHTML.attribute(panel, "class")) =~ "bg-linear-to-b"

      rope_el = LazyHTML.query(doc, "#eliminated-rope")
      assert LazyHTML.attribute(rope_el, "data-tries") == ["0"]
      assert LazyHTML.attribute(rope_el, "data-state") == ["snapped"]

      heading = LazyHTML.query(doc, "#eliminated-heading")
      assert LazyHTML.text(heading) =~ "Fora desta palavra"
      assert hd(LazyHTML.attribute(heading, "class")) =~ "text-accent"

      assert LazyHTML.text(LazyHTML.query(doc, "#eliminated-subtitle")) =~
               "Você gastou as 6 tentativas, duda. Assista ao fim da palavra: na próxima você volta com a corda nova."

      score_el = LazyHTML.query(doc, "#eliminated-score")
      assert LazyHTML.text(score_el) =~ "Seus 40 pts continuam valendo"
      assert Enum.empty?(LazyHTML.query(score_el, ".hero-lock-closed"))

      assert LazyHTML.attribute(LazyHTML.query(doc, "#eliminated-next-rope"), "data-tries") == [
               "6"
             ]

      assert LazyHTML.text(LazyHTML.query(doc, "#eliminated-standings-heading")) =~
               "Placar ao vivo"

      rows = LazyHTML.query(doc, "#eliminated-standings ol > li")
      assert Enum.count(rows) == 3
      row_texts = Enum.map(rows, &LazyHTML.text/1)
      assert Enum.at(row_texts, 2) =~ "duda"
      assert Enum.at(row_texts, 2) =~ "você, volta na próxima"
      assert Enum.at(row_texts, 2) =~ "40"

      [_lia_avatar, _caio_avatar, out_avatar] =
        doc
        |> LazyHTML.query(~s|#eliminated-standings ol > li > span[aria-hidden="true"]|)
        |> Enum.to_list()

      assert hd(LazyHTML.attribute(out_avatar, "class")) =~ "bg-hero-out"

      watch_btn = LazyHTML.query(doc, "#eliminated-watch-button")
      assert LazyHTML.text(watch_btn) =~ "Assistir a palavra"
      assert LazyHTML.attribute(watch_btn, "phx-click") == ["dismiss_elimination"]
      # Per Eliminado.dc.html:45 (modo="palavra"), no leave-to-rooms link is rendered
      assert Enum.empty?(LazyHTML.query(doc, "#eliminated-leave-link"))
    end

    test "last word sheet omits next-word copy" do
      match = %Forka.Games.MatchView{
        id: "g1",
        name: "Noite de palavras",
        status: :playing,
        max_players: 4,
        player_count: 3,
        players: [
          %{id: "p1", username: "lia", score: 150, lives: 5, status: :alive},
          %{id: "p2", username: "duda", score: 40, lives: 0, status: :out_for_word},
          %{id: "p3", username: "caio", score: 70, lives: 0, status: :out_for_word}
        ],
        category_names: ["Jogos"],
        total_words: 4,
        word_number: 4,
        current_word_letters: [:hidden],
        current_word_clue: %{category: "Jogos", hint: nil},
        current_word_letter_count: 1,
        current_player_id: "p1",
        current_player_username: "lia",
        your_turn?: false,
        viewer_lives: 0,
        viewer_status: :out_for_word
      }

      elimination = %{tick: 9, player_id: "p2", username: "duda", score: 40}

      html =
        render_component(&eliminated_stage/1, %{
          match: match,
          elimination: elimination,
          viewer_id: "p2"
        })

      doc = LazyHTML.from_fragment(html)

      assert LazyHTML.text(LazyHTML.query(doc, "#eliminated-subtitle")) =~
               "Você gastou as 6 tentativas, duda. Era a última palavra: assista ao fim da partida."

      rows = LazyHTML.query(doc, "#eliminated-standings ol > li")
      row_texts = Enum.map(rows, &LazyHTML.text/1)
      assert Enum.at(row_texts, 1) =~ "caio"
      assert Enum.at(row_texts, 1) =~ "fora desta palavra"
      assert Enum.at(row_texts, 2) =~ "duda"
      assert Enum.at(row_texts, 2) =~ "você, fora desta palavra"
      refute html =~ "volta na próxima"
      refute html =~ "na próxima"
    end
  end

  describe "word_unsolved_stage/1" do
    test "word_unsolved_stage reveals word and next starter" do
      unsolved = %{
        tick: 14,
        word: "lição",
        letters: [{:found, "l"}, {:found, "i"}, {:found, "ç"}, {:found, "ã"}, {:found, "o"}],
        category: "Escola",
        next_player_id: "p1",
        next_player_username: "lia",
        next_player_position: 1,
        next_word_number: 2,
        total_words: 4,
        final_word?: false
      }

      doc =
        LazyHTML.from_fragment(render_component(&word_unsolved_stage/1, %{unsolved: unsolved}))

      root = LazyHTML.query(doc, "#match-word-unsolved-stage")
      panel = LazyHTML.query(doc, "#match-word-unsolved-stage-container")

      assert Enum.count(root) == 1
      assert hd(LazyHTML.attribute(root, "phx-mounted")) =~ "#word-unsolved-continue-button"
      assert hd(LazyHTML.attribute(root, "phx-remove")) =~ "#match-turn-heading"
      refute hd(LazyHTML.attribute(panel, "class")) =~ "bg-linear-to-b"

      assert LazyHTML.text(LazyHTML.query(doc, "#word-unsolved-heading")) =~
               "Ninguém fechou a palavra"

      assert LazyHTML.text(LazyHTML.query(doc, "#word-unsolved-word-tiles")) =~
               "Palavra: L, I, Ç, Ã, O"

      assert LazyHTML.text(LazyHTML.query(doc, "#word-unsolved-next-word")) =~
               "lia começa a próxima"

      assert LazyHTML.text(LazyHTML.query(doc, "#word-unsolved-next-word")) =~ "Palavra 2 de 4."

      btn = LazyHTML.query(doc, "#word-unsolved-continue-button")
      assert LazyHTML.text(btn) =~ "Próxima palavra"
      assert LazyHTML.attribute(btn, "phx-click") == ["dismiss_word_unsolved"]

      final_doc =
        LazyHTML.from_fragment(
          render_component(&word_unsolved_stage/1, %{
            unsolved: %{
              unsolved
              | next_player_id: nil,
                next_player_username: nil,
                next_player_position: nil,
                next_word_number: nil,
                final_word?: true
            }
          })
        )

      assert hd(
               LazyHTML.attribute(
                 LazyHTML.query(final_doc, "#match-word-unsolved-stage"),
                 "phx-remove"
               )
             ) =~
               "#match-results-heading"

      assert LazyHTML.text(LazyHTML.query(final_doc, "#word-unsolved-final-note")) =~
               "Última palavra da partida!"

      assert LazyHTML.text(LazyHTML.query(final_doc, "#word-unsolved-continue-button")) =~
               "Ver placar final"
    end

    test "renders neutral subtitles for mid-match and last word" do
      unsolved = %{
        tick: 14,
        word: "lição",
        letters: [{:found, "l"}, {:found, "i"}, {:found, "ç"}, {:found, "ã"}, {:found, "o"}],
        category: "Escola",
        next_player_id: "p1",
        next_player_username: "lia",
        next_player_position: 1,
        next_word_number: 2,
        total_words: 4,
        final_word?: false
      }

      mid_html = render_component(&word_unsolved_stage/1, %{unsolved: unsolved})
      mid_doc = LazyHTML.from_fragment(mid_html)

      assert LazyHTML.text(LazyHTML.query(mid_doc, "#word-unsolved-subtitle")) =~
               "A palavra ficou sem solução. Quem continua na partida volta com a corda nova."

      refute mid_html =~ "Ninguém pontuou"
      refute mid_html =~ "Todo mundo gastou"

      last_html =
        render_component(&word_unsolved_stage/1, %{
          unsolved: %{
            unsolved
            | next_player_id: nil,
              next_player_username: nil,
              next_player_position: nil,
              next_word_number: nil,
              final_word?: true
          }
        })

      last_doc = LazyHTML.from_fragment(last_html)

      assert LazyHTML.text(LazyHTML.query(last_doc, "#word-unsolved-subtitle")) =~
               "A última palavra ficou sem solução."

      refute last_html =~ "Todo mundo gastou"
    end
  end

  describe "all_out_stage/1 and all_out_summary/1" do
    test "all-out ending is a moment sheet with Todo mundo caiu!, the leader sentence and one primary action" do
      base = %Forka.Games.MatchView{
        id: "g1",
        name: "Sala",
        status: :game_over,
        max_players: 4,
        player_count: 2,
        players: [
          %{id: "p1", username: "lia", score: 80, lives: 0, status: :dead},
          %{id: "p2", username: "bruno", score: 40, lives: 0, status: :dead}
        ],
        category_names: [],
        total_words: 4,
        word_number: nil,
        current_word_letters: [],
        current_word_clue: %{category: nil, hint: nil},
        current_word_letter_count: 0,
        current_player_id: nil,
        current_player_username: nil,
        your_turn?: false,
        viewer_lives: 0,
        viewer_status: :dead
      }

      doc = LazyHTML.from_fragment(render_component(&all_out_stage/1, %{match: base}))
      root = LazyHTML.query(doc, "#match-all-out-stage")
      panel = LazyHTML.query(doc, "#match-all-out-stage-container")
      dialog = LazyHTML.query(doc, ~s|#match-all-out-stage [role="dialog"]|)

      # Partida.dc.html:112-118 end sheet on the shared moment bottom sheet
      assert Enum.count(root) == 1
      assert hd(LazyHTML.attribute(root, "class")) =~ "fixed inset-0 z-50"
      assert hd(LazyHTML.attribute(root, "phx-mounted")) =~ "#all-out-continue-button"
      assert hd(LazyHTML.attribute(root, "phx-remove")) =~ "#match-results-heading"
      assert LazyHTML.attribute(dialog, "aria-labelledby") == ["all-out-heading"]
      assert LazyHTML.attribute(dialog, "aria-describedby") == ["all-out-subtitle"]
      assert hd(LazyHTML.attribute(panel, "class")) =~ "bg-hero"
      refute hd(LazyHTML.attribute(panel, "class")) =~ "bg-linear-to-b"

      assert LazyHTML.text(LazyHTML.query(doc, "h2#all-out-heading")) =~ "Todo mundo caiu!"

      assert LazyHTML.text(LazyHTML.query(doc, "#all-out-subtitle")) =~
               "Ninguém sobrou para fechar a palavra. lia termina na frente com 80 pontos."

      # One primary action, no links and no standings list after the end
      assert Enum.count(LazyHTML.query(doc, "#match-all-out-stage button")) == 1
      assert Enum.empty?(LazyHTML.query(doc, "#match-all-out-stage a"))
      assert Enum.empty?(LazyHTML.query(doc, "#match-all-out-stage ol"))

      continue_btn = LazyHTML.query(doc, "#all-out-continue-button")
      assert LazyHTML.text(continue_btn) =~ "Ver placar final"
      assert LazyHTML.attribute(continue_btn, "phx-click") == ["dismiss_all_out"]

      # Board summary after closing or reloading; a tie omits the single-leader claim
      tied = %{
        base
        | players: [
            %{id: "p1", username: "lia", score: 40, lives: 0, status: :dead},
            %{id: "p2", username: "bruno", score: 40, lives: 0, status: :dead}
          ]
      }

      board_doc =
        LazyHTML.from_fragment(
          render_component(&all_out_summary/1, %{id: "match-all-out-summary", match: tied})
        )

      board_summary = LazyHTML.query(board_doc, "p#match-all-out-summary")
      assert LazyHTML.text(board_summary) =~ "Ninguém sobrou para fechar a palavra."
      refute LazyHTML.text(board_summary) =~ "termina na frente"
      assert hd(LazyHTML.attribute(board_summary, "class")) =~ "text-ink-muted"
    end
  end

  describe "match_menu_sheet/1 and give_up_confirm_sheet/1" do
    test "the rules say what a player who found letters gets back, in both languages" do
      for {locale, rule} <- [
            {"pt_BR",
             "Achou letras, mas não fechou: recupera 1 tentativa por letra, até 5 de 6."},
            {"en",
             "Found letters, but did not complete the word: 1 try back per letter, up to 5 of 6."}
          ] do
        Gettext.put_locale(ForkaWeb.Gettext, locale)

        rules =
          (&match_menu_sheet/1)
          |> render_component(%{can_give_up?: true})
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("#match-menu-rules > p")
          |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))

        assert Enum.at(rules, 3) == rule
        assert length(rules) == 5
      end
    end

    test "match_menu_sheet renders Partida.dc.html rules, close button, and give-up link only when can_give_up? is true" do
      html = render_component(&match_menu_sheet/1, %{can_give_up?: true})
      doc = LazyHTML.from_fragment(html)

      root = LazyHTML.query(doc, "#match-menu-sheet")
      dialog = LazyHTML.query(doc, ~s|#match-menu-sheet [role="dialog"]|)
      rules = LazyHTML.query(doc, "#match-menu-rules")

      assert Enum.count(root) == 1
      assert LazyHTML.attribute(dialog, "aria-modal") == ["true"]
      assert LazyHTML.attribute(dialog, "aria-labelledby") == ["match-menu-sheet-title"]
      assert LazyHTML.attribute(dialog, "aria-describedby") == ["match-menu-rules"]
      assert hd(LazyHTML.attribute(root, "phx-mounted")) =~ "#match-menu-sheet-close"
      assert hd(LazyHTML.attribute(root, "phx-remove")) =~ "#match-menu-button"
      assert hd(LazyHTML.attribute(root, "data-cancel")) =~ "close_match_menu"

      assert LazyHTML.text(LazyHTML.query(doc, "#match-menu-sheet-title")) =~ "Menu da partida"

      assert LazyHTML.attribute(LazyHTML.query(doc, "#match-menu-sheet-close"), "aria-label") == [
               "Fechar menu"
             ]

      rules_text = LazyHTML.text(rules)
      assert rules_text =~ "Acertou:"
      assert rules_text =~ "10 pontos por letra e você joga de novo."
      assert rules_text =~ "Errou:"
      assert rules_text =~ "a corda desgasta e a vez passa."
      assert rules_text =~ "Fechou a palavra:"
      assert rules_text =~ "bônus de 10 por letra e corda nova."
      assert rules_text =~ "Nova palavra:"

      assert rules_text =~
               "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."

      refute rules_text =~ "você começa a próxima"

      give_up_btn = LazyHTML.query(doc, "#match-menu-give-up-button")
      assert LazyHTML.text(give_up_btn) =~ "Desistir da partida"
      assert LazyHTML.attribute(give_up_btn, "type") == ["button"]
      assert LazyHTML.attribute(give_up_btn, "phx-click") == ["ask_give_up"]
      assert hd(LazyHTML.attribute(give_up_btn, "class")) =~ "text-danger-ink"

      # Already-out or ended match hides Desistir da partida while keeping the rules
      watcher_doc =
        LazyHTML.from_fragment(render_component(&match_menu_sheet/1, %{can_give_up?: false}))

      assert LazyHTML.text(LazyHTML.query(watcher_doc, "#match-menu-rules")) =~ "Acertou:"
      assert Enum.empty?(LazyHTML.query(watcher_doc, "#match-menu-give-up-button"))
    end

    test "AC-01: the menu has the Vibração and Animações switches with their help lines in Portuguese and English" do
      for {locale, vibration, vibration_help, animations, animations_help} <- [
            {"pt_BR", "Vibração", "Um toque curto quando a corda desgasta (celular).",
             "Animações",
             "Corda, confete e pódio. Com “reduzir movimento” no aparelho, ficam paradas."},
            {"en", "Vibration", "A short buzz when your rope wears out (phone).", "Animations",
             "Rope, confetti and podium. With “reduce motion” on your device, they stay still."}
          ] do
        Gettext.put_locale(ForkaWeb.Gettext, locale)

        doc =
          LazyHTML.from_fragment(render_component(&match_menu_sheet/1, %{can_give_up?: false}))

        text = &(doc |> LazyHTML.query(&1) |> LazyHTML.text() |> String.trim())

        assert text.("#match-vibration-switch-label") == vibration
        assert text.("#match-vibration-switch-description") == vibration_help
        assert text.("#match-animations-switch-label") == animations
        assert text.("#match-animations-switch-description") == animations_help

        # The defaults: vibration off (and hidden until the browser says it can), animations on
        checked = &(doc |> LazyHTML.query(&1) |> LazyHTML.attribute("aria-checked"))
        assert checked.("#match-vibration-switch") == ["false"]
        assert checked.("#match-animations-switch") == ["true"]
        assert Enum.count(LazyHTML.query(doc, "#match-vibration-row[hidden]")) == 1
      end
    end

    test "MAX-108 AC-01: the menu starts with Sons, off, with its help line in Portuguese and English" do
      for {locale, label, help} <- [
            {"pt_BR", "Sons", "Acerto, erro, corda rompendo e vitória. Desligado por padrão."},
            {"en", "Sounds", "Correct, wrong, snapped rope and win. Off by default."}
          ] do
        Gettext.put_locale(ForkaWeb.Gettext, locale)

        doc =
          LazyHTML.from_fragment(render_component(&match_menu_sheet/1, %{can_give_up?: false}))

        text = &(doc |> LazyHTML.query(&1) |> LazyHTML.text() |> String.trim())
        switch = LazyHTML.query(doc, "#match-sound-switch")

        assert text.("#match-sound-switch-label") == label
        assert text.("#match-sound-switch-description") == help
        assert LazyHTML.attribute(switch, "aria-checked") == ["false"]
        assert LazyHTML.attribute(switch, "data-preference") == ["sound"]

        assert doc
               |> LazyHTML.query("#match-preferences [role=switch]")
               |> LazyHTML.attribute("id") ==
                 ["match-sound-switch", "match-vibration-switch", "match-animations-switch"]
      end
    end

    test "give_up_confirm_sheet renders MenuDesistir.dc.html alertdialog with score, stacked buttons, safe Cancel focus, and phx-disable-with" do
      html = render_component(&give_up_confirm_sheet/1, %{score: 150})
      doc = LazyHTML.from_fragment(html)

      root = LazyHTML.query(doc, "#match-give-up-sheet")
      dialog = LazyHTML.query(doc, ~s|#match-give-up-sheet [role="alertdialog"]|)
      panel = LazyHTML.query(doc, "#match-give-up-sheet-container")

      assert Enum.count(root) == 1
      assert LazyHTML.attribute(dialog, "aria-modal") == ["true"]
      assert LazyHTML.attribute(dialog, "aria-labelledby") == ["give-up-heading"]
      assert LazyHTML.attribute(dialog, "aria-describedby") == ["give-up-description"]
      assert hd(LazyHTML.attribute(root, "phx-mounted")) =~ "#give-up-cancel-button"
      assert hd(LazyHTML.attribute(root, "phx-remove")) =~ "#match-menu-button"
      assert hd(LazyHTML.attribute(root, "data-cancel")) =~ "close_match_menu"
      assert hd(LazyHTML.attribute(panel, "class")) =~ "bg-surface"

      assert LazyHTML.text(LazyHTML.query(doc, "h2#give-up-heading")) =~ "Desistir da partida?"

      assert LazyHTML.text(LazyHTML.query(doc, "p#give-up-description")) =~
               "Você fica fora até o fim desta partida e seus 150 pontos ficam travados. Não dá para voltar."

      buttons = LazyHTML.query(doc, "#match-give-up-sheet button") |> Enum.to_list()

      assert Enum.map(buttons, &hd(LazyHTML.attribute(&1, "id"))) == [
               "give-up-confirm-button",
               "give-up-cancel-button"
             ]

      confirm_btn = LazyHTML.query(doc, "#give-up-confirm-button")
      assert LazyHTML.text(confirm_btn) =~ "Desistir"
      assert LazyHTML.attribute(confirm_btn, "type") == ["button"]
      assert LazyHTML.attribute(confirm_btn, "phx-click") == ["confirm_give_up"]
      assert LazyHTML.attribute(confirm_btn, "phx-disable-with") == ["Desistindo..."]
      assert hd(LazyHTML.attribute(confirm_btn, "class")) =~ "bg-danger"

      cancel_btn = LazyHTML.query(doc, "#give-up-cancel-button")
      assert LazyHTML.text(cancel_btn) =~ "Continuar jogando"
      assert LazyHTML.attribute(cancel_btn, "type") == ["button"]
      assert LazyHTML.attribute(cancel_btn, "phx-click") == ["close_match_menu"]
      assert hd(LazyHTML.attribute(cancel_btn, "class")) =~ "ring-line-strong"
    end
  end

  describe "move_log/1" do
    test "renders hidden-below-xl Lances panel, bounded scroll wrapper, empty state, and right/wrong move rows via shared avatar and badge" do
      empty_doc = LazyHTML.from_fragment(render_component(&move_log/1, %{moves: []}))
      panel = LazyHTML.query(empty_doc, "aside#match-move-log-panel")
      assert Enum.count(panel) == 1
      assert LazyHTML.attribute(panel, "aria-labelledby") == ["match-move-log-heading"]
      [panel_class] = LazyHTML.attribute(panel, "class")
      assert panel_class =~ "hidden"
      assert panel_class =~ "xl:flex"

      assert String.trim(LazyHTML.text(LazyHTML.query(empty_doc, "h2#match-move-log-heading"))) ==
               "Lances"

      wrapper = LazyHTML.query(empty_doc, "aside#match-move-log-panel > div")
      assert Enum.count(wrapper) == 1
      [wrapper_class] = LazyHTML.attribute(wrapper, "class")
      assert wrapper_class =~ "relative"
      assert wrapper_class =~ "min-h-0"
      assert wrapper_class =~ "flex-1"

      list = LazyHTML.query(empty_doc, "ol#match-move-log")
      assert LazyHTML.attribute(list, "phx-update") == ["stream"]
      assert LazyHTML.attribute(list, "aria-live") == ["polite"]
      assert LazyHTML.attribute(list, "aria-labelledby") == ["match-move-log-heading"]
      assert LazyHTML.attribute(list, "tabindex") == ["0"]
      [list_class] = LazyHTML.attribute(list, "class")
      assert list_class =~ "absolute"
      assert list_class =~ "inset-0"
      assert list_class =~ "overflow-y-auto"
      refute list_class =~ "flex-1"

      empty_li = LazyHTML.query(empty_doc, "li#match-move-log-empty")
      assert String.trim(LazyHTML.text(empty_li)) == "Nenhum lance ainda."
      assert hd(LazyHTML.attribute(empty_li, "class")) =~ "only:block"

      moves = [
        {"match-move-6",
         %{
           tick: 6,
           kind: :wrong,
           player_id: "p2",
           username: "lia",
           player_index: 2,
           letter: "Z",
           points: 0
         }},
        {"match-move-5",
         %{
           tick: 5,
           kind: :correct,
           player_id: "p1",
           username: "bruno",
           player_index: 1,
           letter: "C",
           points: 30
         }}
      ]

      doc = LazyHTML.from_fragment(render_component(&move_log/1, %{moves: moves}))
      items = LazyHTML.query(doc, "ol#match-move-log > li[data-move-tick]")
      assert LazyHTML.attribute(items, "id") == ["match-move-6", "match-move-5"]
      assert LazyHTML.attribute(items, "data-move-tick") == ["6", "5"]
      assert LazyHTML.attribute(items, "data-move-kind") == ["wrong", "correct"]

      wrong_row = LazyHTML.query(doc, "li#match-move-6")
      assert LazyHTML.text(wrong_row) =~ "lia"
      assert LazyHTML.text(wrong_row) =~ "chutou Z"
      assert LazyHTML.text(wrong_row) =~ "errou"
      assert Enum.count(LazyHTML.query(wrong_row, "span.bg-player-2.size-6")) == 1
      assert Enum.count(LazyHTML.query(wrong_row, "span.bg-danger-soft.text-danger-ink")) == 1

      right_row = LazyHTML.query(doc, "li#match-move-5")
      assert LazyHTML.text(right_row) =~ "bruno"
      assert LazyHTML.text(right_row) =~ "chutou C"
      assert LazyHTML.text(right_row) =~ "+30"
      assert Enum.count(LazyHTML.query(right_row, "span.bg-player-1.size-6")) == 1
      assert Enum.count(LazyHTML.query(right_row, "span.bg-success-soft.text-success-ink")) == 1
    end
  end

  describe "confetti in match_results/1" do
    test "AC-03: celebrate? drops 18 decorative pieces over the hero; without it there are none" do
      render_results = fn celebrate? ->
        LazyHTML.from_fragment(
          render_component(&match_results/1, %{
            match: ended_match_view(),
            viewer_id: "p1",
            celebrate?: celebrate?
          })
        )
      end

      doc = render_results.(true)
      confetti = LazyHTML.query(doc, "section > #results-confetti")
      assert LazyHTML.attribute(confetti, "aria-hidden") == ["true"]
      assert Enum.count(LazyHTML.query(confetti, "i")) == 18

      assert hd(LazyHTML.attribute(LazyHTML.query(confetti, "i"), "style")) ==
               "--confetti-x: 0%; --confetti-y: 0%; --confetti-turn: 0deg; --confetti-wait: 0ms"

      assert Enum.empty?(LazyHTML.query(render_results.(false), "#results-confetti"))
    end
  end

  describe "match_results/1 and podium/1" do
    defp ended_match_view(overrides \\ %{}) do
      base = %Forka.Games.MatchView{
        id: "g1",
        name: "Noite de palavras",
        status: :finished,
        owner_id: "p1",
        owner_username: "lia",
        is_owner?: true,
        max_players: 4,
        player_count: 3,
        players: [
          %{id: "p1", username: "lia", score: 340, lives: 6, status: :alive},
          %{id: "p2", username: "caio", score: 210, lives: 5, status: :alive},
          %{id: "p3", username: "duda", score: 40, lives: 0, status: :dead}
        ],
        standings: [
          %{
            rank: 1,
            player_index: 1,
            id: "p1",
            username: "lia",
            score: 340,
            lives: 6,
            status: :alive,
            completed_words_count: 3,
            elimination_reason: nil,
            eliminated_on_word: nil
          },
          %{
            rank: 2,
            player_index: 2,
            id: "p2",
            username: "caio",
            score: 210,
            lives: 5,
            status: :alive,
            completed_words_count: 1,
            elimination_reason: nil,
            eliminated_on_word: nil
          },
          %{
            rank: 3,
            player_index: 3,
            id: "p3",
            username: "duda",
            score: 40,
            lives: 0,
            status: :dead,
            completed_words_count: 0,
            elimination_reason: :rope_snapped,
            eliminated_on_word: 2
          }
        ],
        completed_words: [
          %{
            position: 1,
            text: "lição",
            category: "Escola",
            closer_id: "p1",
            closer_username: "lia",
            closer_player_index: 1
          },
          %{
            position: 2,
            text: "desenvolvimentista",
            category: "Ciência",
            closer_id: "p2",
            closer_username: "caio",
            closer_player_index: 2
          }
        ],
        category_names: ["Escola", "Ciência"],
        total_words: 6,
        word_number: nil,
        current_word_letters: [],
        current_word_clue: %{category: nil, hint: nil},
        current_word_letter_count: 0,
        current_player_id: nil,
        current_player_username: nil,
        your_turn?: false,
        viewer_lives: 6,
        viewer_status: :alive,
        viewer_score: 340
      }

      Map.merge(base, overrides)
    end

    test "renders desktop player_header, winner stage, aria-hidden 3-player podium, standings card with eliminated lock, completed words, and back-to-rooms link with no dead rematch button" do
      match = ended_match_view()

      doc =
        LazyHTML.from_fragment(
          render_component(&match_results/1, %{
            match: match,
            viewer_id: "p1",
            current_player: %{email: "lia@example.com"}
          })
        )

      header = LazyHTML.query(doc, "header[data-player-header]")
      assert Enum.count(header) == 1
      assert hd(LazyHTML.attribute(header, "class")) =~ "hidden"
      assert hd(LazyHTML.attribute(header, "class")) =~ "lg:block"

      assert LazyHTML.text(LazyHTML.query(doc, "#results-eyebrow")) =~
               "Noite de palavras · 2 de 6 palavras"

      assert LazyHTML.text(LazyHTML.query(doc, "h1#match-results-heading")) =~ "Você venceu, lia!"

      assert LazyHTML.attribute(LazyHTML.query(doc, "h1#match-results-heading"), "tabindex") == [
               "-1"
             ]

      assert LazyHTML.text(LazyHTML.query(doc, "#results-subtitle")) =~
               "Fechou 3 palavras e terminou com a corda inteira."

      assert LazyHTML.text(LazyHTML.query(doc, "#results-winner-sticker")) =~ "1º lugar!"

      podium = LazyHTML.query(doc, "#results-podium")
      assert LazyHTML.attribute(podium, "aria-hidden") == ["true"]
      assert Enum.count(LazyHTML.query(doc, "#results-podium [data-podium-rank]")) == 3

      # Visual podium order for 3 players is [2nd, 1st, 3rd]
      assert LazyHTML.attribute(
               LazyHTML.query(doc, "#results-podium [data-podium-rank]"),
               "data-podium-rank"
             ) == ["2", "1", "3"]

      # Standings list uses core card and extended standings_list/1
      assert Enum.count(LazyHTML.query(doc, "article#results-standings-card")) == 1
      rows = LazyHTML.query(doc, "#results-standings-list > li")
      assert Enum.count(rows) == 3
      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p1")) =~ "1º"
      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p1")) =~ "lia"
      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p1")) =~ "3 palavras fechadas"
      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p1")) =~ "340"

      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p3")) =~
               "Nenhuma palavra fechada"

      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p3")) =~
               "Corda rompeu na palavra 2 · pontos travados"

      assert Enum.count(LazyHTML.query(doc, "#results-standing-p3 .hero-lock-closed-micro")) == 1

      # Completed words card renders uppercased DOM text
      assert Enum.count(LazyHTML.query(doc, "article#results-words-card")) == 1
      assert LazyHTML.text(LazyHTML.query(doc, "#results-words-list")) =~ "LIÇÃO"
      assert LazyHTML.text(LazyHTML.query(doc, "#results-words-list")) =~ "DESENVOLVIMENTISTA"

      # Owner footer: primary Play again + secondary View other rooms + caption, no waiting status
      rematch = LazyHTML.query(doc, "button#results-rematch-button")
      assert Enum.count(rematch) == 1
      assert LazyHTML.attribute(rematch, "type") == ["button"]
      assert LazyHTML.attribute(rematch, "phx-click") == ["restart_match"]
      assert LazyHTML.text(rematch) =~ "Jogar de novo"

      back = LazyHTML.query(doc, "a#results-back-to-rooms")
      assert Enum.count(back) == 1
      assert LazyHTML.attribute(back, "href") == ["/"]
      assert LazyHTML.text(back) =~ "Ver outras salas"

      assert LazyHTML.text(LazyHTML.query(doc, "#results-rematch-note")) =~
               ~s("Jogar de novo" leva todo mundo de volta para a sala, com pontos e cordas zerados.)

      assert Enum.empty?(LazyHTML.query(doc, "#results-waiting-status"))
    end

    test "renders shared 1st-place tie heading, tie subtitle, no single-winner sticker, and 1, 1, 3 podium ranks" do
      tied =
        ended_match_view(%{
          standings: [
            %{
              rank: 1,
              player_index: 1,
              id: "p1",
              username: "bruno",
              score: 120,
              lives: 6,
              status: :alive,
              completed_words_count: 1,
              elimination_reason: nil,
              eliminated_on_word: nil
            },
            %{
              rank: 1,
              player_index: 2,
              id: "p2",
              username: "lia",
              score: 120,
              lives: 5,
              status: :alive,
              completed_words_count: 1,
              elimination_reason: nil,
              eliminated_on_word: nil
            },
            %{
              rank: 3,
              player_index: 3,
              id: "p3",
              username: "caio",
              score: 40,
              lives: 3,
              status: :alive,
              completed_words_count: 0,
              elimination_reason: nil,
              eliminated_on_word: nil
            }
          ]
        })

      doc =
        LazyHTML.from_fragment(
          render_component(&match_results/1, %{match: tied, viewer_id: "p1", current_player: nil})
        )

      assert LazyHTML.text(LazyHTML.query(doc, "h1#match-results-heading")) =~
               "Empate no 1º lugar!"

      assert LazyHTML.text(LazyHTML.query(doc, "#results-subtitle")) =~
               "bruno e lia empataram com 120 pontos."

      assert Enum.empty?(LazyHTML.query(doc, "#results-winner-sticker"))

      assert LazyHTML.attribute(
               LazyHTML.query(doc, "#results-podium [data-podium-rank]"),
               "data-podium-rank"
             ) == ["1", "1", "3"]

      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p1")) =~ "1º"
      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p2")) =~ "1º"
      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p3")) =~ "3º"
    end

    test "renders all-out state with snapped rope, Todo mundo caiu!, leader summary, empty completed words note, and back-to-rooms link" do
      all_out =
        ended_match_view(%{
          status: :game_over,
          player_count: 2,
          players: [
            %{id: "p1", username: "lia", score: 20, lives: 0, status: :dead},
            %{id: "p2", username: "bruno", score: 0, lives: 0, status: :dead}
          ],
          standings: [
            %{
              rank: 1,
              player_index: 1,
              id: "p1",
              username: "lia",
              score: 20,
              lives: 0,
              status: :dead,
              completed_words_count: 0,
              elimination_reason: :rope_snapped,
              eliminated_on_word: 1
            },
            %{
              rank: 2,
              player_index: 2,
              id: "p2",
              username: "bruno",
              score: 0,
              lives: 0,
              status: :dead,
              completed_words_count: 0,
              elimination_reason: :gave_up,
              eliminated_on_word: 1
            }
          ],
          completed_words: []
        })

      doc =
        LazyHTML.from_fragment(
          render_component(&match_results/1, %{
            match: all_out,
            viewer_id: "p1",
            current_player: nil
          })
        )

      assert LazyHTML.text(LazyHTML.query(doc, "h1#match-results-heading")) =~ "Todo mundo caiu!"
      assert Enum.count(LazyHTML.query(doc, "#results-all-out-rope[data-tries='0']")) == 1

      assert LazyHTML.text(LazyHTML.query(doc, "p#match-all-out-summary")) =~
               "lia termina na frente com 20 pontos."

      assert Enum.empty?(LazyHTML.query(doc, "#results-winner-sticker"))
      assert Enum.count(LazyHTML.query(doc, "#results-podium [data-podium-rank]")) == 2

      assert LazyHTML.text(LazyHTML.query(doc, "#results-words-empty")) =~
               "Nenhuma palavra foi concluída."

      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p2")) =~
               "Desistiu na palavra 1 · pontos travados"

      assert LazyHTML.attribute(LazyHTML.query(doc, "a#results-back-to-rooms"), "href") == ["/"]
    end

    test "eliminated player who closed words shows both word count and elimination detail" do
      match =
        ended_match_view(%{
          standings: [
            %{
              rank: 1,
              player_index: 1,
              id: "p1",
              username: "lia",
              score: 340,
              lives: 6,
              status: :alive,
              completed_words_count: 3,
              elimination_reason: nil,
              eliminated_on_word: nil
            },
            %{
              rank: 2,
              player_index: 2,
              id: "p2",
              username: "bruno",
              score: 180,
              lives: 0,
              status: :dead,
              completed_words_count: 2,
              elimination_reason: :rope_snapped,
              eliminated_on_word: 4
            }
          ]
        })

      doc =
        LazyHTML.from_fragment(
          render_component(&match_results/1, %{match: match, viewer_id: "p1", current_player: nil})
        )

      bruno_text = LazyHTML.text(LazyHTML.query(doc, "#results-standing-p2"))
      assert bruno_text =~ "2 palavras fechadas"
      assert bruno_text =~ "Corda rompeu na palavra 4 · pontos travados"
      assert Enum.count(LazyHTML.query(doc, "#results-standing-p2 .hero-lock-closed-micro")) == 1
    end

    test "non-owner sees a neutral waiting status with animated dots and a link back to rooms, without a rematch button" do
      match = ended_match_view(%{owner_id: "p1", owner_username: "lia", is_owner?: false})

      doc =
        LazyHTML.from_fragment(
          render_component(&match_results/1, %{
            match: match,
            viewer_id: "p2",
            current_player: %{email: "caio@example.com"}
          })
        )

      assert Enum.empty?(LazyHTML.query(doc, "#results-rematch-button"))
      assert Enum.empty?(LazyHTML.query(doc, "#results-rematch-note"))

      waiting = LazyHTML.query(doc, "#results-waiting-status")
      assert Enum.count(waiting) == 1
      assert LazyHTML.attribute(waiting, "role") == ["status"]
      assert LazyHTML.text(waiting) =~ "Esperando lia reiniciar a sala"
      refute LazyHTML.text(waiting) =~ "Esperando a lia"
      assert Enum.count(LazyHTML.query(doc, "#results-waiting-status .forka-dots")) == 1

      back = LazyHTML.query(doc, "a#results-back-to-rooms")
      assert Enum.count(back) == 1
      assert LazyHTML.attribute(back, "href") == ["/"]
      assert LazyHTML.text(back) =~ "Ver outras salas"

      # Blank owner fallback stays gender-neutral
      blank_doc =
        LazyHTML.from_fragment(
          render_component(&match_results/1, %{
            match: ended_match_view(%{owner_id: nil, owner_username: "", is_owner?: false}),
            viewer_id: "p2",
            current_player: nil
          })
        )

      assert LazyHTML.text(LazyHTML.query(blank_doc, "#results-waiting-status")) =~
               "Esperando quem comanda reiniciar a sala"
    end

    test "results show sit-outs and right letters without lock" do
      match =
        ended_match_view(%{
          players: [
            %{id: "p1", username: "lia", score: 340, lives: 6, status: :alive},
            %{id: "p2", username: "duda", score: 90, lives: 6, status: :alive},
            %{id: "p3", username: "caio", score: 50, lives: 4, status: :alive},
            %{id: "p4", username: "eva", score: 20, lives: 0, status: :dead}
          ],
          standings: [
            %{
              rank: 1,
              player_index: 1,
              id: "p1",
              username: "lia",
              score: 340,
              lives: 6,
              status: :alive,
              completed_words_count: 3,
              correct_letters_count: 18,
              words_sat_out_count: 0,
              elimination_reason: nil,
              eliminated_on_word: nil
            },
            %{
              rank: 2,
              player_index: 2,
              id: "p2",
              username: "duda",
              score: 90,
              lives: 6,
              status: :alive,
              completed_words_count: 1,
              correct_letters_count: 5,
              words_sat_out_count: 2,
              elimination_reason: nil,
              eliminated_on_word: nil
            },
            %{
              rank: 3,
              player_index: 3,
              id: "p3",
              username: "caio",
              score: 50,
              lives: 4,
              status: :alive,
              completed_words_count: 0,
              correct_letters_count: 1,
              words_sat_out_count: 1,
              elimination_reason: nil,
              eliminated_on_word: nil
            },
            %{
              rank: 4,
              player_index: 4,
              id: "p4",
              username: "eva",
              score: 20,
              lives: 0,
              status: :dead,
              completed_words_count: 0,
              correct_letters_count: 2,
              words_sat_out_count: 0,
              elimination_reason: :gave_up,
              eliminated_on_word: 2
            }
          ]
        })

      doc =
        LazyHTML.from_fragment(
          render_component(&match_results/1, %{match: match, viewer_id: "p1", current_player: nil})
        )

      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p1")) =~
               "3 palavras fechadas · 18 letras certas"

      assert Enum.empty?(LazyHTML.query(doc, "#results-standing-p1 .hero-lock-closed-micro"))

      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p2")) =~
               "1 palavra fechada · ficou fora de 2 palavras"

      assert Enum.empty?(LazyHTML.query(doc, "#results-standing-p2 .hero-lock-closed-micro"))

      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p3")) =~
               "Nenhuma palavra fechada · ficou fora de 1 palavra"

      assert Enum.empty?(LazyHTML.query(doc, "#results-standing-p3 .hero-lock-closed-micro"))

      assert LazyHTML.text(LazyHTML.query(doc, "#results-standing-p4")) =~
               "Desistiu na palavra 2 · pontos travados"

      assert Enum.count(LazyHTML.query(doc, "#results-standing-p4 .hero-lock-closed-micro")) == 1
    end
  end

  describe "offline_turn_notice/1" do
    defp offline_match(players) do
      %Forka.Games.MatchView{
        status: :playing,
        your_turn?: false,
        viewer_status: :alive,
        current_player_id: "p1",
        current_player_username: "bernardinoalberto",
        players: players,
        turn_timer: %{seconds: 30, deadline_at: nil, timeout: nil}
      }
    end

    defp seat(id, name, status, offline?),
      do: %{id: id, username: name, score: 0, lives: 6, status: status, offline?: offline?}

    defp notice_part(html, selector) do
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(selector)
      |> LazyHTML.text()
      |> String.trim()
    end

    test "D-9: names the offline player, the time left and who plays next; announces it once without the ticking time" do
      match =
        offline_match([
          seat("p1", "bernardinoalberto", :alive, true),
          seat("p2", "lia", :alive, false)
        ])

      html =
        render_component(&offline_turn_notice/1, %{id: "notice", match: match, seconds_left: 18})

      doc = LazyHTML.from_fragment(html)

      assert LazyHTML.attribute(LazyHTML.query(doc, "#notice"), "role") == ["status"]

      assert LazyHTML.attribute(LazyHTML.query(doc, "#notice-countdown"), "aria-hidden") == [
               "true"
             ]

      assert notice_part(html, "#notice-countdown") ==
               "bernardinoalberto caiu da conexão. Se não voltar em 0:18, a vez passa para lia."

      assert notice_part(html, "#notice-announcement.sr-only") ==
               "bernardinoalberto caiu da conexão. Se não voltar a tempo, a vez passa para lia."

      Gettext.put_locale(ForkaWeb.Gettext, "en")

      en =
        render_component(&offline_turn_notice/1, %{id: "notice", match: match, seconds_left: 18})

      assert notice_part(en, "#notice-countdown") ==
               "bernardinoalberto lost the connection. If not back in 0:18, the turn passes to lia."

      assert notice_part(en, "#notice-announcement") ==
               "bernardinoalberto lost the connection. If not back in time, the turn passes to lia."
    end

    test "D-9: says the turn is lost when nobody else can play" do
      match =
        offline_match([
          seat("p1", "bernardinoalberto", :alive, true),
          seat("p2", "lia", :out_for_word, false)
        ])

      html =
        render_component(&offline_turn_notice/1, %{id: "notice", match: match, seconds_left: 5})

      assert notice_part(html, "#notice-countdown") ==
               "bernardinoalberto caiu da conexão. Se não voltar em 0:05, perde a vez."

      assert notice_part(html, "#notice-announcement") ==
               "bernardinoalberto caiu da conexão. Se não voltar a tempo, perde a vez."

      Gettext.put_locale(ForkaWeb.Gettext, "en")

      en =
        render_component(&offline_turn_notice/1, %{id: "notice", match: match, seconds_left: 5})

      assert notice_part(en, "#notice-countdown") ==
               "bernardinoalberto lost the connection. If not back in 0:05, they lose the turn."

      assert notice_part(en, "#notice-announcement") ==
               "bernardinoalberto lost the connection. If not back in time, they lose the turn."
    end

    test "renders nothing when the player on turn is online or the turn has no countdown" do
      online =
        offline_match([
          seat("p1", "bernardinoalberto", :alive, false),
          seat("p2", "lia", :alive, false)
        ])

      offline =
        offline_match([
          seat("p1", "bernardinoalberto", :alive, true),
          seat("p2", "lia", :alive, false)
        ])

      for {match, seconds} <- [{online, 18}, {offline, nil}, {%{offline | status: :finished}, 18}] do
        html =
          render_component(&offline_turn_notice/1, %{
            id: "notice",
            match: match,
            seconds_left: seconds
          })

        assert html |> LazyHTML.from_fragment() |> LazyHTML.query("#notice") |> Enum.count() == 0
      end
    end

    test "D-9: the line after an offline skip, for the player who was skipped and for the others" do
      timeout = %{
        tick: 3,
        player_id: "p1",
        username: "bernardinoalberto",
        score: 0,
        offline?: true
      }

      match = %{
        offline_match([])
        | turn_timer: %{seconds: 30, deadline_at: nil, timeout: timeout}
      }

      assert offline_skip_text(match, "p1") == "Você estava sem conexão e perdeu a vez."

      assert offline_skip_text(match, "p2") ==
               "bernardinoalberto estava sem conexão e perdeu a vez."

      Gettext.put_locale(ForkaWeb.Gettext, "en")
      assert offline_skip_text(match, "p1") == "You were offline and lost your turn."
      assert offline_skip_text(match, "p2") == "bernardinoalberto was offline and lost the turn."

      online_miss = put_in(match.turn_timer.timeout.offline?, false)
      assert offline_skip_text(online_miss, "p2") == nil
    end
  end

  describe "turn_timer/1" do
    test "shows the seconds left as m:ss with a timer role and a spoken, pluralized label" do
      html = render_component(&turn_timer/1, %{id: "timer", seconds_left: 42, limit: 60})
      root = html |> LazyHTML.from_fragment() |> LazyHTML.query("#timer")

      assert LazyHTML.attribute(root, "role") == ["timer"]
      assert LazyHTML.attribute(root, "aria-label") == ["Tempo da jogada: 42 segundos"]
      assert LazyHTML.attribute(root, "data-warning") == ["false"]
      assert LazyHTML.text(root) =~ "0:42"

      html = render_component(&turn_timer/1, %{id: "timer", seconds_left: 1, limit: 60})
      root = html |> LazyHTML.from_fragment() |> LazyHTML.query("#timer")
      assert LazyHTML.attribute(root, "aria-label") == ["Tempo da jogada: 1 segundo"]
    end

    test "turns to the warning style at ten seconds or less" do
      for {seconds, warning} <- [{11, "false"}, {10, "true"}, {9, "true"}, {0, "true"}] do
        html = render_component(&turn_timer/1, %{id: "timer", seconds_left: seconds, limit: 30})
        root = html |> LazyHTML.from_fragment() |> LazyHTML.query("#timer")
        assert LazyHTML.attribute(root, "data-warning") == [warning]
      end

      html = render_component(&turn_timer/1, %{id: "timer", seconds_left: 90, limit: 90})

      assert html |> LazyHTML.from_fragment() |> LazyHTML.query("#timer") |> LazyHTML.text() =~
               "1:30"
    end
  end

  describe "turn_banner/1 countdown" do
    defp timed_match(your_turn?) do
      %Forka.Games.MatchView{
        status: :playing,
        your_turn?: your_turn?,
        viewer_status: :alive,
        current_player_id: "p1",
        current_player_username: "lia",
        players: [%{id: "p1", username: "lia"}],
        turn_timer: %{seconds: 30, deadline_at: nil, timeout: nil}
      }
    end

    defp status_text(html) do
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#match-turn-timer-status")
      |> LazyHTML.text()
      |> String.trim()
    end

    test "shows the countdown and an empty status region while the match has a countdown" do
      html = render_component(&turn_banner/1, %{match: timed_match(true), seconds_left: 25})
      doc = LazyHTML.from_fragment(html)

      assert doc |> LazyHTML.query("#match-turn-banner #match-turn-timer") |> LazyHTML.text() =~
               "0:25"

      status = LazyHTML.query(doc, "#match-turn-timer-status")
      assert LazyHTML.attribute(status, "role") == ["status"]
      assert status_text(html) == ""

      html = render_component(&turn_banner/1, %{match: timed_match(true), seconds_left: nil})

      assert html
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("#match-turn-timer")
             |> Enum.count() ==
               0
    end

    test "says the warning to the player on turn only from ten seconds, and only once announced" do
      warn = fn your_turn?, seconds, announce? ->
        render_component(&turn_banner/1, %{
          match: timed_match(your_turn?),
          seconds_left: seconds,
          announce_warning: announce?
        })
        |> status_text()
      end

      assert warn.(true, 11, true) == ""
      assert warn.(true, 10, true) == "Sua vez acaba em 10 segundos ou menos."
      assert warn.(true, 9, true) == "Sua vez acaba em 10 segundos ou menos."
      assert warn.(false, 9, true) == ""
      assert warn.(true, 9, false) == ""
    end

    test "D-9: the ring counts 30 s on an offline player's turn, the room's limit otherwise" do
      dash = fn offline? ->
        match = %Forka.Games.MatchView{
          status: :playing,
          your_turn?: false,
          viewer_status: :alive,
          current_player_id: "p1",
          current_player_username: "bruno",
          players: [
            %{id: "p1", username: "bruno", status: :alive, offline?: offline?},
            %{id: "p2", username: "lia", status: :alive, offline?: false}
          ],
          turn_timer: %{seconds: 90, deadline_at: nil, timeout: nil}
        }

        render_component(&turn_banner/1, %{match: match, seconds_left: 15})
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#match-turn-timer circle[stroke-dasharray]")
        |> LazyHTML.attribute("stroke-dasharray")
      end

      assert dash.(true) == ["47.1 94.2"]
      assert dash.(false) == ["15.7 94.2"]
    end
  end
end
