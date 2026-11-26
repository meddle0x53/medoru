defmodule Medoru.Tests.TestStepAnswerImageSentenceInputsTest do
  use Medoru.DataCase, async: true

  import Medoru.ContentFixtures

  alias Medoru.Tests.TestStepAnswer

  defp sub_questions do
    [
      %{
        "label" => "1)",
        "correct_answer" => "ここで しゃしんを とります。",
        "alt_answers" => ["ここでしゃしんをとります。"],
        "points" => 5
      },
      %{
        "label" => "2)",
        "correct_answer" => "えきで しゃしんを とります。",
        "alt_answers" => [],
        "points" => 5
      },
      %{
        "label" => "3)",
        "correct_answer" => "うみで しゃしんを とります。",
        "alt_answers" => [],
        "points" => 5
      },
      %{
        "label" => "4)",
        "correct_answer" => "やまで しゃしんを とります。",
        "alt_answers" => [],
        "points" => 5
      }
    ]
  end

  defp question_data, do: %{"sub_questions" => sub_questions()}

  defp inputs(overrides) do
    defaults = %{
      "0" => "ここで しゃしんを とります。",
      "1" => "えきで しゃしんを とります。",
      "2" => "うみで しゃしんを とります。",
      "3" => "やまで しゃしんを とります。"
    }

    Map.merge(defaults, overrides)
  end

  describe "build_image_sentence_inputs/1 and split_image_sentence_inputs/1" do
    test "round-trips the combined answer preserving indexes" do
      answers = %{"0" => "first", "2" => "third", "1" => "second"}

      combined = TestStepAnswer.build_image_sentence_inputs(answers)
      assert combined == "first\nsecond\nthird"

      assert TestStepAnswer.split_image_sentence_inputs(combined) == [
               {0, "first"},
               {1, "second"},
               {2, "third"}
             ]
    end

    test "empty inputs become empty lines so indexes stay aligned" do
      combined = TestStepAnswer.build_image_sentence_inputs(%{"1" => "only second"})
      assert combined == "\nonly second"

      assert TestStepAnswer.split_image_sentence_inputs(combined) == [{0, ""}, {1, "only second"}]
    end

    test "split handles non-binary input" do
      assert TestStepAnswer.split_image_sentence_inputs(nil) == []
    end
  end

  describe "grade_image_sentence_inputs/2" do
    test "all correct earns full points" do
      student_inputs =
        TestStepAnswer.split_image_sentence_inputs(
          TestStepAnswer.build_image_sentence_inputs(inputs(%{}))
        )

      assert {true, 20, details} =
               TestStepAnswer.grade_image_sentence_inputs(student_inputs, question_data())

      assert Enum.all?(details, & &1.correct)
      assert Enum.map(details, & &1.points) == [5, 5, 5, 5]
    end

    test "partial credit: 3 of 4 correct earns 15 points" do
      answers = inputs(%{"2" => "wrong answer"})

      student_inputs =
        TestStepAnswer.split_image_sentence_inputs(
          TestStepAnswer.build_image_sentence_inputs(answers)
        )

      assert {false, 15, details} =
               TestStepAnswer.grade_image_sentence_inputs(student_inputs, question_data())

      assert Enum.map(details, & &1.correct) == [true, true, false, true]
      assert Enum.map(details, & &1.points) == [5, 5, 0, 5]
      assert Enum.at(details, 2).expected == "うみで しゃしんを とります。"
      assert Enum.at(details, 2).label == "3)"
    end

    test "alternative answers earn points" do
      answers = inputs(%{"0" => "ここでしゃしんをとります。"})

      student_inputs =
        TestStepAnswer.split_image_sentence_inputs(
          TestStepAnswer.build_image_sentence_inputs(answers)
        )

      assert {true, 20, _details} =
               TestStepAnswer.grade_image_sentence_inputs(student_inputs, question_data())
    end

    test "normalization treats full-width spaces like ASCII spaces" do
      answers = inputs(%{"1" => "えきで　しゃしんを とります。"})

      student_inputs =
        TestStepAnswer.split_image_sentence_inputs(
          TestStepAnswer.build_image_sentence_inputs(answers)
        )

      assert {true, 20, _details} =
               TestStepAnswer.grade_image_sentence_inputs(student_inputs, question_data())
    end

    test "all wrong earns zero" do
      student_inputs = [{0, "x"}, {1, "y"}, {2, "z"}, {3, "w"}]

      assert {false, 0, details} =
               TestStepAnswer.grade_image_sentence_inputs(student_inputs, question_data())

      assert Enum.all?(details, &(&1.correct == false))
    end

    test "punctuation is ignored on both sides" do
      answers = inputs(%{"0" => "ここで しゃしんを とります", "1" => "えきで、しゃしんを とります!"})

      student_inputs =
        TestStepAnswer.split_image_sentence_inputs(
          TestStepAnswer.build_image_sentence_inputs(answers)
        )

      assert {true, 20, _details} =
               TestStepAnswer.grade_image_sentence_inputs(student_inputs, question_data())
    end

    test "hiragana input matches a kanji expected answer" do
      # 桜 reads さくら and 見 reads み via dictionary/kanji readings, so the
      # hiragana-typed answer compares equal to the kanji expected answer.
      sakura = kanji_fixture(%{character: "桜"})
      kanji_reading_fixture(sakura.id, %{reading_type: :kun, reading: "さくら"})

      mi = kanji_fixture(%{character: "見"})
      kanji_reading_fixture(mi.id, %{reading_type: :kun, reading: "み"})

      question_data = %{
        "sub_questions" => [
          %{
            "label" => "1)",
            "correct_answer" => "桜を 見ます。",
            "alt_answers" => [],
            "points" => 5
          }
        ]
      }

      assert {true, 5, _details} =
               TestStepAnswer.grade_image_sentence_inputs([{0, "さくらをみます。"}], question_data)

      # Kanji-typed input also matches, and mixed scripts too
      assert {true, 5, _} =
               TestStepAnswer.grade_image_sentence_inputs([{0, "桜を見ます"}], question_data)

      assert {true, 5, _} =
               TestStepAnswer.grade_image_sentence_inputs([{0, "桜をみます"}], question_data)
    end
  end
end
