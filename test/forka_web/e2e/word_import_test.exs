defmodule ForkaWeb.E2E.WordImportTest do
  use ForkaWeb.E2ECase, async: false

  @tag :tmp_dir
  test "Journey: admin imports a CSV from Words", context do
    admin = insert(:admin)
    insert(:word, text: "café", category: insert(:category, name: "Bebidas", language: "pt"))
    path = Path.join(context.tmp_dir, "palavras.csv")

    rows = ["Jogos,pt,xadrez,Rei", "Bebidas,pt,CAFE,", "Jogos,pt,,Sem nome"]
    File.write!(path, Enum.join(["category,language,name,hint" | rows], "\n"))

    context.conn
    |> visit(~p"/admin/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> fill_in("Email", with: admin.email)
    |> fill_in("Password", with: "Password1!456")
    |> click_button("Log in")
    |> assert_path(~p"/admin/categories")
    |> visit(~p"/admin/words")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_link("Import from a CSV file")
    |> assert_path(~p"/admin/words/import")
    |> assert_has("[data-phx-main].phx-connected")
    |> upload("Solte o CSV aqui ou escolha um arquivo", path, exact: false)
    |> assert_has("h1", text: "Confira antes de importar")
    |> assert_has("#count-new", text: "1")
    |> assert_has("#count-duplicate", text: "1")
    |> assert_has("#count-invalid", text: "1")
    |> assert_has("#left-out li", text: "Linha 3: a palavra já existe")
    |> assert_has("#left-out li", text: "Linha 4: falta o nome da palavra.")
    |> click_button("Importar 1 palavra")
    |> assert_has("h1", text: "1 palavra importada")
    |> click_link("Voltar para as palavras")
    |> assert_path(~p"/admin/words")
    |> assert_has("td", text: "xadrez")
  end
end
