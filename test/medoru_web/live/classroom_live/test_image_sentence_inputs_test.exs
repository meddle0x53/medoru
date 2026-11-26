defmodule MedoruWeb.ClassroomLive.TestImageSentenceInputsTest do
  @moduledoc """
  Tests for the `:image_sentence_inputs` step type in the classroom test
  assignment view: rendering, partial-credit grading, and results review.
  """
  use MedoruWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Medoru.{Accounts, Classrooms, Content, Repo, Tests}
  alias Medoru.Tests.TestSession

  setup %{conn: conn} do
    {:ok, teacher} =
      Accounts.register_user_with_oauth(%{
        email: "teacher-isi@example.com",
        provider: "google",
        provider_uid: "teacher-isi"
      })

    {:ok, student} =
      Accounts.register_user_with_oauth(%{
        email: "student-isi@example.com",
        provider: "google",
        provider_uid: "student-isi"
      })

    {:ok, classroom} =
      Classrooms.create_classroom(%{name: "ISI Classroom", teacher_id: teacher.id})

    {:ok, membership} = Classrooms.apply_to_join(classroom.id, student.id)
    {:ok, _} = Classrooms.approve_membership(membership)

    # Build fixture sentences from fixture words (no hardcoded kanji)
    words =
      for {text, meaning} <- [
            {"さくら", "cherry blossom"},
            {"うみ", "sea"},
            {"やま", "mountain"},
            {"えき", "station"}
          ] do
        {:ok, word} =
          Content.create_word(%{
            text: text,
            reading: text,
            meaning: meaning,
            word_type: :noun,
            difficulty: 1
          })

        word
      end

    sub_questions =
      words
      |> Enum.with_index()
      |> Enum.map(fn {word, index} ->
        %{
          "label" => "#{index + 1})",
          "cue" => word.text,
          "correct_answer" => "#{word.text}が みえます。",
          "alt_answers" => ["#{word.text}がみえます。"],
          "points" => 5
        }
      end)

    question_data = %{
      "image_path" => "/uploads/test_step_images/fixture.png",
      "example" => "ここが とても きれいです。",
      "sub_questions" => sub_questions
    }

    {:ok, test_resource} =
      Tests.create_test(%{
        title: "ISI Test",
        description: "Image sentence inputs",
        created_by_id: teacher.id,
        test_type: :teacher,
        status: :published,
        total_points: 20,
        time_limit_seconds: 600
      })

    {:ok, _step} =
      Tests.create_test_step(test_resource, %{
        question: "Look at each numbered picture and write a sentence",
        question_type: :image_sentence_inputs,
        step_type: :vocabulary,
        order_index: 0,
        question_data: question_data,
        options: [],
        correct_answer: Enum.map_join(sub_questions, "\n", & &1["correct_answer"]),
        points: 20,
        kanji_id: nil,
        word_id: nil
      })

    {:ok, _classroom_test} =
      Classrooms.publish_test_to_classroom(
        classroom.id,
        test_resource.id,
        teacher.id,
        %{
          due_date: DateTime.utc_now() |> DateTime.add(7, :day),
          max_attempts: 1,
          time_limit_seconds: 600
        }
      )

    conn = log_in_user(conn, student)

    {:ok,
     conn: conn,
     student: student,
     classroom: classroom,
     test_resource: test_resource,
     sub_questions: sub_questions}
  end

  test "student sees the worksheet image, example, and one input per sub-question", %{
    conn: conn,
    classroom: classroom,
    test_resource: test_resource,
    sub_questions: sub_questions
  } do
    {:ok, view, html} = live(conn, "/classrooms/#{classroom.id}/tests/#{test_resource.id}")

    assert html =~ "/uploads/test_step_images/fixture.png"
    assert html =~ "ここが とても きれいです。"

    # Cues render next to each label, before the input
    for sub_question <- sub_questions do
      assert html =~
               ~r/<span class="text-lg font-jp text-base-content shrink-0">\s*#{Regex.escape(sub_question["cue"])}\s*<\/span>/
    end

    assert html =~ "Look at each numbered picture"

    for {sub_question, index} <- Enum.with_index(sub_questions) do
      assert html =~ sub_question["label"]
      assert has_element?(view, "input[name='image_sentence_inputs_answer[#{index}]']")
    end
  end

  test "submitting all correct earns full points", %{
    conn: conn,
    student: student,
    classroom: classroom,
    test_resource: test_resource,
    sub_questions: sub_questions
  } do
    {:ok, view, _html} = live(conn, "/classrooms/#{classroom.id}/tests/#{test_resource.id}")

    answers =
      sub_questions
      |> Enum.with_index()
      |> Map.new(fn {sub_question, index} ->
        {to_string(index), sub_question["correct_answer"]}
      end)

    view
    |> form("form[phx-submit='submit_answer']", %{image_sentence_inputs_answer: answers})
    |> render_submit()

    [answer] = recorded_answers(student.id, test_resource.id)
    assert answer.is_correct == true
    assert answer.points_earned == 20
  end

  test "partial credit: 3 of 4 correct earns 15 points and splits back", %{
    conn: conn,
    student: student,
    classroom: classroom,
    test_resource: test_resource,
    sub_questions: sub_questions
  } do
    {:ok, view, _html} = live(conn, "/classrooms/#{classroom.id}/tests/#{test_resource.id}")

    answers =
      sub_questions
      |> Enum.with_index()
      |> Map.new(fn {sub_question, index} ->
        value = if index == 2, do: "まちがえた こたえ", else: sub_question["correct_answer"]
        {to_string(index), value}
      end)

    view
    |> form("form[phx-submit='submit_answer']", %{image_sentence_inputs_answer: answers})
    |> render_submit()

    [answer] = recorded_answers(student.id, test_resource.id)
    assert answer.is_correct == false
    assert answer.points_earned == 15
    assert answer.metadata["image_sentence_inputs"] == true

    split = Medoru.Tests.TestStepAnswer.split_image_sentence_inputs(answer.answer)
    assert Enum.at(split, 2) == {2, "まちがえた こたえ"}
  end

  test "empty submission shows an error and records nothing", %{
    conn: conn,
    student: student,
    classroom: classroom,
    test_resource: test_resource
  } do
    {:ok, view, _html} = live(conn, "/classrooms/#{classroom.id}/tests/#{test_resource.id}")

    html =
      view
      |> form("form[phx-submit='submit_answer']", %{
        image_sentence_inputs_answer: %{"0" => "", "1" => "", "2" => "", "3" => ""}
      })
      |> render_submit()

    assert html =~ "Please enter at least one answer"
    assert recorded_answers(student.id, test_resource.id) == []
  end

  test "results page shows the per-sub-question breakdown", %{
    conn: conn,
    classroom: classroom,
    test_resource: test_resource,
    sub_questions: sub_questions
  } do
    {:ok, view, _html} = live(conn, "/classrooms/#{classroom.id}/tests/#{test_resource.id}")

    answers =
      sub_questions
      |> Enum.with_index()
      |> Map.new(fn {sub_question, index} ->
        value = if index == 1, do: "べつの こたえ", else: sub_question["correct_answer"]
        {to_string(index), value}
      end)

    view
    |> form("form[phx-submit='submit_answer']", %{image_sentence_inputs_answer: answers})
    |> render_submit()

    {:ok, _results_view, html} =
      live(conn, "/classrooms/#{classroom.id}/tests/#{test_resource.id}/results")

    assert html =~ "1)"
    assert html =~ "べつの こたえ"
    # Correct inputs show in green with full points; the wrong one shows its expected answer.
    assert html =~ "Expected"
    assert html =~ "5/5 pts"
    assert html =~ "0/5 pts"
    assert html =~ "15/20"
  end

  test "typing in one field keeps the other fields' values", %{
    conn: conn,
    classroom: classroom,
    test_resource: test_resource
  } do
    {:ok, view, _html} = live(conn, "/classrooms/#{classroom.id}/tests/#{test_resource.id}")

    # Type into field 0, then into field 1; every change carries the whole
    # form payload, so field 0's value must survive field 1's re-render.
    view
    |> element("input[name='image_sentence_inputs_answer[0]']")
    |> render_change(%{image_sentence_inputs_answer: %{"0" => "はじめの こたえ", "1" => ""}})

    view
    |> element("input[name='image_sentence_inputs_answer[1]']")
    |> render_change(%{
      image_sentence_inputs_answer: %{"0" => "はじめの こたえ", "1" => "ふたつめの こたえ"}
    })

    assert has_element?(
             view,
             "input[name='image_sentence_inputs_answer[0]'][value='はじめの こたえ']"
           )

    assert has_element?(
             view,
             "input[name='image_sentence_inputs_answer[1]'][value='ふたつめの こたえ']"
           )
  end

  test "hiragana input grades correct against the kanji-free fixture answers", %{
    conn: conn,
    student: student,
    classroom: classroom,
    test_resource: test_resource,
    sub_questions: sub_questions
  } do
    {:ok, view, _html} = live(conn, "/classrooms/#{classroom.id}/tests/#{test_resource.id}")

    answers =
      sub_questions
      |> Enum.with_index()
      |> Map.new(fn {sub_question, index} ->
        # Strip spaces and the final period — punctuation/whitespace ignored.
        {to_string(index),
         sub_question["correct_answer"] |> String.replace(" ", "") |> String.trim_trailing("。")}
      end)

    view
    |> form("form[phx-submit='submit_answer']", %{image_sentence_inputs_answer: answers})
    |> render_submit()

    [answer] = recorded_answers(student.id, test_resource.id)
    assert answer.is_correct == true
    assert answer.points_earned == 20
  end

  defp recorded_answers(user_id, test_id) do
    session = Repo.get_by!(TestSession, user_id: user_id, test_id: test_id)
    Tests.list_step_answers(session.id)
  end
end
