defmodule Medoru.AI.ImageTestStepsCueSentencesTest do
  use ExUnit.Case, async: false

  alias Medoru.AI.ImageTestSteps

  @dummy_png <<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
               0x44, 0x52>>

  describe "extract_image_cue_sentence_steps/2" do
    test "returns error when API key is not configured" do
      original = Application.get_env(:medoru, :openai_api_key)
      Application.put_env(:medoru, :openai_api_key, nil)

      try do
        assert {:error, message} = ImageTestSteps.extract_image_cue_sentence_steps(@dummy_png)
        assert message =~ "API key is not configured"
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "parses example and cue sub_questions with defaults" do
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
                      "example" => "にちようび → にちようびは そうじしたり、せんたくしたり します。",
                      "sub_questions" => [
                        %{
                          "number" => 1,
                          "cue" => "よる",
                          "correct_answer" => "よるは べんきょうしたり、よみものを よんだり します。"
                        },
                        %{
                          "number" => "2",
                          "cue" => "やすみのひ",
                          "correct_answer" => "やすみのひは うみに いったり、しゃしんを とったり します。",
                          "alt_answers" => ["やすみのひは うみに いったり、しゃしんを とったりします。"],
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
                 ImageTestSteps.extract_image_cue_sentence_steps(@dummy_png,
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert data.example == "にちようび → にちようびは そうじしたり、せんたくしたり します。"
        assert [sq1, sq2] = data.sub_questions

        assert sq1["label"] == "1)"
        assert sq1["cue"] == "よる"
        assert sq1["correct_answer"] == "よるは べんきょうしたり、よみものを よんだり します。"
        assert sq1["alt_answers"] == []
        assert sq1["points"] == 5

        assert sq2["label"] == "2)"
        assert sq2["cue"] == "やすみのひ"
        assert sq2["alt_answers"] == ["やすみのひは うみに いったり、しゃしんを とったりします。"]
        assert sq2["points"] == 3
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end

    test "accepts cue_word fallback field and drops empty answers" do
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
                      "example" => "れい",
                      "sub_questions" => [
                        %{
                          "number" => 1,
                          "cue_word" => "きのう",
                          "correct_answer" => "きのうは いえで やすみました。"
                        },
                        %{"number" => 2, "cue" => "みょうにち", "correct_answer" => ""}
                      ]
                    }),
                  "refusal" => nil
                }
              }
            ]
          })
        end)

        assert {:ok, data} =
                 ImageTestSteps.extract_image_cue_sentence_steps(@dummy_png,
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert [%{"cue" => "きのう"}] = data.sub_questions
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
                 ImageTestSteps.extract_image_cue_sentence_steps(@dummy_png,
                   context: "Lesson \"N5\": りょこう (りょこう) — trip",
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert_received {:request_body, body}
        decoded = Jason.decode!(body)
        [message] = decoded["messages"]
        assert [text_block | _] = message["content"]
        assert text_block["text"] =~ "Lesson context"
        assert text_block["text"] =~ "りょこう"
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
                 ImageTestSteps.extract_image_cue_sentence_steps(@dummy_png,
                   req_opts: [plug: {Req.Test, ImageTestSteps}]
                 )

        assert message =~ "Invalid response structure"
      after
        Application.put_env(:medoru, :openai_api_key, original)
      end
    end
  end
end
