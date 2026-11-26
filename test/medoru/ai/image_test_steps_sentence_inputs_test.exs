defmodule Medoru.AI.ImageTestStepsSentenceInputsTest do
  use ExUnit.Case, async: false

  alias Medoru.AI.ImageTestSteps

  @dummy_png <<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
               0x44, 0x52>>

  describe "extract_image_sentence_input_step/2" do
    test "returns error when API key is not configured" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, nil)

      try do
        assert {:error, message} = ImageTestSteps.extract_image_sentence_input_step(@dummy_png)
        assert message =~ "API key is not configured"
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "parses example and sub_questions with defaults" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, "test-key")

      try do
        Req.Test.stub(ImageTestSteps, fn conn ->
          response = %{
            "choices" => [
              %{
                "message" => %{
                  "content" =>
                    Jason.encode!(%{
                      "example" => "あそこで しゃしんを とります。",
                      "sub_questions" => [
                        %{"number" => 1, "correct_answer" => "ここで しゃしんを とります。"},
                        %{
                          "number" => "2",
                          "label" => "2)",
                          "correct_answer" => "えきで しゃしんを とります。",
                          "alt_answers" => ["えきでしゃしんをとります。"],
                          "points" => 3
                        }
                      ]
                    }),
                  "refusal" => nil
                }
              }
            ]
          }

          Req.Test.json(conn, response)
        end)

        assert {:ok, data} =
                 ImageTestSteps.extract_image_sentence_input_step(@dummy_png,
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert data.example == "あそこで しゃしんを とります。"
        assert [sq1, sq2] = data.sub_questions

        assert sq1["label"] == "1)"
        assert sq1["correct_answer"] == "ここで しゃしんを とります。"
        assert sq1["alt_answers"] == []
        assert sq1["points"] == 5

        assert sq2["label"] == "2)"
        assert sq2["alt_answers"] == ["えきでしゃしんをとります。"]
        assert sq2["points"] == 3
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "normalizes multi-line answers to single lines and rejects empty answers" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, "test-key")

      try do
        Req.Test.stub(ImageTestSteps, fn conn ->
          Req.Test.json(conn, %{
            "choices" => [
              %{
                "message" => %{
                  "content" =>
                    Jason.encode!(%{
                      "example" => "あそこで\nしゃしんを とります。",
                      "sub_questions" => [
                        %{"number" => 1, "correct_answer" => "ここで\nしゃしんを とります。"},
                        %{"number" => 2, "correct_answer" => ""}
                      ]
                    }),
                  "refusal" => nil
                }
              }
            ]
          })
        end)

        assert {:ok, data} =
                 ImageTestSteps.extract_image_sentence_input_step(@dummy_png,
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert data.example == "あそこで しゃしんを とります。"
        # The sub-question with an empty answer is dropped
        assert [%{"correct_answer" => "ここで しゃしんを とります。"}] = data.sub_questions
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "sends lesson context in the prompt when provided" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, "test-key")
      test_pid = self()

      try do
        Req.Test.stub(ImageTestSteps, fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_pid, {:request_body, body})

          Req.Test.json(conn, %{
            "choices" => [
              %{"message" => %{"content" => ~s({"sub_questions": []}), "refusal" => nil}}
            ]
          })
        end)

        assert {:ok, %{sub_questions: []}} =
                 ImageTestSteps.extract_image_sentence_input_step(@dummy_png,
                   context: "Lesson \"N5\": さくら (さくら) — cherry blossom",
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert_received {:request_body, body}
        decoded = Jason.decode!(body)
        [message] = decoded["messages"]
        assert [text_block | _] = message["content"]
        assert text_block["text"] =~ "Lesson context"
        assert text_block["text"] =~ "さくら"
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "make_question_answer extraction sends lesson context in the prompt" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, "test-key")
      test_pid = self()

      try do
        Req.Test.stub(ImageTestSteps, fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_pid, {:request_body, body})

          Req.Test.json(conn, %{
            "choices" => [
              %{"message" => %{"content" => ~s({"steps": []}), "refusal" => nil}}
            ]
          })
        end)

        assert {:ok, %{"steps" => []}} =
                 ImageTestSteps.extract_grammar_make_question_answer_steps(@dummy_png,
                   context: "Lesson \"N5\": さくら (さくら) — cherry blossom",
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert_received {:request_body, body}
        decoded = Jason.decode!(body)
        [message] = decoded["messages"]
        assert [text_block | _] = message["content"]
        assert text_block["text"] =~ "Lesson context"
        assert text_block["text"] =~ "さくら"
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "drops examples that reveal a step's expected question or answer" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, "test-key")

      try do
        Req.Test.stub(ImageTestSteps, fn conn ->
          Req.Test.json(conn, %{
            "choices" => [
              %{
                "message" => %{
                  "content" =>
                    Jason.encode!(%{
                      "examples" => [
                        "カラオケに 行きます（いいえ）\nカラオケに行ったことがありますか。\n……いいえ、ありません。",
                        "お茶を習ったことがありますか。\n……はい、あります。"
                      ],
                      "steps" => [
                        %{
                          "number" => 1,
                          "requirement" => "お茶を 習います（はい）",
                          "expected_question" => "お茶を習ったことがありますか。",
                          "expected_answer" => "はい、あります。",
                          "expected_question_reading" => "おちゃをならったことがありますか",
                          "expected_answer_reading" => "はいあります"
                        }
                      ]
                    }),
                  "refusal" => nil
                }
              }
            ]
          })
        end)

        assert {:ok, %{"examples" => examples, "steps" => [_]}} =
                 ImageTestSteps.extract_grammar_make_question_answer_steps(@dummy_png,
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        # The leaked practice-item Q&A is stripped; the real 例 is kept.
        assert length(examples) == 1
        assert hd(examples) =~ "カラオケに 行きます（いいえ）"
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "keeps the real 例 even when its answer phrasing matches an item answer" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, "test-key")

      try do
        Req.Test.stub(ImageTestSteps, fn conn ->
          Req.Test.json(conn, %{
            "choices" => [
              %{
                "message" => %{
                  "content" =>
                    Jason.encode!(%{
                      "examples" => [
                        "カラオケに 行きます（いいえ）\nカラオケに行ったことがありますか。\n……いいえ、ありません。"
                      ],
                      "steps" => [
                        %{
                          "number" => 1,
                          "requirement" => "東京スカイツリーに のります（いいえ）",
                          "expected_question" => "東京スカイツリーに乗ったことがありますか。",
                          "expected_answer" => "いいえ、ありません。",
                          "expected_question_reading" => "とうきょうすかいつりーにのったことがありますか",
                          "expected_answer_reading" => "いいえありません"
                        }
                      ]
                    }),
                  "refusal" => nil
                }
              }
            ]
          })
        end)

        # The 例's answer line (……いいえ、ありません。) shares phrasing with the
        # item's expected_answer — it must NOT be stripped; only question leaks are.
        assert {:ok, %{"examples" => [example], "steps" => [_]}} =
                 ImageTestSteps.extract_grammar_make_question_answer_steps(@dummy_png,
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert example =~ "カラオケに 行きます（いいえ）"
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "returns error for invalid response structure" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, "test-key")

      try do
        Req.Test.stub(ImageTestSteps, fn conn ->
          Req.Test.json(conn, %{
            "choices" => [
              %{
                "message" => %{
                  "content" => Jason.encode!(%{"steps" => []}),
                  "refusal" => nil
                }
              }
            ]
          })
        end)

        assert {:error, message} =
                 ImageTestSteps.extract_image_sentence_input_step(@dummy_png,
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert message =~ "Invalid response structure"
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end
  end
end
