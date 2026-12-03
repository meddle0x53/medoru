defmodule Medoru.Learning.WordSetsTest do
  use Medoru.DataCase, async: true

  import Medoru.AccountsFixtures
  import Medoru.ContentFixtures
  import Medoru.LearningFixtures

  alias Medoru.Learning.WordSets

  describe "list_words_for_set/1" do
    test "returns all words of the set" do
      user = user_fixture()
      word_set = word_set_fixture(%{user_id: user.id})
      other_set = word_set_fixture(%{user_id: user.id})

      words =
        for i <- 1..3 do
          word = word_fixture(%{meaning: "meaning #{i}"})
          {:ok, _} = WordSets.add_word_to_set(word_set, word.id)
          word
        end

      other_word = word_fixture(%{meaning: "other"})
      {:ok, _} = WordSets.add_word_to_set(other_set, other_word.id)

      result = WordSets.list_words_for_set(word_set.id)

      assert Enum.map(result, & &1.id) |> Enum.sort() ==
               Enum.map(words, & &1.id) |> Enum.sort()
    end
  end
end
