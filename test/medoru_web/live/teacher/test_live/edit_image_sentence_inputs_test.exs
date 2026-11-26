defmodule MedoruWeb.Teacher.TestLive.EditImageSentenceInputsTest do
  @moduledoc """
  Tests for the `:image_sentence_inputs` AI extraction flow in the teacher
  step builder.
  """
  use MedoruWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Medoru.{Classrooms, Content, Tests}
  alias Medoru.AI.ImageTestSteps

  @dummy_png <<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
               0x44, 0x52>>

  setup do
    teacher = teacher_fixture()
    teacher_test = teacher_test_fixture(teacher.id)

    # Publish the test to a classroom with a vocabulary lesson so the AI
    # context multi-select has content.
    {:ok, classroom} =
      Classrooms.create_classroom(%{name: "ISI Context Classroom", teacher_id: teacher.id})

    {:ok, lesson} =
      Content.create_custom_lesson(%{
        title: "ISI Vocab Lesson",
        lesson_subtype: "vocabulary",
        status: "published",
        difficulty: 1,
        creator_id: teacher.id
      })

    {:ok, word} =
      Content.create_word(%{
        text: "さくら",
        reading: "さくら",
        meaning: "cherry blossom",
        word_type: :noun,
        difficulty: 1
      })

    {:ok, _} = Content.add_word_to_lesson(lesson.id, word.id, %{position: 0})

    {:ok, _} =
      Content.publish_lesson_to_classroom(lesson.id, classroom.id, teacher.id, %{})

    {:ok, _} = Classrooms.publish_test_to_classroom(classroom.id, teacher_test.id, teacher.id)

    %{teacher: teacher, teacher_test: teacher_test, lesson: lesson}
  end

  defp open_image_sentence_inputs_form(view) do
    view
    |> element("button", "Add First Step")
    |> render_click()

    view
    |> element("button[phx-value-type='image_sentence_inputs']")
    |> render_click()
  end

  test "selecting the type renders the upload form and AI context lessons", %{
    conn: conn,
    teacher: teacher,
    teacher_test: teacher_test,
    lesson: lesson
  } do
    {:ok, view, _html} =
      conn
      |> log_in_user(teacher)
      |> live(~p"/teacher/tests/#{teacher_test.id}/edit")

    html = open_image_sentence_inputs_form(view)

    assert html =~ "Extract from Image"
    assert html =~ "Optional: include lesson context"
    assert html =~ lesson.title
    assert has_element?(view, "button[phx-click='toggle_ai_context_lesson']")

    # Toggling a lesson via the actual button (phx-value-lesson-id arrives as
    # "lesson-id") selects and deselects it without crashing.
    view
    |> element("button[phx-click='toggle_ai_context_lesson'][phx-value-lesson-id='#{lesson.id}']")
    |> render_click()

    assert render(view) =~ lesson.title

    view
    |> element("button[phx-click='toggle_ai_context_lesson'][phx-value-lesson-id='#{lesson.id}']")
    |> render_click()
  end

  test "uploading a worksheet extracts, persists the image, and saves one step", %{
    conn: conn,
    teacher: teacher,
    teacher_test: teacher_test
  } do
    original_key = Application.get_env(:medoru, :openai_api_key)
    original_opts = Application.get_env(:medoru, :ai_req_opts)
    Application.put_env(:medoru, :openai_api_key, "test-key")
    Application.put_env(:medoru, :ai_req_opts, plug: {Req.Test, ImageTestSteps})

    try do
      Req.Test.stub(ImageTestSteps, fn conn ->
        Req.Test.json(conn, %{
          "choices" => [
            %{
              "message" => %{
                "content" =>
                  Jason.encode!(%{
                    "example" => "あそこで しゃしんを とります。",
                    "sub_questions" => [
                      %{"number" => 1, "correct_answer" => "ここで しゃしんを とります。"},
                      %{"number" => 2, "correct_answer" => "えきで しゃしんを とります。"}
                    ]
                  }),
                "refusal" => nil
              }
            }
          ]
        })
      end)

      {:ok, view, _html} =
        conn
        |> log_in_user(teacher)
        |> live(~p"/teacher/tests/#{teacher_test.id}/edit")

      open_image_sentence_inputs_form(view)

      upload =
        file_input(view, "#image-sentence-inputs-image-form", :test_step_image, [
          %{name: "sheet.png", content: @dummy_png, type: "image/png"}
        ])

      render_upload(upload, "sheet.png")

      view
      |> form("#image-sentence-inputs-image-form", %{})
      |> render_submit()

      html =
        Enum.reduce_while(1..50, render(view), fn _, html ->
          if html =~ "Sub-questions" do
            {:halt, html}
          else
            Process.sleep(50)
            {:cont, render(view)}
          end
        end)

      assert html =~ "あそこで しゃしんを とります。"
      assert html =~ "Sub-questions"

      # The uploaded worksheet was persisted under the uploads dir
      assert html =~ "/uploads/test_step_images/"

      view
      |> element("button", "Save Step")
      |> render_click()

      assert render(view) =~ "Step added successfully"

      [step] = Tests.list_test_steps(teacher_test.id)
      assert step.question_type == :image_sentence_inputs
      assert step.points == 10
      assert step.question_data["example"] == "あそこで しゃしんを とります。"

      assert [%{"label" => "1)"}, %{"label" => "2)"}] = step.question_data["sub_questions"]
      assert step.question_data["image_path"] =~ "/uploads/test_step_images/"

      uploaded_path =
        Path.join([
          Application.get_env(:medoru, :uploads_dir),
          String.trim_leading(step.question_data["image_path"], "/uploads/")
        ])

      assert File.exists?(uploaded_path)
    after
      Application.put_env(:medoru, :openai_api_key, original_key)
      Application.put_env(:medoru, :ai_req_opts, original_opts)
    end
  end

  test "choosing the cue words style extracts and saves sub_questions with cues", %{
    conn: conn,
    teacher: teacher,
    teacher_test: teacher_test
  } do
    original_key = Application.get_env(:medoru, :openai_api_key)
    original_opts = Application.get_env(:medoru, :ai_req_opts)
    Application.put_env(:medoru, :openai_api_key, "test-key")
    Application.put_env(:medoru, :ai_req_opts, plug: {Req.Test, ImageTestSteps})

    try do
      Req.Test.stub(ImageTestSteps, fn conn ->
        Req.Test.json(conn, %{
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
                        "number" => 2,
                        "cue" => "やすみのひ",
                        "correct_answer" => "やすみのひは うみに いったり、しゃしんを とったり します。"
                      }
                    ]
                  }),
                "refusal" => nil
              }
            }
          ]
        })
      end)

      {:ok, view, _html} =
        conn
        |> log_in_user(teacher)
        |> live(~p"/teacher/tests/#{teacher_test.id}/edit")

      open_image_sentence_inputs_form(view)

      # Default style is Numbered pictures; switch to Cue words
      assert has_element?(
               view,
               "button[phx-click='set_image_sentence_inputs_style'][phx-value-style='pictures']"
             )

      view
      |> element(
        "button[phx-click='set_image_sentence_inputs_style'][phx-value-style='cue_words']"
      )
      |> render_click()

      upload =
        file_input(view, "#image-sentence-inputs-image-form", :test_step_image, [
          %{name: "sheet.png", content: @dummy_png, type: "image/png"}
        ])

      render_upload(upload, "sheet.png")

      view
      |> form("#image-sentence-inputs-image-form", %{})
      |> render_submit()

      html =
        Enum.reduce_while(1..50, render(view), fn _, html ->
          if html =~ "Sub-questions" do
            {:halt, html}
          else
            Process.sleep(50)
            {:cont, render(view)}
          end
        end)

      # Cues render in the per-sub-question editor
      assert html =~ "よる"

      view
      |> element("button", "Save Step")
      |> render_click()

      assert render(view) =~ "Step added successfully"

      [step] = Tests.list_test_steps(teacher_test.id)
      assert step.question_type == :image_sentence_inputs
      assert step.points == 10

      [sub0, sub1] = step.question_data["sub_questions"]
      assert sub0["cue"] == "よる"
      assert sub0["correct_answer"] == "よるは べんきょうしたり、よみものを よんだり します。"
      assert sub1["cue"] == "やすみのひ"
      assert step.question_data["example"] == "にちようび → にちようびは そうじしたり、せんたくしたり します。"
    after
      Application.put_env(:medoru, :openai_api_key, original_key)
      Application.put_env(:medoru, :ai_req_opts, original_opts)
    end
  end

  test "editing a saved step shows the per-sub-question editor and saves updates", %{
    conn: conn,
    teacher: teacher,
    teacher_test: teacher_test
  } do
    question_data = %{
      "image_path" => "/uploads/test_step_images/saved.png",
      "example" => "あそこで しゃしんを とります。",
      "sub_questions" => [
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
          "points" => 7
        }
      ]
    }

    {:ok, step} =
      Tests.create_test_step(teacher_test, %{
        order_index: 0,
        step_type: :vocabulary,
        question_type: :image_sentence_inputs,
        question: "Look at each numbered picture and write a sentence following the example",
        correct_answer:
          Enum.map_join(question_data["sub_questions"], "\n", & &1["correct_answer"]),
        question_data: question_data,
        points: 12
      })

    {:ok, view, _html} =
      conn
      |> log_in_user(teacher)
      |> live(~p"/teacher/tests/#{teacher_test.id}/edit")

    view
    |> element("button[phx-click='edit_step'][phx-value-step-id='#{step.id}']")
    |> render_click()

    html = render(view)

    # The tailored per-sub-question editor renders with the saved values
    assert html =~ "Edit Step"
    assert html =~ "/uploads/test_step_images/saved.png"
    assert html =~ "あそこで しゃしんを とります。"
    assert html =~ "Sub-questions"

    assert has_element?(
             view,
             "input[name='sub:0:label'][value='1)']"
           )

    assert has_element?(
             view,
             "textarea[name='sub:0:correct_answer']",
             "ここで しゃしんを とります。"
           )

    assert has_element?(
             view,
             "textarea[name='sub:1:alt_answers']",
             ""
           )

    # The generic combined correct_answer form must NOT be shown
    refute has_element?(view, "#step-form")

    # Edit the first sub-question's answer and points
    view
    |> element("#image-sentence-inputs-form")
    |> render_change(%{
      "_target" => "sub:0:correct_answer",
      "sub:0:correct_answer" => "がっこうで しゃしんを とります。"
    })

    view
    |> element("#image-sentence-inputs-form")
    |> render_change(%{"_target" => "sub:0:points", "sub:0:points" => "8"})

    view
    |> element("button", "Save Step")
    |> render_click()

    assert render(view) =~ "Step updated successfully"

    [updated] = Tests.list_test_steps(teacher_test.id)
    assert updated.id == step.id
    assert updated.points == 15

    [sub0, sub1] = updated.question_data["sub_questions"]
    assert sub0["correct_answer"] == "がっこうで しゃしんを とります。"
    assert sub0["points"] == 8
    assert sub0["alt_answers"] == ["ここでしゃしんをとります。"]
    assert sub1["correct_answer"] == "えきで しゃしんを とります。"
    assert sub1["points"] == 7
    assert updated.question_data["example"] == "あそこで しゃしんを とります。"
    assert updated.question_data["image_path"] == "/uploads/test_step_images/saved.png"
    assert updated.correct_answer == "がっこうで しゃしんを とります。\nえきで しゃしんを とります。"
  end
end
