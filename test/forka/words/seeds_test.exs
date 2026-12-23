defmodule Forka.Words.SeedsTest do
  use Forka.DataCase

  import ExUnit.CaptureLog

  alias Forka.Words.Word

  test "AC-02, AC-06: the seeds log each left-out word and add nothing the second time" do
    insert(:word, text: "gato", category: insert(:category, name: "Velha", language: "pt"))

    log = capture_log(fn -> Code.eval_file("priv/repo/seeds.exs") end)
    assert log =~ ~s|Left out "gato" (pt, Animais): is already a word in this language|

    # 240 words in each file: "gato" stays in its old category, the other 479 are added.
    assert Repo.aggregate(Word, :count) == 480

    capture_log(fn -> Code.eval_file("priv/repo/seeds.exs") end)
    assert Repo.aggregate(Word, :count) == 480
  end
end
