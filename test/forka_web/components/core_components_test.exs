defmodule ForkaWeb.CoreComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest
  import ForkaWeb.CoreComponents

  alias Phoenix.Component
  alias Phoenix.HTML
  alias Phoenix.LiveView.JS

  describe "button/1" do
    test "renders variants, sizes, full width, and disabled state" do
      for variant <- ~w(primary secondary link danger danger-link ghost),
          size <- ~w(sm md lg) do
        html =
          render_component(&button/1, %{
            variant: variant,
            size: size,
            full: true,
            disabled: true,
            inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Enviar" end}]
          })

        doc = LazyHTML.from_fragment(html)
        btn = LazyHTML.query(doc, "button")
        assert Enum.count(btn) == 1
        assert LazyHTML.text(btn) =~ "Enviar"
        assert LazyHTML.attribute(btn, "disabled") == [""]
        assert hd(LazyHTML.attribute(btn, "class")) =~ "w-full"
      end
    end

    test "adaptive variant is a 44px icon button on phones and a secondary button from lg" do
      html =
        render_component(&button/1, %{
          variant: "adaptive",
          id: "adaptive-button",
          "aria-label": "Menu",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Menu" end}]
        })

      doc = LazyHTML.from_fragment(html)
      btn = LazyHTML.query(doc, "button#adaptive-button")
      assert Enum.count(btn) == 1
      assert LazyHTML.attribute(btn, "aria-label") == ["Menu"]

      classes = btn |> LazyHTML.attribute("class") |> hd() |> String.split()
      assert "size-11" in classes
      assert "text-ink-muted" in classes
      assert "lg:w-auto" in classes
      assert "lg:ring-line-strong" in classes
      assert "lg:shadow-lip-secondary" in classes
      refute "px-4" in classes
    end

    test "renders an anchor link when navigate is provided" do
      html =
        render_component(&button/1, %{
          navigate: "/salas",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Salas" end}]
        })

      doc = LazyHTML.from_fragment(html)
      link = LazyHTML.query(doc, "a")
      assert LazyHTML.attribute(link, "href") == ["/salas"]
      assert LazyHTML.text(link) =~ "Salas"
    end
  end

  describe "icon_button/1" do
    test "renders accessible button and link variants" do
      btn_html =
        render_component(&icon_button/1, %{
          icon: "hero-arrow-left",
          aria_label: "Voltar"
        })

      btn_doc = LazyHTML.from_fragment(btn_html)
      assert LazyHTML.attribute(LazyHTML.query(btn_doc, "button"), "aria-label") == ["Voltar"]

      link_html =
        render_component(&icon_button/1, %{
          icon: "hero-arrow-left",
          aria_label: "Voltar",
          navigate: "/salas"
        })

      link_doc = LazyHTML.from_fragment(link_html)
      assert LazyHTML.attribute(LazyHTML.query(link_doc, "a"), "aria-label") == ["Voltar"]
      assert LazyHTML.attribute(LazyHTML.query(link_doc, "a"), "href") == ["/salas"]
    end
  end

  describe "input/1" do
    test "renders text, email, password, checkbox, select, textarea, hint, and errors" do
      for type <- ~w(text email password) do
        html =
          render_component(&input/1, %{
            id: "field-#{type}",
            name: "player[#{type}]",
            type: type,
            label: "Campo #{type}",
            hint: "Dica útil",
            value: "valor"
          })

        doc = LazyHTML.from_fragment(html)
        input_el = LazyHTML.query(doc, "input")
        assert LazyHTML.attribute(input_el, "type") == [type]
        assert hd(LazyHTML.attribute(input_el, "class")) =~ "ring-line-strong"
        assert hd(LazyHTML.attribute(input_el, "class")) =~ "focus:ring-brand-ink"
        assert LazyHTML.text(doc) =~ "Dica útil"
      end

      err_html =
        render_component(&input/1, %{
          id: "field-err",
          name: "player[email]",
          type: "email",
          label: "Email",
          hint: "Oculta quando há erro",
          errors: ["não pode ficar em branco"],
          value: ""
        })

      err_doc = LazyHTML.from_fragment(err_html)
      assert LazyHTML.text(err_doc) =~ "não pode ficar em branco"
      refute LazyHTML.text(err_doc) =~ "Oculta quando há erro"

      cb_html =
        render_component(&input/1, %{
          id: "field-cb",
          name: "player[remember]",
          type: "checkbox",
          label: "Lembrar",
          value: true
        })

      assert LazyHTML.attribute(
               LazyHTML.query(LazyHTML.from_fragment(cb_html), "input[type=checkbox]"),
               "checked"
             ) == [""]

      sel_html =
        render_component(&input/1, %{
          id: "field-sel",
          name: "room[lang]",
          type: "select",
          label: "Idioma",
          prompt: "Escolha",
          options: [{"Português", "pt-BR"}, {"English", "en"}],
          value: "pt-BR"
        })

      sel_doc = LazyHTML.from_fragment(sel_html)
      assert LazyHTML.text(sel_doc) =~ "Português"

      assert hd(LazyHTML.attribute(LazyHTML.query(sel_doc, "select"), "class")) =~
               "ring-line-strong"

      ta_html =
        render_component(&input/1, %{
          id: "field-ta",
          name: "room[note]",
          type: "textarea",
          label: "Nota",
          value: "Olá"
        })

      ta_doc = LazyHTML.from_fragment(ta_html)
      ta_el = LazyHTML.query(ta_doc, "textarea")
      assert LazyHTML.text(ta_el) =~ "Olá"
      assert hd(LazyHTML.attribute(ta_el, "class")) =~ "ring-line-strong"
    end

    test "letter tiles use the control-border and focus-ring tokens (3:1)" do
      html =
        render_component(&input/1, %{
          id: "code",
          name: "room_code[code]",
          type: "text",
          label: "Código",
          value: "K",
          tiles: ["K"]
        })

      doc = LazyHTML.from_fragment(html)

      tile_classes = fn index ->
        [class] = doc |> LazyHTML.query("#code-tile-#{index}") |> LazyHTML.attribute("class")
        String.split(class)
      end

      for index <- 0..5 do
        assert "ring-line-strong" in tile_classes.(index)
        refute "ring-line" in tile_classes.(index)
      end

      assert "group-focus-within:ring-brand-ink" in tile_classes.(1)
      refute "group-focus-within:ring-brand" in tile_classes.(1)
      refute "group-focus-within:ring-brand-ink" in tile_classes.(2)
    end

    test "renders from a Phoenix.HTML.FormField" do
      form = Component.to_form(%{"name" => "Lia"}, as: :player)

      html =
        render_component(&input/1, %{
          field: form[:name],
          label: "Nome"
        })

      doc = LazyHTML.from_fragment(html)
      assert LazyHTML.attribute(LazyHTML.query(doc, "input"), "value") == ["Lia"]
    end

    test "associates hints and errors with aria-describedby and aria-invalid" do
      hint_html =
        render_component(&input/1, %{
          id: "field-hint",
          name: "player[password]",
          type: "password",
          label: "Senha",
          hint: "Mínimo de 12 caracteres.",
          value: ""
        })

      hint_doc = LazyHTML.from_fragment(hint_html)
      hint_input = LazyHTML.query(hint_doc, "input#field-hint")
      assert LazyHTML.attribute(hint_input, "aria-invalid") == []
      assert LazyHTML.attribute(hint_input, "aria-describedby") == ["field-hint-feedback"]

      assert LazyHTML.text(LazyHTML.query(hint_doc, "#field-hint-feedback")) =~
               "Mínimo de 12 caracteres."

      err_html =
        render_component(&input/1, %{
          id: "field-invalid",
          name: "player[email]",
          type: "email",
          label: "E-mail",
          errors: ["deve conter @ e não ter espaços"],
          value: "invalid"
        })

      err_doc = LazyHTML.from_fragment(err_html)
      err_input = LazyHTML.query(err_doc, "input#field-invalid")
      assert LazyHTML.attribute(err_input, "aria-invalid") == ["true"]
      assert LazyHTML.attribute(err_input, "aria-describedby") == ["field-invalid-feedback"]

      assert LazyHTML.text(LazyHTML.query(err_doc, "#field-invalid-feedback")) =~
               "deve conter @ e não ter espaços"

      plain_html =
        render_component(&input/1, %{
          id: "field-plain",
          name: "player[email]",
          type: "email",
          label: "E-mail",
          value: ""
        })

      plain_doc = LazyHTML.from_fragment(plain_html)
      plain_input = LazyHTML.query(plain_doc, "input#field-plain")
      assert LazyHTML.attribute(plain_input, "aria-invalid") == []
      assert LazyHTML.attribute(plain_input, "aria-describedby") == []
    end
  end

  describe "input/1 with several errors" do
    test "every DOM id is unique and aria-describedby points at the feedback group" do
      html =
        render_component(&input/1, %{
          id: "field-many",
          name: "player[username]",
          label: "Usuário",
          errors: ["é muito curto", "tem caracteres não permitidos"],
          value: "a!"
        })

      doc = LazyHTML.from_fragment(html)
      ids = doc |> LazyHTML.query("[id]") |> Enum.flat_map(&LazyHTML.attribute(&1, "id"))
      assert ids == Enum.uniq(ids)

      input = LazyHTML.query(doc, "input#field-many")
      assert LazyHTML.attribute(input, "aria-describedby") == ["field-many-feedback"]
      feedback = LazyHTML.text(LazyHTML.query(doc, "#field-many-feedback"))
      assert feedback =~ "é muito curto"
      assert feedback =~ "tem caracteres não permitidos"
    end
  end

  describe "switch/1 and segmented_control/1" do
    test "switch renders role=switch, aria-checked, label, and description" do
      html =
        render_component(&switch/1, %{
          id: "sound-switch",
          checked: true,
          label: "Sons do jogo",
          description: "Tocar efeitos sonoros"
        })

      doc = LazyHTML.from_fragment(html)
      sw = LazyHTML.query(doc, "[role=switch]")
      assert LazyHTML.attribute(sw, "aria-checked") == ["true"]
      assert LazyHTML.attribute(sw, "aria-labelledby") == ["sound-switch-label"]
      assert LazyHTML.text(doc) =~ "Sons do jogo"
      assert LazyHTML.text(doc) =~ "Tocar efeitos sonoros"
    end

    test "AC-01: a switch is a 44px target, says its help line, and takes its look from aria-checked alone" do
      doc =
        for checked <- [true, false] do
          render_component(&switch/1, %{
            id: "game-switch",
            checked: checked,
            label: "Animações",
            description: "Corda, confete e pódio."
          })
          |> LazyHTML.from_fragment()
        end

      [on, off] = Enum.map(doc, &LazyHTML.query(&1, "button#game-switch"))
      assert LazyHTML.attribute(on, "aria-describedby") == ["game-switch-description"]

      assert LazyHTML.text(LazyHTML.query(hd(doc), "#game-switch-description")) =~
               "Corda, confete e pódio."

      assert "h-11" in String.split(hd(LazyHTML.attribute(on, "class")))

      # Only aria-checked may differ: a client hook changes nothing else.
      assert LazyHTML.to_html(on) ==
               String.replace(
                 LazyHTML.to_html(off),
                 ~s|aria-checked="false"|,
                 ~s|aria-checked="true"|
               )
    end

    test "segmented_control renders radiogroup and radio options" do
      html =
        render_component(&segmented_control/1, %{
          id: "lang-seg",
          label: "Idioma",
          value: "pt",
          cols: 2,
          on_select: "set_lang",
          options: [{"pt", "PT-BR"}, {"en", "EN"}]
        })

      doc = LazyHTML.from_fragment(html)
      group = LazyHTML.query(doc, "[role=radiogroup]")
      assert LazyHTML.attribute(group, "aria-label") == ["Idioma"]
      assert LazyHTML.attribute(group, "phx-hook") == ["SegmentedControl"]
      radios = LazyHTML.query(doc, "[role=radio]")
      assert Enum.count(radios) == 2
      assert LazyHTML.attribute(radios, "aria-checked") == ["true", "false"]
      assert LazyHTML.attribute(radios, "tabindex") == ["0", "-1"]
      assert LazyHTML.attribute(radios, "phx-click") == ["set_lang", "set_lang"]
      assert LazyHTML.attribute(radios, "phx-value-option") == ["pt", "en"]
      assert LazyHTML.attribute(radios, "phx-value-value") == []

      unmatched_html =
        render_component(&segmented_control/1, %{
          id: "lang-seg-empty",
          label: "Idioma",
          value: "es",
          on_select: "set_lang",
          options: [{"pt", "PT-BR"}, {"en", "EN"}]
        })

      unmatched_radios = LazyHTML.query(LazyHTML.from_fragment(unmatched_html), "[role=radio]")
      assert LazyHTML.attribute(unmatched_radios, "tabindex") == ["0", "-1"]

      for bad_on_select <- [nil, ""] do
        assert_raise FunctionClauseError, fn ->
          render_component(&segmented_control/1, %{
            id: "lang-seg-invalid",
            label: "Idioma",
            value: "pt",
            on_select: bad_on_select,
            options: [{"pt", "PT-BR"}, {"en", "EN"}]
          })
        end
      end
    end
  end

  describe "card/1, chip/1, badge/1, avatar/1" do
    test "card renders article with aria-labelledby and slots" do
      html =
        render_component(&card/1, %{
          id: "room-card",
          bordered: true,
          badge: [%{__slot__: :badge, inner_block: fn _, _ -> "Aberta" end}],
          title: [%{__slot__: :title, inner_block: fn _, _ -> "Sala 1" end}],
          meta: [%{__slot__: :meta, inner_block: fn _, _ -> "2/6" end}],
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Corpo" end}],
          actions: [%{__slot__: :actions, inner_block: fn _, _ -> "Entrar" end}]
        })

      doc = LazyHTML.from_fragment(html)
      article = LazyHTML.query(doc, "article")
      assert LazyHTML.attribute(article, "aria-labelledby") == ["room-card-title"]
      assert LazyHTML.text(article) =~ "Sala 1"
      assert LazyHTML.text(article) =~ "Entrar"
    end

    test "card supports inline_header layout and responsive padding" do
      html =
        render_component(&card/1, %{
          id: "inline-card",
          padding: "responsive",
          layout: "inline_header",
          bordered: true,
          title: [%{__slot__: :title, inner_block: fn _, _ -> "Noite de palavras" end}],
          badge: [%{__slot__: :badge, inner_block: fn _, _ -> "Na sala" end}],
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "de Lia" end}],
          actions: [%{__slot__: :actions, inner_block: fn _, _ -> "Entrar" end}]
        })

      doc = LazyHTML.from_fragment(html)
      article = LazyHTML.query(doc, "article#inline-card")

      assert LazyHTML.attribute(article, "aria-labelledby") == ["inline-card-title"]
      assert hd(LazyHTML.attribute(article, "class")) =~ "p-4 sm:p-6"
      assert Enum.count(LazyHTML.query(doc, "h2#inline-card-title")) == 1
      assert LazyHTML.text(article) =~ "Noite de palavras"
      assert LazyHTML.text(article) =~ "Na sala"
      assert LazyHTML.text(article) =~ "de Lia"
      assert LazyHTML.text(article) =~ "Entrar"
    end

    test "card/1 supports padding none for edge-to-edge list cards" do
      html =
        render_component(&ForkaWeb.CoreComponents.card/1, %{
          id: "list-card",
          padding: "none",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Rows" end}]
        })

      doc = LazyHTML.from_fragment(html)
      article = LazyHTML.query(doc, "article#list-card")
      assert Enum.count(article) == 1
      assert hd(LazyHTML.attribute(article, "class")) =~ "p-0"
      assert hd(LazyHTML.attribute(article, "class")) =~ "bg-surface"
    end

    test "chip sets aria-pressed" do
      html =
        render_component(&chip/1, %{
          pressed: true,
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Animais" end}]
        })

      btn = LazyHTML.query(LazyHTML.from_fragment(html), "button")
      assert LazyHTML.attribute(btn, "aria-pressed") == ["true"]
    end

    test "badge renders all tones with optional icon" do
      for tone <- ~w(neutral brand accent success warning danger) do
        html =
          render_component(&badge/1, %{
            tone: tone,
            icon: "hero-check-circle-micro",
            inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> tone end}]
          })

        assert LazyHTML.text(LazyHTML.from_fragment(html)) =~ tone
      end
    end

    test "avatar renders player colors 1..6, sizes, and eliminated state" do
      for idx <- 1..6, size <- ~w(xs sm md lg) do
        html = render_component(&avatar/1, %{name: "Bruno", player_index: idx, size: size})
        doc = LazyHTML.from_fragment(html)
        span = LazyHTML.query(doc, "span")
        assert LazyHTML.text(span) =~ "B"
        assert hd(LazyHTML.attribute(span, "class")) =~ "bg-player-#{idx}"
      end

      elim_html = render_component(&avatar/1, %{initial: "a", eliminated: true})
      elim_span = LazyHTML.query(LazyHTML.from_fragment(elim_html), "span")
      assert LazyHTML.text(elim_span) =~ "A"
      assert hd(LazyHTML.attribute(elim_span, "class")) =~ "bg-sunken"
    end

    test "eliminated avatar on_dark uses the hero-out fill instead of the sunken disc" do
      on_dark_class =
        render_component(&avatar/1, %{name: "Duda", eliminated: true, on_dark: true})
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("span")
        |> LazyHTML.attribute("class")
        |> hd()

      assert on_dark_class =~ "bg-hero-out"
      assert on_dark_class =~ "text-hero-ink"
      assert on_dark_class =~ "shadow-none"
      refute on_dark_class =~ "bg-sunken"
      refute on_dark_class =~ "ring-line"

      light_class =
        render_component(&avatar/1, %{name: "Duda", eliminated: true})
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("span")
        |> LazyHTML.attribute("class")
        |> hd()

      assert light_class =~ "bg-sunken"
      refute light_class =~ "bg-hero-out"

      alive_class =
        render_component(&avatar/1, %{name: "Duda", player_index: 2, on_dark: true})
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("span")
        |> LazyHTML.attribute("class")
        |> hd()

      assert alive_class =~ "bg-player-2"
      refute alive_class =~ "bg-hero-out"
    end
  end

  describe "overlays, feedback, and data components" do
    test "modal and bottom_sheet support dialog and alertdialog roles" do
      modal_html =
        render_component(&modal/1, %{
          id: "m1",
          show: true,
          role: "alertdialog",
          title: [%{__slot__: :title, inner_block: fn _, _ -> "Desistir?" end}],
          description: [
            %{__slot__: :description, inner_block: fn _, _ -> "Você sai da partida." end}
          ],
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Conteúdo" end}],
          actions: [%{__slot__: :actions, inner_block: fn _, _ -> "Confirmar" end}]
        })

      m_doc = LazyHTML.from_fragment(modal_html)

      assert LazyHTML.attribute(LazyHTML.query(m_doc, "[role=alertdialog]"), "aria-modal") == [
               "true"
             ]

      assert LazyHTML.text(m_doc) =~ "Desistir?"
      [default_remove] = LazyHTML.attribute(LazyHTML.query(m_doc, "#m1"), "phx-remove")
      assert default_remove =~ "pop_focus"

      focused_modal_html =
        render_component(&modal/1, %{
          id: "m2",
          show: true,
          focus_on_close: "#trigger-btn",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Conteúdo" end}]
        })

      [custom_remove] =
        focused_modal_html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#m2")
        |> LazyHTML.attribute("phx-remove")

      assert custom_remove =~ "focus"
      assert custom_remove =~ "#trigger-btn"
      refute custom_remove =~ "pop_focus"

      for tone <- ~w(hero light) do
        sheet_html =
          render_component(&bottom_sheet/1, %{
            id: "s-#{tone}",
            tone: tone,
            title: [%{__slot__: :title, inner_block: fn _, _ -> "Cura!" end}],
            description: [
              %{
                __slot__: :description,
                inner_block: fn _, _ -> "Você ganhou uma nova corda para a próxima palavra." end
              }
            ],
            inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Nova corda" end}]
          })

        s_doc = LazyHTML.from_fragment(sheet_html)

        assert LazyHTML.attribute(LazyHTML.query(s_doc, "[role=dialog]"), "aria-modal") == [
                 "true"
               ]

        container_class =
          hd(LazyHTML.attribute(LazyHTML.query(s_doc, "#s-#{tone}-container"), "class"))

        assert container_class =~ "max-h-full"
        # The wrapper never scrolls (FocusWrap would take focus); its content does
        refute container_class =~ "overflow-y-auto"
        assert Enum.count(LazyHTML.query(s_doc, "#s-#{tone}-content.overflow-y-auto")) == 1
        assert Enum.count(LazyHTML.query(s_doc, ".sticky.top-0")) == 1
        assert Enum.count(LazyHTML.query(s_doc, "#s-#{tone}-description")) == 1
        assert Enum.empty?(LazyHTML.query(s_doc, ".sticky.top-0 #s-#{tone}-description"))
        assert LazyHTML.text(s_doc) =~ "Cura!"
      end
    end

    test "bottom_sheet cura variant uses hero gradient, omits close header, and honors focus targets" do
      html =
        render_component(&bottom_sheet/1, %{
          id: "cura-sheet",
          show: true,
          variant: "cura",
          on_cancel: JS.push("dismiss_word_completion"),
          aria_labelledby: "cura-heading",
          aria_describedby: "cura-subtitle",
          focus_on_open: "#cura-cta",
          focus_on_close: "#match-turn-heading",
          inner_block: [
            %{
              __slot__: :inner_block,
              inner_block: fn _, _ ->
                HTML.raw(
                  ~s|<h2 id="cura-heading">Palavra completa!</h2><p id="cura-subtitle">Detalhes</p>|
                )
              end
            }
          ],
          actions: [
            %{
              __slot__: :actions,
              inner_block: fn _, _ ->
                HTML.raw(~s|<button id="cura-cta" type="button">Próxima</button>|)
              end
            }
          ]
        })

      doc = LazyHTML.from_fragment(html)
      root = LazyHTML.query(doc, "#cura-sheet")
      dialog = LazyHTML.query(doc, ~s|#cura-sheet [role="dialog"]|)
      container = LazyHTML.query(doc, "#cura-sheet-container")

      assert LazyHTML.attribute(dialog, "aria-modal") == ["true"]
      assert LazyHTML.attribute(dialog, "aria-labelledby") == ["cura-heading"]
      assert LazyHTML.attribute(dialog, "aria-describedby") == ["cura-subtitle"]
      assert hd(LazyHTML.attribute(dialog, "class")) =~ "items-end"

      assert Enum.count(LazyHTML.query(doc, "#cura-sheet-bg")) == 1
      assert Enum.empty?(LazyHTML.query(doc, ".sticky.top-0"))
      assert Enum.empty?(LazyHTML.query(doc, ~s|button[aria-label="fechar"]|))

      container_class = hd(LazyHTML.attribute(container, "class"))
      assert container_class =~ "bg-linear-to-b"
      assert container_class =~ "from-hero"
      assert container_class =~ "to-hero-2"
      assert LazyHTML.attribute(container, "phx-key") == ["escape"]
      refute Enum.empty?(LazyHTML.attribute(container, "phx-click-away"))
      refute Enum.empty?(LazyHTML.attribute(container, "phx-window-keydown"))

      [on_mount] = LazyHTML.attribute(root, "phx-mounted")
      assert on_mount =~ "focus"
      assert on_mount =~ "#cura-cta"
      [on_remove] = LazyHTML.attribute(root, "phx-remove")
      assert on_remove =~ "focus"
      assert on_remove =~ "#match-turn-heading"
      [on_cancel] = LazyHTML.attribute(root, "data-cancel")
      assert on_cancel =~ "dismiss_word_completion"
      assert on_cancel =~ "phx-remove"
    end

    test "bottom_sheet variant=moment uses solid bg-hero without EX-02 gradient, omits close header, and keeps focus and reduced motion" do
      html =
        render_component(&bottom_sheet/1, %{
          id: "elim-sheet",
          show: true,
          variant: "moment",
          aria_labelledby: "elim-title",
          aria_describedby: "elim-desc",
          focus_on_open: "#elim-cta",
          focus_on_close: "#match-turn-heading",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Sua corda rompeu" end}],
          actions: [%{__slot__: :actions, inner_block: fn _, _ -> "Assistir até o fim" end}]
        })

      doc = LazyHTML.from_fragment(html)
      root = LazyHTML.query(doc, "#elim-sheet")
      dialog = LazyHTML.query(doc, ~s|#elim-sheet [role="dialog"]|)
      panel = LazyHTML.query(doc, "#elim-sheet-container")
      bg = LazyHTML.query(doc, "#elim-sheet-bg")

      assert hd(LazyHTML.attribute(root, "class")) =~ "fixed inset-0 z-50"
      assert hd(LazyHTML.attribute(root, "phx-mounted")) =~ "#elim-cta"
      assert hd(LazyHTML.attribute(root, "phx-remove")) =~ "#match-turn-heading"
      assert LazyHTML.attribute(dialog, "aria-modal") == ["true"]
      assert LazyHTML.attribute(dialog, "aria-labelledby") == ["elim-title"]
      assert LazyHTML.attribute(dialog, "aria-describedby") == ["elim-desc"]

      panel_class = hd(LazyHTML.attribute(panel, "class"))
      assert panel_class =~ "bg-hero"
      assert panel_class =~ "text-hero-ink"
      assert panel_class =~ "motion-reduce:transition-none"
      refute panel_class =~ "bg-linear-to-b"
      refute panel_class =~ "from-hero"

      assert hd(LazyHTML.attribute(bg, "class")) =~ "motion-reduce:transition-none"
      assert Enum.empty?(LazyHTML.query(doc, ~s|#elim-sheet button[aria-label]|))
    end

    test "bottom_sheet supports custom close_label on default and frameless light variant=confirm alertdialog" do
      menu_html =
        render_component(&bottom_sheet/1, %{
          id: "rules-sheet",
          show: true,
          tone: "light",
          close_label: "Fechar menu",
          aria_describedby: "rules-body",
          focus_on_open: "#rules-sheet-close",
          focus_on_close: "#match-menu-button",
          title: [%{__slot__: :title, inner_block: fn _, _ -> "Menu da partida" end}],
          inner_block: [
            %{
              __slot__: :inner_block,
              inner_block: fn _, _ -> HTML.raw(~s|<div id="rules-body">Regras</div>|) end
            }
          ]
        })

      menu_doc = LazyHTML.from_fragment(menu_html)
      close_btn = LazyHTML.query(menu_doc, "#rules-sheet-close")
      assert LazyHTML.attribute(close_btn, "aria-label") == ["Fechar menu"]

      assert LazyHTML.attribute(
               LazyHTML.query(menu_doc, ~s|#rules-sheet [role="dialog"]|),
               "aria-describedby"
             ) == ["rules-body"]

      assert hd(LazyHTML.attribute(LazyHTML.query(menu_doc, "#rules-sheet"), "phx-mounted")) =~
               "#rules-sheet-close"

      assert hd(LazyHTML.attribute(LazyHTML.query(menu_doc, "#rules-sheet"), "phx-remove")) =~
               "#match-menu-button"

      confirm_html =
        render_component(&bottom_sheet/1, %{
          id: "confirm-sheet",
          show: true,
          variant: "confirm",
          tone: "light",
          role: "alertdialog",
          aria_labelledby: "c-title",
          aria_describedby: "c-desc",
          focus_on_open: "#c-cancel",
          focus_on_close: "#match-menu-button",
          on_cancel: JS.push("close_match_menu"),
          inner_block: [
            %{
              __slot__: :inner_block,
              inner_block: fn _, _ ->
                HTML.raw(~s|<h2 id="c-title">Desistir?</h2><p id="c-desc">Detalhes</p>|)
              end
            }
          ],
          actions: [
            %{
              __slot__: :actions,
              inner_block: fn _, _ ->
                HTML.raw(
                  ~s|<button id="c-go" type="button">Desistir</button><button id="c-cancel" type="button">Continuar</button>|
                )
              end
            }
          ]
        })

      c_doc = LazyHTML.from_fragment(confirm_html)
      root = LazyHTML.query(c_doc, "#confirm-sheet")
      dialog = LazyHTML.query(c_doc, ~s|#confirm-sheet [role="alertdialog"]|)
      panel = LazyHTML.query(c_doc, "#confirm-sheet-container")

      assert hd(LazyHTML.attribute(root, "class")) =~ "fixed inset-0 z-50"
      assert hd(LazyHTML.attribute(root, "phx-mounted")) =~ "#c-cancel"
      assert hd(LazyHTML.attribute(root, "phx-remove")) =~ "#match-menu-button"
      assert LazyHTML.attribute(dialog, "aria-modal") == ["true"]
      assert LazyHTML.attribute(dialog, "aria-labelledby") == ["c-title"]
      assert LazyHTML.attribute(dialog, "aria-describedby") == ["c-desc"]

      panel_class = hd(LazyHTML.attribute(panel, "class"))
      assert panel_class =~ "bg-surface"
      assert panel_class =~ "text-ink"
      assert panel_class =~ "motion-reduce:transition-none"
      assert Enum.empty?(LazyHTML.query(c_doc, ".sticky.top-0"))
      assert Enum.empty?(LazyHTML.query(c_doc, "#confirm-sheet-close"))
      assert LazyHTML.attribute(panel, "phx-key") == ["escape"]
      refute Enum.empty?(LazyHTML.attribute(panel, "phx-click-away"))
    end

    test "alert, status_toast, flash, empty_state, table, list, back render cleanly" do
      for tone <- ~w(info success warning danger) do
        a_html =
          render_component(&alert/1, %{
            tone: tone,
            title: "Aviso",
            inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Mensagem" end}]
          })

        assert LazyHTML.text(LazyHTML.from_fragment(a_html)) =~ "Mensagem"
      end

      toast_html =
        render_component(&status_toast/1, %{
          id: "t1",
          tone: "hero",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Link copiado" end}]
        })

      t_doc = LazyHTML.from_fragment(toast_html)
      assert LazyHTML.attribute(LazyHTML.query(t_doc, "[role=status]"), "aria-live") == ["polite"]

      flash_html =
        render_component(&flash/1, %{
          kind: :info,
          title: "Sucesso",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Salvo!" end}]
        })

      assert LazyHTML.text(LazyHTML.from_fragment(flash_html)) =~ "Salvo!"

      empty_html =
        render_component(&empty_state/1, %{
          icon: "hero-sparkles",
          title: "Nenhuma sala aberta",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Crie uma sala." end}]
        })

      assert LazyHTML.text(LazyHTML.from_fragment(empty_html)) =~ "Nenhuma sala aberta"

      table_html =
        render_component(&table/1, %{
          id: "players-table",
          rows: [%{id: 1, name: "Lia"}],
          col: [%{__slot__: :col, label: "Nome", inner_block: fn _, r -> r.name end}]
        })

      assert LazyHTML.text(LazyHTML.from_fragment(table_html)) =~ "Lia"

      list_html =
        render_component(&list/1, %{
          item: [%{__slot__: :item, title: "Idioma", inner_block: fn _, _ -> "PT-BR" end}]
        })

      assert LazyHTML.text(LazyHTML.from_fragment(list_html)) =~ "PT-BR"

      back_html =
        render_component(&back/1, %{
          navigate: "/",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Voltar" end}]
        })

      assert LazyHTML.attribute(LazyHTML.query(LazyHTML.from_fragment(back_html), "a"), "href") ==
               ["/"]
    end
  end

  describe "simple_form/1" do
    test "omits reserved alert region and keeps mt-8 spacing when :alert is not provided" do
      form = Component.to_form(%{}, as: :player)

      html =
        render_component(&simple_form/1, %{
          for: form,
          id: "sample_form",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Campo" end}]
        })

      doc = LazyHTML.from_fragment(html)
      assert Enum.empty?(LazyHTML.query(doc, "#sample_form-alert"))
      fields_class = hd(LazyHTML.attribute(LazyHTML.query(doc, "form > div"), "class"))
      assert fields_class =~ "mt-8"
      refute fields_class =~ "mt-4"
    end

    test "reserves accessible height for :alert slot across empty and populated states" do
      form = Component.to_form(%{}, as: :player)

      empty_html =
        render_component(&simple_form/1, %{
          for: form,
          id: "sample_form",
          alert: [%{__slot__: :alert, inner_block: fn _, _ -> "" end}],
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Campo" end}]
        })

      empty_doc = LazyHTML.from_fragment(empty_html)
      empty_alert_region = LazyHTML.query(empty_doc, "#sample_form-alert")
      assert Enum.count(empty_alert_region) == 1
      assert LazyHTML.attribute(empty_alert_region, "role") == []
      assert Enum.empty?(LazyHTML.query(empty_doc, ~s|#sample_form-alert [role="alert"]|))

      empty_alert_class = hd(LazyHTML.attribute(empty_alert_region, "class"))
      assert empty_alert_class =~ "min-h-24"
      assert empty_alert_class =~ "sm:min-h-16"

      empty_fields_class =
        hd(LazyHTML.attribute(LazyHTML.query(empty_doc, "form > div:last-child"), "class"))

      assert empty_fields_class =~ "mt-4"
      refute empty_fields_class =~ "mt-8"

      populated_html =
        render_component(&simple_form/1, %{
          for: form,
          id: "sample_form",
          alert: [
            %{
              __slot__: :alert,
              inner_block: fn _, _ -> Phoenix.HTML.raw(~s|<div role="alert">Erro</div>|) end
            }
          ],
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Campo" end}]
        })

      populated_doc = LazyHTML.from_fragment(populated_html)
      populated_alert_region = LazyHTML.query(populated_doc, "#sample_form-alert")
      assert Enum.count(populated_alert_region) == 1
      assert LazyHTML.attribute(populated_alert_region, "role") == []

      assert Enum.count(LazyHTML.query(populated_doc, ~s|#sample_form-alert [role="alert"]|)) == 1

      assert LazyHTML.text(LazyHTML.query(populated_doc, ~s|#sample_form-alert [role="alert"]|)) =~
               "Erro"
    end
  end

  describe "flash/1 and flash_group/1" do
    test "flash_group reserves a sticky slot, toggles non-dismissible disconnect notices via hidden attribute, and keeps ordinary fade transitions" do
      long_info =
        "Se este e-mail estiver cadastrado, você receberá as instruções para redefinir sua senha em instantes."

      html =
        render_component(&flash_group/1, %{
          flash: %{"info" => long_info, "error" => "Algo deu errado."}
        })

      doc = LazyHTML.from_fragment(html)
      group = LazyHTML.query(doc, "#flash-group")
      group_class = List.first(LazyHTML.attribute(group, "class"), "")

      assert group_class =~ "sticky"
      assert group_class =~ "top-[var(--flash-slot-top,0px)]"
      assert group_class =~ "pointer-events-none"
      assert group_class =~ "z-20"
      assert group_class =~ "h-24"
      assert group_class =~ "sm:h-16"
      refute group_class =~ "fixed"
      refute group_class =~ "z-50"

      for {id, expected_text} <- [
            {"#flash-info", long_info},
            {"#flash-error", "Algo deu errado."}
          ] do
        el = LazyHTML.query(doc, "#flash-group > #{id}")
        assert Enum.count(el) == 1
        assert LazyHTML.attribute(el, "role") == ["alert"]
        assert LazyHTML.attribute(el, "hidden") == []
        assert LazyHTML.text(el) =~ expected_text
        assert Enum.count(LazyHTML.query(el, "button[aria-label]")) == 1

        el_class = List.first(LazyHTML.attribute(el, "class"), "")
        assert el_class =~ "pointer-events-auto"
        assert el_class =~ "cursor-pointer"
        assert el_class =~ "absolute"
        assert el_class =~ "inset-0"
        assert el_class =~ "overflow-y-auto"
        assert el_class =~ "z-10"
        refute el_class =~ "hidden"
        refute el_class =~ "fixed"
        refute el_class =~ "z-50"

        click_js = List.first(LazyHTML.attribute(el, "phx-click"), "")
        assert click_js =~ "motion-safe:transition-opacity"
        assert click_js =~ "opacity-0"
        refute click_js =~ "translate-y-4"
        refute click_js =~ "scale-95"
      end

      for {id, expected_title, expected_text, expected_disconnected_target} <- [
            {"#client-error", "We can't find the internet", "Attempting to reconnect",
             ".phx-client-error #client-error"},
            {"#server-error", "Something went wrong!", "Hang in there while we get back on track",
             ".phx-server-error #server-error"}
          ] do
        el = LazyHTML.query(doc, "#flash-group > #{id}")
        assert Enum.count(el) == 1
        assert LazyHTML.attribute(el, "role") == ["alert"]
        assert LazyHTML.attribute(el, "hidden") == [""]
        assert LazyHTML.attribute(el, "phx-click") == []
        assert Enum.empty?(LazyHTML.query(el, "button"))
        assert LazyHTML.text(el) =~ expected_title
        assert LazyHTML.text(el) =~ expected_text

        el_class = List.first(LazyHTML.attribute(el, "class"), "")
        assert el_class =~ "pointer-events-auto"
        assert el_class =~ "absolute"
        assert el_class =~ "inset-0"
        assert el_class =~ "overflow-y-auto"
        assert el_class =~ "z-20"
        refute String.split(el_class) |> Enum.member?("hidden")
        refute el_class =~ "cursor-pointer"
        refute el_class =~ "fixed"
        refute el_class =~ "z-50"

        disconnected_js = List.first(LazyHTML.attribute(el, "phx-disconnected"), "")
        assert disconnected_js =~ "remove_attr"
        assert disconnected_js =~ ~s|"hidden"|
        assert disconnected_js =~ expected_disconnected_target
        refute disconnected_js =~ "motion-safe:transition-opacity"
        refute disconnected_js =~ "opacity-0"
        refute disconnected_js =~ "translate-y-4"
        refute disconnected_js =~ "scale-95"

        connected_js = List.first(LazyHTML.attribute(el, "phx-connected"), "")
        assert connected_js =~ "set_attr"
        assert connected_js =~ ~s|"hidden"|
        assert connected_js =~ id
        refute connected_js =~ "motion-safe:transition-opacity"
        refute connected_js =~ "opacity-0"
        refute connected_js =~ "translate-y-4"
        refute connected_js =~ "scale-95"
      end

      # Modals still use z-50 and show/2 and hide/2 with their original transitions untouched.
      modal_html =
        render_component(&modal/1, %{
          id: "m-stack",
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Conteúdo" end}]
        })

      modal_class =
        modal_html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#m-stack")
        |> LazyHTML.attribute("class")
        |> List.first("")

      assert modal_class =~ "z-50"
      assert inspect(show("#modal-container")) =~ "translate-y-4"
      assert inspect(hide("#modal-container")) =~ "translate-y-4"
    end

    test "flash/1 defaults to dismissible and omits close button, phx-click, and pointer cursor when dismissible is false" do
      default_html =
        render_component(&flash/1, %{
          id: "custom-dismissible",
          kind: :info,
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Ok" end}]
        })

      default_doc = LazyHTML.from_fragment(default_html)
      default_el = LazyHTML.query(default_doc, "#custom-dismissible")
      assert Enum.count(LazyHTML.query(default_el, "button[aria-label]")) == 1
      assert List.first(LazyHTML.attribute(default_el, "phx-click"), "") =~ "lv:clear-flash"
      assert List.first(LazyHTML.attribute(default_el, "class"), "") =~ "cursor-pointer"
      assert List.first(LazyHTML.attribute(default_el, "class"), "") =~ "pointer-events-auto"

      persistent_html =
        render_component(&flash/1, %{
          id: "custom-persistent",
          kind: :error,
          dismissible: false,
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Reconnect" end}]
        })

      persistent_doc = LazyHTML.from_fragment(persistent_html)
      persistent_el = LazyHTML.query(persistent_doc, "#custom-persistent")
      assert LazyHTML.attribute(persistent_el, "role") == ["alert"]
      assert LazyHTML.attribute(persistent_el, "phx-click") == []
      assert Enum.empty?(LazyHTML.query(persistent_el, "button"))
      persistent_class = List.first(LazyHTML.attribute(persistent_el, "class"), "")
      assert persistent_class =~ "pointer-events-auto"
      refute persistent_class =~ "cursor-pointer"
    end
  end
end
