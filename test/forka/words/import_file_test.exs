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
                  last_line: 3,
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

  test "DW-1, F-01: a multiline quoted field is one invalid row and its continuation is never a row" do
    content = """
    category,language,name,hint
    Revisao,pt,xadrez,"primeira linha
    Revisao,pt,dama,
    fim"
    Revisao,pt,dominó,
    """

    assert {:ok,
            [
              %{line: 2, raw: ~s|Revisao,pt,xadrez,"primeira linha|, error: :quotes},
              %{line: 5, raw: "Revisao,pt,dominó,", name: "dominó", error: nil}
            ]} = ImportFile.parse(content)

    escaped_and_blank = """
    category,language,name,hint
    Revisao,pt,xadrez,"primeira ""citacao""

    Revisao,pt,dama,"
    Revisao,pt,dominó,
    """

    assert {:ok,
            [
              %{line: 2, error: :quotes},
              %{line: 5, name: "dominó", error: nil}
            ]} = ImportFile.parse(escaped_and_blank)

    stray_quote_then_valid = """
    category,language,name,hint
    Revisao,pt,xa"drez,
    Revisao,pt,dominó,
    """

    assert {:ok,
            [
              %{line: 2, error: :quotes},
              %{line: 3, name: "dominó", error: nil}
            ]} = ImportFile.parse(stray_quote_then_valid)

    stray_quote_before_quoted_field = """
    category,language,name,hint
    Jogos,pt,xa"drez,"Rei
    Jogos,pt,dominó,
    """

    assert {:ok,
            [
              %{line: 2, error: :quotes},
              %{line: 3, name: "dominó", error: nil}
            ]} = ImportFile.parse(stray_quote_before_quoted_field)

    unclosed_then_row = """
    category,language,name,hint
    Revisao,pt,xadrez,"sem fechar
    Revisao,pt,dama,
    """

    assert {:ok,
            [
              %{line: 2, error: :quotes},
              %{line: 3, name: "dama", error: nil}
            ]} = ImportFile.parse(unclosed_then_row)

    unclosed_then_quoted_field = """
    category,language,name,hint
    Animais,pt,cachalote,"Mergulha fundo, e longe
    Animais,pt,orca,preta e branca
    Animais,pt,golfinho,"Salta, e brinca"
    Animais,pt,tubarao,dentes
    """

    assert {:ok,
            [
              %{line: 2, error: :quotes},
              %{line: 3, name: "orca", error: nil},
              %{line: 4, name: "golfinho", hint: "Salta, e brinca", error: nil},
              %{line: 5, name: "tubarao", error: nil}
            ]} = ImportFile.parse(unclosed_then_quoted_field)

    unclosed_then_multiline_closed = """
    category,language,name,hint
    Animais,pt,cachalote,"Mergulha fundo
    Animais,pt,orca,preta
    Animais,pt,baleia,"primeira linha
    segunda linha",extra
    Animais,pt,golfinho,inteligente
    """

    assert {:ok,
            [
              %{line: 2, error: :quotes},
              %{line: 3, name: "orca", error: nil},
              %{line: 4, error: :quotes},
              %{line: 6, name: "golfinho", error: nil}
            ]} = ImportFile.parse(unclosed_then_multiline_closed)
  end

  test "F-01: whitespace after a closing quote keeps continuation lines out of the import" do
    trailing_space =
      @header <>
        "Jogos,pt,xadrez,\"primeira linha\nJogos,pt,dama,\nfim\" \nJogos,pt,dominó,\n"

    assert {:ok,
            [
              %{line: 2, raw: ~s|Jogos,pt,xadrez,"primeira linha|, error: :quotes},
              %{line: 5, raw: "Jogos,pt,dominó,", name: "dominó", error: nil}
            ]} = ImportFile.parse(trailing_space)
  end

  test "B-03: a refused record says the last line it covers, a one-line row its own" do
    # Line 2 opens a quote that only the end of line 8 closes.
    content = """
    category,language,name,hint
    Oceano,pt,cachalote,"Mergulha fundo
    Oceano,pt,arraia,Vive no mar
    Oceano,pt,moreia,Vive no mar
    Oceano,pt,garoupa,Vive no mar
    Oceano,pt,robalo,Vive no mar
    Oceano,pt,linguado,Vive no mar
    Oceano,pt,enguia,Parece uma cobra"
    Oceano,pt,sardinha,Anda em cardume
    """

    for content <- [content, String.replace(content, "\n", "\r\n")] do
      assert {:ok,
              [
                %{line: 2, last_line: 8, error: :quotes},
                %{line: 9, last_line: 9, name: "sardinha", error: nil}
              ]} = ImportFile.parse(content)
    end

    assert {:ok, [%{line: 2, last_line: 2, error: :quotes}, %{line: 3, last_line: 3}]} =
             ImportFile.parse(@header <> ~s|Oceano,pt,orca,"Preta\nOceano,pt,arraia,|)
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
