defmodule ForkaWeb.Admin.WordImportLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Forka.Repo
  alias Forka.Words.Word

  @path "/admin/words/import"
  @header "category,language,name,hint\n"
  @four_rows @header <>
               "Jogos,pt,xadrez,Rei\nJogos,pt,CAFÉ,\nJogos,pt,,Peças\nEsportes,es,fútbol,Once"

  describe "with an admin" do
    setup :register_and_log_in_admin

    setup %{conn: conn} do
      insert(:word, text: "café", category: insert(:category, name: "Bebidas", language: "pt"))
      {:ok, view, _html} = live(conn, @path)
      %{view: view}
    end

    test "DW-1, DW-2, D-5: the preview counts and explains every row", %{view: view} do
      upload(view, @four_rows)

      assert has_element?(view, "#import-file", "palavras.csv · 4 linhas")

      for {id, count} <- [new: 1, duplicate: 1, invalid: 2],
          do: assert(has_element?(view, "#count-#{id} span:first-child", "#{count}"))

      assert has_element?(
               view,
               "#import-groups-list[phx-update=stream] tr:first-child th",
               "Jogos"
             )

      assert has_element?(
               view,
               "#import-groups-list[phx-update=stream] tr:last-child th",
               "Esportes"
             )

      assert has_element?(view, "#import-groups", ~s|"Jogos" (PT) é uma categoria nova|)
      assert has_element?(view, "#error-rows li", ~r/Linha 4:\s+falta o nome da palavra/)
      assert has_element?(view, "#error-rows li", ~r/Linha 5:\s+idioma "es" não existe/)
      assert has_element?(view, "#duplicate-rows li", ~r/Linha 3:\s+a palavra já existe/)
      assert has_element?(view, "#import-summary", "As 3 linhas repetidas ou com erro não entram")
      assert Repo.aggregate(Word, :count) == 1
    end

    test "DW-3, DW-6: confirming shows what was added; the same file adds nothing", %{view: view} do
      upload(view, @four_rows)
      view |> element("#confirm-import", "Importar 1 palavra") |> render_click()

      assert has_element?(view, "#import-result[role=status] h1", "1 palavra importada")

      assert has_element?(
               view,
               "#import-result-groups[phx-update=stream] li",
               ~r/Jogos\s+PT\s+\+1\s+1 no total/
             )

      assert has_element?(view, ~s|#import-result a[href="/admin/words"]|)

      view |> element("#show-left-out", "Ver as 3 que ficaram de fora") |> render_click()
      assert has_element?(view, "#error-rows li", "falta o nome da palavra.")

      render_click(view, "confirm")
      assert has_element?(view, "#import-result")
      assert Repo.aggregate(Word, :count) == 2

      upload(view, @four_rows)
      assert has_element?(view, "#import-summary", "Há linhas repetidas e linhas com erro")
      assert has_element?(view, "#confirm-import[disabled]")

      view |> element("#change-file") |> render_click()
      upload(view, @header <> "Bebidas,pt,CAFÉ,")
      assert has_element?(view, "#import-summary", "As palavras deste arquivo já existem")
      assert has_element?(view, "#confirm-import[disabled]")
    end

    test "B-03: a refused record names every line it covers, in preview and result", %{view: view} do
      upload(
        view,
        @header <>
          """
          Oceano,pt,cachalote,"Mergulha fundo
          Oceano,pt,arraia,Vive no mar
          Oceano,pt,enguia,Parece uma cobra"
          Oceano,pt,,Sem nome
          Oceano,pt,sardinha,Anda em cardume
          """
      )

      assert has_element?(view, "#error-rows li", ~r/Linhas 2 a 4:\s+as aspas não fecham/)
      assert has_element?(view, "#error-rows li", ~r/Linha 5:\s+falta o nome/)

      view |> element("#confirm-import", "Importar 1 palavra") |> render_click()
      view |> element("#show-left-out") |> render_click()

      assert has_element?(view, "#import-result")
      assert has_element?(view, "#error-rows li", ~r/Linhas 2 a 4:\s+as aspas não fecham/)
      assert has_element?(view, "#error-rows li", ~r/Linha 5:\s+falta o nome/)
    end

    test "EDGE: a file with no valid row can't be confirmed, even by force", %{view: view} do
      upload(view, @header <> "Jogos,es,xadrez,")
      assert has_element?(view, "#confirm-import[disabled]")
      render_click(view, "confirm")
      assert has_element?(view, "#import-summary", "Nenhuma linha pode entrar")
    end

    test "EDGE: changing the file or reloading starts again, nothing saved", context do
      upload(context.view, @four_rows)
      context.view |> element("#change-file") |> render_click()
      upload(context.view, @four_rows)
      {:ok, reloaded, _html} = live(context.conn, @path)

      assert has_element?(reloaded, "#import-form")
      refute has_element?(reloaded, "#confirm-import")
      assert Repo.aggregate(Word, :count) == 1
    end

    test "DW-7: a refused file says why", %{view: view} do
      for {content, reason} <- [
            {"category,language,name\nJogos,pt,xadrez", "Colunas que faltam: hint."},
            {@header <> <<"Jogos,pt,p", 0xE3, "o,">>, "não está em UTF-8"},
            {String.duplicate("a", 2_097_153), "passa de 2 MB"}
          ] do
        upload(view, content)
        assert has_element?(view, "#import-form [role=alert]", reason)
      end
    end

    test "D-5: a long list of rows left out can be read to its end", %{view: view} do
      upload(view, @header <> String.duplicate("Jogos,pt,,\n", 150))
      refute has_element?(view, "#error-rows li:nth-child(101)")

      view |> element("#show-more") |> render_click()
      assert has_element?(view, "#error-rows li:nth-child(150)")
      refute has_element?(view, "#show-more")
    end
  end

  test "D-1: only an admin reaches the import", %{conn: conn} do
    for conn <- [conn, log_in_player(conn, insert(:player))] do
      assert {:error, {:redirect, %{to: "/admin/log_in"}}} = live(conn, @path)
    end
  end

  defp upload(view, content) do
    file = %{name: "palavras.csv", content: content, type: "text/csv"}
    view |> file_input("#import-form", :csv, [file]) |> render_upload("palavras.csv")
  end
end
