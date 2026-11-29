defmodule Forka.Games.MatchView do
  @moduledoc """
  Participant-scoped read model for an active or finished match.

  Never carries unguessed word text; exposes only masked letter slots,
  word metadata, drawn turn order, and whose turn it is.
  """

  alias Forka.Games.Core.GameState
  alias Forka.Games.GameSummary
  alias Forka.Players.Player, as: AuthPlayer
  alias Forka.Scope

  @type player_entry :: %{id: Ecto.UUID.t(), username: String.t()}

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          name: String.t(),
          status: GameState.status(),
          max_players: integer(),
          player_count: non_neg_integer(),
          players: [player_entry()],
          category_names: [String.t()],
          total_words: non_neg_integer(),
          word_number: pos_integer() | nil,
          current_word_letters: [{:found, String.t()} | :hidden],
          current_word_category: String.t() | nil,
          current_word_letter_count: non_neg_integer(),
          current_player_id: Ecto.UUID.t() | nil,
          current_player_username: String.t() | nil,
          your_turn?: boolean()
        }

  defstruct [
    :id,
    :name,
    :status,
    :max_players,
    :player_count,
    :players,
    :category_names,
    :total_words,
    :word_number,
    :current_word_letters,
    :current_word_category,
    :current_word_letter_count,
    :current_player_id,
    :current_player_username,
    :your_turn?
  ]

  @doc "Projects a `%MatchView{}` from a `%GameSummary{}` for a seated viewer scope."
  @spec from_game_summary(Scope.t(), Ecto.UUID.t(), GameSummary.t(), [String.t()]) :: t()
  def from_game_summary(
        %Scope{player: %AuthPlayer{id: viewer_id}},
        game_id,
        %GameSummary{} = summary,
        category_names
      )
      when is_list(category_names) do
    players = players_from_map(summary.players)
    total_words = summary.total_words || 0
    current_id = summary.current_player_id
    word_summary = summary.current_word_summary

    %__MODULE__{
      id: game_id,
      name: summary.name,
      status: summary.game_status,
      max_players: summary.max_players,
      player_count: length(players),
      players: players,
      category_names: category_names,
      total_words: total_words,
      word_number: compute_word_number(summary.game_status, total_words, summary.remaining_words),
      current_word_letters: summary.current_word_letters || [],
      current_word_category: word_summary && word_summary.category,
      current_word_letter_count: (word_summary && word_summary.letters) || 0,
      current_player_id: current_id,
      current_player_username: find_username(players, current_id),
      your_turn?:
        summary.game_status == :playing and not is_nil(current_id) and current_id == viewer_id
    }
  end

  defp players_from_map(players_map) do
    players_map
    |> Enum.sort_by(fn {pos, _gp} -> pos end)
    |> Enum.map(fn {_pos, gp} -> %{id: gp.player.id, username: gp.player.username} end)
  end

  defp compute_word_number(:playing, total, remaining)
       when is_integer(total) and is_integer(remaining) and total >= remaining do
    total - remaining + 1
  end

  defp compute_word_number(_status, _total, _remaining), do: nil

  defp find_username(_players, nil), do: nil
  defp find_username(players, id), do: Enum.find_value(players, &if(&1.id == id, do: &1.username))
end
