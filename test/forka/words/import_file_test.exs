defmodule Forka.Words.ImportFileTest do
  use ExUnit.Case, async: true

  alias Forka.Words.ImportFile

  @header "category,language,name,hint\n"

  test "D-7: reads columns in any order, past a BOM and blank lines, and trims each field" do
    content = "\uFEFFHint, name ,language,category\r\n\r\n Rei e rainha , Xadrez ,PT, Jogos \r\n"

    assert ImportFile.parse(content) ==
             {:ok,
              [
                %{
                  line: 3,
                  raw: " Rei e rainha , Xadrez ,PT, Jogos ",
                  category: %{name: "Jogos", language: "pt"},
                  name: "Xadrez",
                  hint: "Rei e rainha",
                  error: nil
                }
              ]}
  end

  test "DW-7: refuses a file that is not UTF-8 or misses a column, and says which" do
    assert ImportFile.parse(@header <> <<"Jogos,pt,le", 0xE3, "o,">>) == {:error, :not_utf8}
    assert ImportFile.parse(@header <> "Jogos,pt,a\0b,") == {:error, :not_utf8}

    assert ImportFile.parse("category,name\nJogos,xadrez") ==
             {:error, {:missing_columns, ["language", "hint"]}}

    for content <- ["", "category;language;name;hint\nJogos;pt;xadrez;"] do
      assert ImportFile.parse(content) ==
               {:error, {:missing_columns, ["category", "language", "name", "hint"]}}
    end
  end

  test "DW-1, D-2, D-3, D-6: says the first thing wrong with each row" do
    long = &String.duplicate("a", &1)

    for {row, error} <- [
          {"Jogos,pt,xadrez,#{long.(120)}", nil},
          {"Jogos,pt,xadrez,#{long.(121)}", :hint_long},
          {"Jogos,pt,xadrez", nil},
          {"Jogos,pt,xadrez,Rei,,", nil},
          {"Jogos,pt,xadrez,Rei, rainha", :extra_fields},
          {~s|Jogos,pt,xadrez,"Rei, rainha"|, nil},
          {~s|Jogos,pt,xadrez,"Rei|, :quotes},
          {"Jogos,pt,xadrez," <> long.(2_500), :line_long},
          {"Esportes,es,fútbol,", :language},
          {"Jogos,,xadrez,", :language},
          {",pt,xadrez,", :category_blank},
          {"J,pt,xadrez,", :category_short},
          {"#{long.(255)},pt,xadrez,", nil},
          {"#{long.(256)},pt,xadrez,", :category_long},
          {"Jogos,pt,,", :blank},
          {"Jogos,pt,r2d2,", :characters},
          {"Jogos,pt,a--b,", :separators}
        ] do
      assert {:ok, [%{line: 2, error: ^error}]} = ImportFile.parse(@header <> row)
    end
  end
end
