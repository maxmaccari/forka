defmodule Forka.Words.ImportTest do
  # Not async: an import locks the word tables until the test's transaction ends.
  use Forka.DataCase

  alias Forka.Scope
  alias Forka.Words
  alias Forka.Words.Category
  alias Forka.Words.ImportReport
  alias Forka.Words.Word

  @file_content """
  category,language,name,hint
  Jogos,pt,Xadrez,Rei e rainha no tabuleiro
  jogos,pt,DOMINO,
  Jogos,pt,dama,
  Esportes,pt,Damá,
  Esportes,pt,futebol,
  Esportes,en,futebol,
  Esportes,es,fútbol,Once
  Jogos,pt,,Peças
  """

  setup do
    games = insert(:category, name: "Jogos", language: "pt")
    insert(:word, text: "dominó", hint: "Peças", category: games)
    %{scope: Scope.for_admin(insert(:admin)), before: saved()}
  end

  defp group(category, language, counts) do
    Enum.into(counts, %{
      category: category,
      language: language,
      new: 0,
      duplicate: 0,
      invalid: 0,
      total: 0,
      new_category?: false
    })
  end

  defp saved, do: {Repo.aggregate(Category, :count), Repo.aggregate(Word, :count)}

  test "DW-1, DW-2, DW-4: the preview counts and explains every row and saves nothing", %{
    scope: scope,
    before: before
  } do
    assert Words.preview_import(scope, @file_content) ==
             {:ok,
              %ImportReport{
                new: 4,
                duplicate: 2,
                invalid: 2,
                groups: [
                  group("Jogos", "pt", new: 2, duplicate: 1, invalid: 1, total: 3),
                  group("Esportes", "en", new: 1, total: 1, new_category?: true),
                  group("Esportes", "pt", new: 1, duplicate: 1, total: 1, new_category?: true),
                  group("Esportes", "es", invalid: 1)
                ],
                left_out: [
                  %{
                    line: 3,
                    last_line: 3,
                    raw: "jogos,pt,DOMINO,",
                    language: "pt",
                    reason: :duplicate
                  },
                  %{
                    line: 5,
                    last_line: 5,
                    raw: "Esportes,pt,Damá,",
                    language: "pt",
                    reason: :duplicate
                  },
                  %{
                    line: 8,
                    last_line: 8,
                    raw: "Esportes,es,fútbol,Once",
                    language: "es",
                    reason: :language
                  },
                  %{
                    line: 9,
                    last_line: 9,
                    raw: "Jogos,pt,,Peças",
                    language: "pt",
                    reason: :blank
                  }
                ]
              }}

    assert saved() == before
  end

  test "DW-3, DW-5: the import does what the preview said", %{scope: scope} do
    assert {:ok, preview} = Words.preview_import(scope, @file_content)
    assert Words.import_file(scope, @file_content, preview) == {:ok, preview}

    words = Repo.all(from w in Word, join: c in assoc(w, :category), select: {c, w})

    assert Enum.sort(for {c, w} <- words, do: {c.name, c.language, w.text, w.hint}) == [
             {"Esportes", "en", "futebol", nil},
             {"Esportes", "pt", "futebol", nil},
             {"Jogos", "pt", "dama", nil},
             {"Jogos", "pt", "dominó", "Peças"},
             {"Jogos", "pt", "xadrez", "Rei e rainha no tabuleiro"}
           ]
  end

  test "DW-6: the same file again adds nothing and says so", %{scope: scope} do
    {:ok, _report} = confirm_file(scope, @file_content)
    imported = saved()

    assert {:ok, %{new: 0, duplicate: 6, invalid: 2}} =
             Words.preview_import(scope, @file_content)

    assert confirm_file(scope, @file_content) == {:error, :nothing_new}
    assert saved() == imported
  end

  test "EDGE: a file with no valid row can't be imported", %{scope: scope, before: before} do
    for rows <- ["", "Jogos,es,xadrez,\n,pt,xadrez,\n"] do
      content = "category,language,name,hint\n" <> rows
      assert confirm_file(scope, content) == {:error, :nothing_new}
    end

    assert Words.import_file(scope, "name", %ImportReport{}) ==
             {:error, {:missing_columns, ["category", "language", "hint"]}}

    assert saved() == before
  end

  test "D-8: only an admin previews or imports", %{before: before} do
    for scope <- [nil, Scope.for_player(insert(:player))] do
      assert Words.preview_import(scope, @file_content) == {:error, :unauthorized}
      assert Words.import_file(scope, @file_content, %ImportReport{}) == {:error, :unauthorized}
    end

    assert saved() == before
  end

  test "a word is never saved twice: a stale preview writes nothing", %{scope: scope} do
    {:ok, preview} = Words.preview_import(scope, @file_content)
    insert(:word, text: "xadrez", category: Repo.get_by!(Category, name: "Jogos"))
    before = saved()

    assert {:error, {:preview_changed, refreshed}} =
             Words.import_file(scope, @file_content, preview)

    assert refreshed.new == 3
    assert Words.preview_import(scope, @file_content) == {:ok, refreshed}
    assert saved() == before
    assert Words.import_file(scope, @file_content, refreshed) == {:ok, refreshed}
  end

  test "D-8: an import locks the same tables as a catalog publish, so the two queue", %{
    scope: scope
  } do
    assert {:ok, _report} = confirm_file(scope, @file_content)

    # The test's transaction still holds the import's locks.
    assert %{rows: [["categories"], ["words"]]} =
             Repo.query!("""
             SELECT relation::regclass::text FROM pg_locks
             WHERE pid = pg_backend_pid() AND mode = 'ShareRowExclusiveLock' ORDER BY 1
             """)
  end

  test "D-8: a file with more words than one statement can take is imported", %{scope: scope} do
    letters = Enum.map(?a..?z, &<<&1>>)
    names = for a <- letters, b <- letters, c <- letters, do: a <> b <> c
    rows = names |> Enum.take(11_000) |> Enum.map_join("\n", &"Siglas,pt,#{&1},")

    assert {:ok, %{new: 11_000}} =
             confirm_file(scope, "category,language,name,hint\n" <> rows)

    assert Repo.aggregate(Word, :count) == 11_001
  end

  test "F-01: confirming a file with a multiline quoted field never imports continuation lines",
       %{
         scope: scope
       } do
    content = """
    category,language,name,hint
    Revisao,pt,xadrez,"primeira linha
    Revisao,pt,dama,
    fim"
    Revisao,pt,dominó,
    """

    assert {:ok, %{new: 0, duplicate: 1, invalid: 1, left_out: left_out} = preview} =
             Words.preview_import(scope, content)

    assert Enum.map(left_out, &{&1.line, &1.last_line, &1.reason}) ==
             [{2, 4, :quotes}, {5, 5, :duplicate}]

    assert Words.import_file(scope, content, preview) == {:error, :nothing_new}
    refute Repo.get_by(Word, text: "dama")
  end

  test "F-02: an existing word with a too-long replacement clue is reported as duplicate", %{
    scope: scope
  } do
    long_hint = String.duplicate("a", 121)

    content = """
    category,language,name,hint
    Jogos,pt,DOMINÓ,#{long_hint}
    Jogos,pt,xadrez,#{long_hint}
    """

    assert {:ok, %{new: 0, duplicate: 1, invalid: 1, left_out: left_out}} =
             Words.preview_import(scope, content)

    assert Enum.map(left_out, &{&1.line, &1.reason}) == [{2, :duplicate}, {3, :hint_long}]
    assert Repo.get_by!(Word, text: "dominó").hint == "Peças"
  end

  defp confirm_file(scope, content) do
    {:ok, preview} = Words.preview_import(scope, content)
    Words.import_file(scope, content, preview)
  end
end
