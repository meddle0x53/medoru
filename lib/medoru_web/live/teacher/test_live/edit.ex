defmodule MedoruWeb.Teacher.TestLive.Edit do
  @moduledoc """
  LiveView for editing a teacher test and managing its steps.

  Features:
  - View all test steps in order
  - Drag-drop reordering of steps
  - Add new steps (multichoice, fill, writing)
  - Delete steps with confirmation
  - Preview step content
  - Mark test as ready when done
  """
  use MedoruWeb, :live_view

  alias Medoru.Tests
  alias Medoru.Tests.TestStep
  alias Medoru.Tests.MeaningSegments
  alias Medoru.Content
  alias Medoru.Classrooms
  alias MedoruWeb.StepBuilderComponents
  alias MedoruWeb.Teacher.TestLive.GrammarStepForm
  alias MedoruWeb.Teacher.TestLive.WritingFillInStepForm
  alias Ecto.Changeset

  @impl true
  def mount(%{"id" => id}, session, socket) do
    locale = session["locale"] || "en"
    user = socket.assigns.current_scope.current_user
    test = Tests.get_test!(id)

    # Verify ownership
    if not Tests.is_test_owner?(test, user.id) do
      {:ok,
       socket
       |> put_flash(:error, gettext("You can only edit your own tests."))
       |> push_navigate(to: ~p"/teacher/tests")}
    else
      # Only allow editing tests that are not archived
      if test.setup_state == "archived" do
        {:ok,
         socket
         |> put_flash(:info, gettext("This test can no longer be edited."))
         |> push_navigate(to: ~p"/teacher/tests/#{test.id}")}
      else
        steps = Tests.list_test_steps(test.id)

        # Load grammar-related data for grammar step types
        grammar_forms = Content.list_grammar_forms()
        word_classes = Content.list_word_classes()

        # Load the teacher's own lessons for optional AI extraction context
        # (independent of classroom publication, so context is available
        # while building a test that has not been published yet)
        ai_context_lessons = Content.list_teacher_vocabulary_lessons_with_words(user.id)
        ai_context_grammar_lessons = Content.list_teacher_grammar_lessons_with_steps(user.id)

        socket =
          socket
          |> assign(:locale, locale)
          |> assign(:page_title, gettext("Edit %{title}", title: test.title))
          |> assign(:test, test)
          |> assign(:steps, steps)
          |> assign(:step_count, length(steps))
          |> assign(:show_step_selector, false)
          |> assign(:show_step_form, false)
          |> assign(:editing_step, nil)
          |> assign(:step_form, nil)
          |> assign(:step_changeset, nil)
          |> assign(:step_type, nil)
          |> assign(:meaning_step_type, nil)
          |> assign(:meaning_indices, [])
          |> assign(:available_words, [])
          |> assign(:word_search_query, "")
          |> assign(:available_kanji, [])
          |> assign(:kanji_search_query, "")
          |> assign(:selected_kanji, nil)
          |> assign(:show_kanji_preview, false)
          |> assign(:search_type, nil)
          |> assign(:new_option_text, "")
          |> assign(:option_word_ids, [])
          |> assign(:option_word_search_query, "")
          |> assign(:available_option_words, [])
          |> assign(:grammar_forms, grammar_forms)
          |> assign(:word_classes, word_classes)
          # Grammar step state
          |> assign(:grammar_pattern_elements, [])
          |> assign(:selected_word_class_id, nil)
          # Image extraction state
          |> assign(:extracted_grammar_pattern_steps, nil)
          |> assign(:grammar_pattern_example, nil)
          |> assign(:grammar_pattern_examples, nil)
          |> assign(:extracted_writing_fill_in_steps, nil)
          |> assign(:writing_fill_in_examples, nil)
          |> assign(:extracted_grammar_make_question_answer_steps, nil)
          |> assign(:make_question_answer_examples, nil)
          |> assign(:make_question_answer_image_loading, false)
          |> assign(:writing_fill_in_image_loading, false)
          |> assign(:image_extract_loading, false)
          # Image sentence inputs extraction state
          |> assign(:image_sentence_inputs_loading, false)
          |> assign(:extracted_image_sentence_input, nil)
          |> assign(:image_sentence_inputs_image_path, nil)
          |> assign(:image_sentence_inputs_style, "pictures")
          |> assign(:ai_context_lessons, ai_context_lessons)
          |> assign(:ai_context_grammar_lessons, ai_context_grammar_lessons)
          |> assign(:selected_ai_context_lesson_ids, [])
          |> assign(:selected_ai_context_grammar_ids, [])
          |> allow_upload(:audio,
            accept: ~w(.mp3 .wav),
            max_entries: 1,
            max_file_size: 10_000_000
          )
          |> allow_upload(:test_step_image,
            accept: ~w(.jpg .jpeg .png .webp),
            max_entries: 1,
            max_file_size: 5_000_000
          )

        {:ok, socket}
      end
    end
  end

  @impl true
  def handle_event("open_step_selector", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_step_selector, true)
     |> assign(:show_step_form, false)}
  end

  @impl true
  def handle_event("close_step_selector", _params, socket) do
    {:noreply, assign(socket, :show_step_selector, false)}
  end

  @impl true
  def handle_event("select_step_type", %{"type" => type_str}, socket) do
    # Validate step type to prevent crashes
    {type, step_type} =
      case type_str do
        # Vocabulary types
        "multichoice" -> {:multichoice, "vocabulary"}
        "picture_multichoice" -> {:picture_multichoice, "vocabulary"}
        "fill" -> {:fill, "vocabulary"}
        "writing" -> {:writing, "vocabulary"}
        "writing_fill_in" -> {:writing_fill_in, "vocabulary"}
        "image_sentence_inputs" -> {:image_sentence_inputs, "vocabulary"}
        "match" -> {:match, "vocabulary"}
        "order" -> {:order, "vocabulary"}
        "reading_text" -> {:reading_text, "vocabulary"}
        "meaning_to_word" -> {:multichoice, "vocabulary"}
        "meaning_to_text" -> {:reading_text, "vocabulary"}
        "listening" -> {:listening, "listening"}
        # Grammar types
        "sentence_validation" -> {:sentence_validation, "grammar"}
        "conjugation" -> {:conjugation, "grammar"}
        "conjugation_multichoice" -> {:conjugation_multichoice, "grammar"}
        "word_order" -> {:word_order, "grammar"}
        "grammar_pattern" -> {:grammar_pattern, "grammar"}
        "grammar_make_question_answer" -> {:grammar_make_question_answer, "grammar"}
        _ -> {:multichoice, "vocabulary"}
      end

    _test = socket.assigns.test

    # Calculate next order index
    next_index = socket.assigns.step_count

    # Create initial changeset based on type
    attrs = %{
      "order_index" => next_index,
      "step_type" => step_type,
      "question_type" => type_str,
      "points" => TestStep.default_points(type)
    }

    # Create changeset WITHOUT running validations for initial form display
    changeset =
      %TestStep{}
      |> Changeset.cast(attrs, [
        :order_index,
        :step_type,
        :question_type,
        :points,
        :kanji_id,
        :word_id
      ])

    socket =
      socket
      |> assign(:show_step_selector, false)
      |> assign(:show_step_form, true)
      |> assign(:editing_step, nil)
      |> assign(:step_changeset, changeset)
      |> assign(:step_form, to_form(changeset, as: :step))
      |> assign(:step_type, type)
      |> assign(:word_search_query, "")
      |> assign(:available_words, [])
      |> assign(:kanji_search_query, "")
      |> assign(:available_kanji, [])
      |> assign(:selected_kanji, nil)
      |> assign(:show_kanji_preview, false)
      |> assign(:search_type, nil)
      |> assign(:new_option_text, "")
      |> assign(:use_default_meaning, true)
      |> assign(:custom_meaning, "")
      |> assign(:selected_word, nil)
      |> assign(:meaning_step_type, nil)
      |> assign(:meaning_indices, [])
      |> assign(:reading_answer, "")
      |> assign(:include_reading, true)
      # Reset grammar pattern elements for new step - BUG 1 FIX
      |> assign(:grammar_pattern_elements, [])

    socket =
      if type_str in ["meaning_to_word", "meaning_to_text"] do
        assign(socket, :meaning_step_type, String.to_existing_atom(type_str))
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("close_step_form", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_step_form, false)
     |> assign(:step_changeset, nil)
     |> assign(:step_form, nil)
     |> assign(:new_option_text, "")
     |> assign(:option_word_ids, [])
     |> assign(:option_word_search_query, "")
     |> assign(:available_option_words, [])
     |> assign(:extracted_grammar_pattern_steps, nil)
     |> assign(:grammar_pattern_example, nil)
     |> assign(:grammar_pattern_examples, nil)
     |> assign(:extracted_writing_fill_in_steps, nil)
     |> assign(:writing_fill_in_examples, nil)
     |> assign(:writing_fill_in_image_loading, false)
     |> assign(:extracted_grammar_make_question_answer_steps, nil)
     |> assign(:make_question_answer_image_loading, false)
     |> assign(:make_question_answer_examples, nil)
     |> assign(:image_extract_loading, false)
     |> assign(:image_sentence_inputs_loading, false)
     |> assign(:extracted_image_sentence_input, nil)
     |> assign(:image_sentence_inputs_image_path, nil)
     |> assign(:image_sentence_inputs_style, "pictures")}
  end

  @impl true
  def handle_event("cancel_test_step_image_upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :test_step_image, ref)}
  end

  @impl true
  def handle_event("cancel_audio_upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :audio, ref)}
  end

  @impl true
  def handle_event("validate_grammar_pattern_image", _params, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("extract_grammar_pattern_image", _params, socket) do
    case consume_uploaded_entries(socket, :test_step_image, fn %{path: path}, _entry ->
           {:ok, File.read!(path)}
         end) do
      [] ->
        {:noreply, put_flash(socket, :error, gettext("Please select an image file."))}

      [image_binary] ->
        {:noreply,
         socket
         |> assign(:image_extract_loading, true)
         |> assign(:error, nil)
         |> start_async(:extract_grammar_pattern, fn ->
           Medoru.AI.ImageTestSteps.extract_grammar_pattern_steps(image_binary)
         end)}
    end
  end

  @impl true
  def handle_event(
        "update_extracted_step",
        %{"index" => index, "field" => field, "value" => value},
        socket
      ) do
    index = String.to_integer(index)
    steps = socket.assigns.extracted_grammar_pattern_steps || []

    updated_steps =
      List.update_at(steps, index, fn step ->
        Map.put(step, field, value)
      end)

    {:noreply, assign(socket, :extracted_grammar_pattern_steps, updated_steps)}
  end

  @impl true
  def handle_event("save_grammar_pattern_steps", _params, socket) do
    test = socket.assigns.test
    examples = socket.assigns.grammar_pattern_examples || []
    steps = socket.assigns.extracted_grammar_pattern_steps || []

    if steps == [] do
      {:noreply, put_flash(socket, :error, gettext("No steps to save."))}
    else
      results =
        steps
        |> Enum.with_index()
        |> Enum.map(fn {step, i} ->
          alt_answers = parse_alt_correct_answers_text(step)

          attrs = %{
            "order_index" => socket.assigns.step_count + i,
            "step_type" => "grammar",
            "question_type" => "grammar_pattern",
            "question" => gettext("Build a sentence following the example"),
            "points" => 10,
            "correct_answer" => step["correct_answer"] || "",
            "question_data" => %{
              "examples" => examples,
              "words" => step["words"] || "",
              "alt_correct_answers" => alt_answers
            }
          }

          Tests.create_test_step(test, attrs)
        end)

      errors =
        Enum.filter(results, fn
          {:error, _} -> true
          _ -> false
        end)

      if errors != [] do
        require Logger

        Enum.each(errors, fn {:error, changeset} ->
          Logger.error("Failed to save grammar pattern step: #{inspect(changeset.errors)}")
        end)
      end

      if errors == [] do
        steps = Tests.list_test_steps(test.id)
        test = Tests.get_test!(test.id)

        {:noreply,
         socket
         |> assign(:show_step_form, false)
         |> assign(:step_changeset, nil)
         |> assign(:step_form, nil)
         |> assign(:steps, steps)
         |> assign(:step_count, length(steps))
         |> assign(:test, test)
         |> assign(:extracted_grammar_pattern_steps, nil)
         |> assign(:grammar_pattern_example, nil)
         |> assign(:grammar_pattern_examples, nil)
         |> put_flash(:info, gettext("%{count} steps added!", count: length(steps)))}
      else
        {:noreply, put_flash(socket, :error, gettext("Failed to save some steps."))}
      end
    end
  end

  @impl true
  def handle_event("validate_writing_fill_in_image", _params, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("extract_writing_fill_in_image", _params, socket) do
    case consume_uploaded_entries(socket, :test_step_image, fn %{path: path}, _entry ->
           {:ok, File.read!(path)}
         end) do
      [] ->
        {:noreply, put_flash(socket, :error, gettext("Please select an image file."))}

      [image_binary] ->
        {:noreply,
         socket
         |> assign(:writing_fill_in_image_loading, true)
         |> assign(:error, nil)
         |> start_async(:extract_writing_fill_in, fn ->
           Medoru.AI.ImageTestSteps.extract_writing_fill_in_steps(image_binary)
         end)}
    end
  end

  @impl true
  def handle_event(
        "update_extracted_writing_fill_in_step",
        %{"index" => index, "field" => field, "value" => value},
        socket
      ) do
    index = String.to_integer(index)
    steps = socket.assigns.extracted_writing_fill_in_steps || []

    updated_steps =
      List.update_at(steps, index, fn step ->
        Map.put(step, field, value)
      end)

    {:noreply, assign(socket, :extracted_writing_fill_in_steps, updated_steps)}
  end

  @impl true
  def handle_event("save_writing_fill_in_steps", _params, socket) do
    test = socket.assigns.test
    examples = socket.assigns.writing_fill_in_examples || []
    steps = socket.assigns.extracted_writing_fill_in_steps || []

    if steps == [] do
      {:noreply, put_flash(socket, :error, gettext("No steps to save."))}
    else
      results =
        steps
        |> Enum.with_index()
        |> Enum.map(fn {step, i} ->
          alt_answers = parse_alt_correct_answers_text(step)

          attrs = %{
            "order_index" => socket.assigns.step_count + i,
            "step_type" => "vocabulary",
            "question_type" => "writing_fill_in",
            "question" => gettext("Fill in the blanks"),
            "points" => 10,
            "correct_answer" => step["correct_answer"] || "",
            "question_data" => %{
              "examples" => examples,
              "template" => step["template"] || "",
              "alt_correct_answers" => alt_answers
            }
          }

          Tests.create_test_step(test, attrs)
        end)

      errors =
        Enum.filter(results, fn
          {:error, _} -> true
          _ -> false
        end)

      if errors != [] do
        require Logger

        Enum.each(errors, fn {:error, changeset} ->
          Logger.error("Failed to save writing fill-in step: #{inspect(changeset.errors)}")
        end)
      end

      if errors == [] do
        steps = Tests.list_test_steps(test.id)
        test = Tests.get_test!(test.id)

        {:noreply,
         socket
         |> assign(:show_step_form, false)
         |> assign(:step_changeset, nil)
         |> assign(:step_form, nil)
         |> assign(:steps, steps)
         |> assign(:step_count, length(steps))
         |> assign(:test, test)
         |> assign(:extracted_writing_fill_in_steps, nil)
         |> assign(:writing_fill_in_examples, nil)
         |> put_flash(:info, gettext("%{count} steps added!", count: length(steps)))}
      else
        {:noreply, put_flash(socket, :error, gettext("Failed to save some steps."))}
      end
    end
  end

  @impl true
  def handle_event("validate_make_question_answer_image", _params, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("extract_make_question_answer_image", _params, socket) do
    case consume_uploaded_entries(socket, :test_step_image, fn %{path: path}, _entry ->
           {:ok, File.read!(path)}
         end) do
      [] ->
        {:noreply, put_flash(socket, :error, gettext("Please select an image file."))}

      [image_binary] ->
        context = build_ai_context(socket)
        req_opts = Application.get_env(:medoru, :ai_req_opts, [])

        {:noreply,
         socket
         |> assign(:make_question_answer_image_loading, true)
         |> assign(:error, nil)
         |> start_async(:extract_grammar_make_question_answer, fn ->
           Medoru.AI.ImageTestSteps.extract_grammar_make_question_answer_steps(image_binary,
             context: context,
             req_opts: req_opts
           )
         end)}
    end
  end

  @impl true
  def handle_event("validate_image_sentence_inputs_image", _params, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("toggle_ai_context_lesson", params, socket) do
    lesson_id = params["lesson-id"] || params["lesson_id"]
    selected = socket.assigns.selected_ai_context_lesson_ids

    selected =
      if lesson_id in selected,
        do: List.delete(selected, lesson_id),
        else: [lesson_id | selected]

    {:noreply, assign(socket, :selected_ai_context_lesson_ids, selected)}
  end

  @impl true
  def handle_event("toggle_ai_context_grammar_lesson", params, socket) do
    lesson_id = params["lesson-id"] || params["lesson_id"]
    selected = socket.assigns.selected_ai_context_grammar_ids

    selected =
      if lesson_id in selected,
        do: List.delete(selected, lesson_id),
        else: [lesson_id | selected]

    {:noreply, assign(socket, :selected_ai_context_grammar_ids, selected)}
  end

  @impl true
  def handle_event("set_image_sentence_inputs_style", %{"style" => style}, socket)
      when style in ["pictures", "cue_words"] do
    {:noreply, assign(socket, :image_sentence_inputs_style, style)}
  end

  @impl true
  def handle_event("extract_image_sentence_inputs_image", _params, socket) do
    uploads_dir = Application.get_env(:medoru, :uploads_dir)

    consumed =
      consume_uploaded_entries(socket, :test_step_image, fn %{path: path}, entry ->
        image_binary = File.read!(path)
        ext = Path.extname(entry.client_name) |> String.downcase()
        filename = "#{Ecto.UUID.generate()}#{ext}"
        dest_dir = Path.join(uploads_dir, "test_step_images")
        File.mkdir_p!(dest_dir)
        File.cp!(path, Path.join(dest_dir, filename))
        {:ok, {image_binary, "/uploads/test_step_images/#{filename}"}}
      end)

    case consumed do
      [] ->
        {:noreply, put_flash(socket, :error, gettext("Please select an image file."))}

      [{image_binary, image_path}] ->
        context = build_ai_context(socket)
        req_opts = Application.get_env(:medoru, :ai_req_opts, [])

        extractor =
          if socket.assigns.image_sentence_inputs_style == "cue_words" do
            &Medoru.AI.ImageTestSteps.extract_image_cue_sentence_steps/2
          else
            &Medoru.AI.ImageTestSteps.extract_image_sentence_input_step/2
          end

        {:noreply,
         socket
         |> assign(:image_sentence_inputs_loading, true)
         |> assign(:image_sentence_inputs_image_path, image_path)
         |> assign(:error, nil)
         |> start_async(:extract_image_sentence_inputs, fn ->
           extractor.(image_binary, context: context, req_opts: req_opts)
         end)}
    end
  end

  @impl true
  def handle_event("update_extracted_image_sentence_input", params, socket) do
    # Form-based editor: the triggering input's name arrives as _target and its
    # value under that name (fall back to the old field/value payload shape).
    field = params["field"] || List.wrap(params["_target"]) |> List.first()

    if is_nil(field) do
      {:noreply, socket}
    else
      value = params["value"] || params[field] || ""

      extracted = socket.assigns.extracted_image_sentence_input || %{}

      updated =
        case String.split(field, ":", parts: 3) do
          ["example"] ->
            Map.put(extracted, :example, value)

          ["sub", index, sub_field] ->
            index = String.to_integer(index)
            sub_questions = Map.get(extracted, :sub_questions, [])

            updated_subs =
              List.update_at(sub_questions, index, fn sq ->
                Map.put(sq, sub_field, normalize_extracted_sub_field(sub_field, value))
              end)

            Map.put(extracted, :sub_questions, updated_subs)

          _ ->
            extracted
        end

      {:noreply, assign(socket, :extracted_image_sentence_input, updated)}
    end
  end

  @impl true
  def handle_event("save_image_sentence_input_step", _params, socket) do
    test = socket.assigns.test
    extracted = socket.assigns.extracted_image_sentence_input
    sub_questions = (extracted && Map.get(extracted, :sub_questions)) || []

    if extracted == nil or sub_questions == [] do
      {:noreply, put_flash(socket, :error, gettext("No step to save."))}
    else
      # Ensure every sub_question carries a "cue" key ("" for picture-style
      # worksheets) so consumers can rely on it being present.
      sub_questions = Enum.map(sub_questions, &Map.put_new(&1, "cue", ""))
      total_points = Enum.reduce(sub_questions, 0, &(Map.get(&1, "points", 5) + &2))

      attrs = %{
        "step_type" => "grammar",
        "question_type" => "image_sentence_inputs",
        "question" =>
          gettext("Look at each numbered picture and write a sentence following the example"),
        "points" => total_points,
        "correct_answer" =>
          Enum.map_join(sub_questions, "\n", &Map.get(&1, "correct_answer", "")),
        "question_data" => %{
          "image_path" =>
            socket.assigns.image_sentence_inputs_image_path ||
              get_in(
                (socket.assigns.editing_step && socket.assigns.editing_step.question_data) || %{},
                [
                  "image_path"
                ]
              ),
          "example" => Map.get(extracted, :example, ""),
          "sub_questions" => sub_questions
        }
      }

      case socket.assigns.editing_step do
        nil ->
          attrs = Map.put(attrs, "order_index", socket.assigns.step_count)

          case Tests.create_test_step(test, attrs) do
            {:ok, _step} ->
              finish_image_sentence_input_save(socket, gettext("Step added successfully."))

            {:error, changeset} ->
              require Logger

              Logger.error(
                "Failed to save image sentence inputs step: #{inspect(changeset.errors)}"
              )

              {:noreply, put_flash(socket, :error, gettext("Failed to save step."))}
          end

        editing_step ->
          case Tests.update_test_step(editing_step, attrs) do
            {:ok, _step} ->
              finish_image_sentence_input_save(socket, gettext("Step updated successfully."))

            {:error, changeset} ->
              require Logger

              Logger.error(
                "Failed to update image sentence inputs step: #{inspect(changeset.errors)}"
              )

              {:noreply, put_flash(socket, :error, gettext("Failed to save step."))}
          end
      end
    end
  end

  @impl true
  def handle_event(
        "update_extracted_make_question_answer_step",
        %{"index" => index, "field" => field, "value" => value},
        socket
      ) do
    index = String.to_integer(index)
    steps = socket.assigns.extracted_grammar_make_question_answer_steps || []

    updated_steps =
      List.update_at(steps, index, fn step ->
        Map.put(step, field, value)
      end)

    {:noreply, assign(socket, :extracted_grammar_make_question_answer_steps, updated_steps)}
  end

  @impl true
  def handle_event("save_make_question_answer_steps", _params, socket) do
    test = socket.assigns.test
    steps = socket.assigns.extracted_grammar_make_question_answer_steps || []

    if steps == [] do
      {:noreply, put_flash(socket, :error, gettext("No steps to save."))}
    else
      results =
        steps
        |> Enum.with_index()
        |> Enum.map(fn {step, i} ->
          extracted_examples = socket.assigns.make_question_answer_examples || []

          example =
            (step["example"] || "")
            |> case do
              "" -> Enum.join(extracted_examples, "\n")
              example -> example
            end

          attrs = %{
            "order_index" => socket.assigns.step_count + i,
            "step_type" => "grammar",
            "question_type" => "grammar_make_question_answer",
            "question" => gettext("Make a question in the pattern and answer it"),
            "points" => 10,
            "correct_answer" => "N/A",
            "question_data" => %{
              "example" => example,
              "requirement" => step["requirement"] || "",
              "expected_question" => step["expected_question"] || "",
              "expected_answer" => step["expected_answer"] || "",
              "expected_question_reading" => step["expected_question_reading"] || "",
              "expected_answer_reading" => step["expected_answer_reading"] || "",
              "examples" => step["examples"] || []
            }
          }

          Tests.create_test_step(test, attrs)
        end)

      errors =
        Enum.filter(results, fn
          {:error, _} -> true
          _ -> false
        end)

      if errors != [] do
        require Logger

        Enum.each(errors, fn {:error, changeset} ->
          Logger.error("Failed to save make question/answer step: #{inspect(changeset.errors)}")
        end)
      end

      if errors == [] do
        steps = Tests.list_test_steps(test.id)
        test = Tests.get_test!(test.id)

        {:noreply,
         socket
         |> assign(:show_step_form, false)
         |> assign(:step_changeset, nil)
         |> assign(:step_form, nil)
         |> assign(:steps, steps)
         |> assign(:step_count, length(steps))
         |> assign(:test, test)
         |> assign(:extracted_grammar_make_question_answer_steps, nil)
         |> assign(:make_question_answer_examples, nil)
         |> put_flash(:info, gettext("%{count} steps added!", count: length(steps)))}
      else
        {:noreply, put_flash(socket, :error, gettext("Failed to save some steps."))}
      end
    end
  end

  @impl true
  def handle_event("validate_step", %{"step" => step_params}, socket) do
    attrs = parse_options_from_params(step_params)

    # Get existing question_data from changeset changes or original step data
    existing_question_data =
      case socket.assigns.step_changeset do
        %{changes: %{question_data: data}} when is_map(data) and map_size(data) > 0 ->
          data

        _ ->
          # Fall back to original step's question_data when editing
          case socket.assigns.editing_step do
            %{question_data: data} when is_map(data) -> data
            _ -> %{}
          end
      end

    # Handle checkboxes specially - if not in params, they were unchecked
    attrs =
      if map_size(existing_question_data) > 0 do
        new_question_data = Map.get(attrs, "question_data", %{})

        # Check if auto_generate was toggled off (field not in params means unchecked)
        new_question_data =
          if Map.has_key?(existing_question_data, "auto_generate") and
               not Map.has_key?(new_question_data, "auto_generate") do
            # Checkbox was unchecked - explicitly set to false
            Map.put(new_question_data, "auto_generate", false)
          else
            new_question_data
          end

        # Check if show_pattern was toggled off (field not in params means unchecked)
        new_question_data =
          if Map.has_key?(existing_question_data, "show_pattern") and
               not Map.has_key?(new_question_data, "show_pattern") do
            # Checkbox was unchecked - explicitly set to false
            Map.put(new_question_data, "show_pattern", false)
          else
            new_question_data
          end

        # Merge new data with existing, preserving checkbox states
        merged = Map.merge(existing_question_data, new_question_data)
        # Normalize checkbox values after merging
        normalized = normalize_checkbox_values(merged)
        Map.put(attrs, "question_data", normalized)
      else
        attrs
      end

    # Use the existing step if editing, otherwise use a new struct
    base_step = socket.assigns.editing_step || %TestStep{}

    changeset =
      base_step
      |> TestStep.changeset(attrs)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event("save_step", %{"step" => step_params}, socket) do
    test = socket.assigns.test
    step_type = socket.assigns.step_type

    # Parse options from textarea (newline-separated)
    attrs =
      step_params
      |> parse_options_from_params()
      |> Map.put("order_index", socket.assigns.step_count)

    # Include question_data from the current changeset if it exists
    # Normalize pattern to list if it's a map (from form data)
    attrs =
      case socket.assigns.step_changeset do
        %{changes: %{question_data: data}} when is_map(data) and map_size(data) > 0 ->
          normalized_data =
            data
            |> normalize_pattern_in_question_data()
            |> normalize_checkbox_values()
            |> normalize_question_data_for_type(step_type)

          Map.put(attrs, "question_data", normalized_data)

        _ ->
          attrs
      end

    # For fill type, add reading_answer and include_reading to question_data
    attrs =
      if step_type == :fill do
        reading_answer = socket.assigns.reading_answer
        include_reading = socket.assigns.include_reading
        points = if include_reading, do: 3, else: 2

        question_data = Map.get(attrs, "question_data", %{})
        question_data = Map.put(question_data, "include_reading", include_reading)

        question_data =
          if include_reading && reading_answer && reading_answer != "" do
            Map.put(question_data, "reading_answer", reading_answer)
          else
            question_data
          end

        attrs
        |> Map.put("question_data", question_data)
        |> Map.put("points", points)
      else
        attrs
      end

    # For make question/answer steps, canonicalize the examples textarea into
    # an examples list so student rendering can rely on question_data["examples"]
    attrs =
      if step_type == :grammar_make_question_answer do
        question_data =
          attrs
          |> Map.get("question_data", %{})
          |> normalize_make_question_answer_examples()

        Map.put(attrs, "question_data", question_data)
      else
        attrs
      end

    # For grammar step types, set a default correct_answer (not applicable)
    attrs =
      if step_type in [
           :sentence_validation,
           :conjugation,
           :conjugation_multichoice,
           :word_order,
           :grammar_make_question_answer
         ] do
        Map.put_new(attrs, "correct_answer", "N/A")
      else
        attrs
      end

    # For conjugation multichoice, prepend the generated answer to options
    attrs =
      if step_type == :conjugation_multichoice do
        question_data = Map.get(attrs, "question_data", %{})
        generated_answer = question_data["generated_answer"]
        options = Map.get(attrs, "options", [])

        if generated_answer && generated_answer != "" do
          # Prepend correct answer to options, avoiding duplicates
          new_options =
            [generated_answer | Enum.reject(options, &(String.trim(&1) == generated_answer))]

          Map.put(attrs, "options", new_options)
        else
          attrs
        end
      else
        attrs
      end

    # For listening steps, handle audio upload and prepend correct answer to options
    attrs = handle_audio_upload(socket, attrs)

    attrs =
      if step_type == :listening do
        correct = Map.get(attrs, "correct_answer", "")
        options = Map.get(attrs, "options", [])

        if correct != "" and correct not in options do
          Map.put(attrs, "options", [correct | options])
        else
          attrs
        end
      else
        attrs
      end

    # For meaning_to_word / meaning_to_text steps, derive question_data,
    # question, and correct_answer from the attached word and selected segments
    attrs = apply_meaning_step_attrs(socket, attrs)

    # For picture_multichoice, validate all words have images
    attrs_result =
      if step_type == :picture_multichoice do
        validate_picture_multichoice_words(attrs, socket.assigns[:option_word_ids] || [])
      else
        {:ok, attrs}
      end

    case attrs_result do
      {:error, error_message} ->
        {:noreply,
         socket
         |> put_flash(:error, error_message)}

      {:ok, attrs} ->
        case Tests.create_test_step(test, attrs) do
          {:ok, _step} ->
            steps = Tests.list_test_steps(test.id)
            test = Tests.get_test!(test.id)

            {:noreply,
             socket
             |> assign(:steps, steps)
             |> assign(:step_count, length(steps))
             |> assign(:test, test)
             |> assign(:show_step_form, false)
             |> assign(:step_changeset, nil)
             |> assign(:step_form, nil)
             |> assign(:new_option_text, "")
             |> assign(:option_word_ids, [])
             |> assign(:option_word_search_query, "")
             |> assign(:available_option_words, [])
             |> reset_attempts_flash(test, gettext("Step added successfully."))}

          {:error, changeset} ->
            require Logger
            Logger.error("Failed to save step: #{inspect(changeset.errors)}")

            {:noreply,
             socket
             |> assign(:step_changeset, changeset)
             |> assign(:step_form, to_form(changeset, as: :step))
             |> put_flash(:error, gettext("Failed to save step. Please check the form."))}
        end
    end
  end

  @impl true
  def handle_event("edit_step", %{"step-id" => step_id}, socket) do
    step = Tests.get_test_step(step_id)

    if step do
      changeset = TestStep.changeset(step, %{})

      # Load grammar pattern elements from step's question_data - BUG 1 FIX
      grammar_pattern_elements =
        case step.question_data do
          %{"pattern" => pattern} when is_list(pattern) ->
            pattern

          %{"pattern" => pattern} when is_map(pattern) ->
            # Convert map with string keys to list
            pattern
            |> Enum.sort_by(fn {k, _} -> String.to_integer(k) end)
            |> Enum.map(fn {_, v} -> v end)

          _ ->
            []
        end

      meaning_step_type =
        case step.question_data do
          %{"type" => "meaning_to_word"} -> :meaning_to_word
          %{"type" => "meaning_to_text"} -> :meaning_to_text
          _ -> nil
        end

      meaning_indices =
        case step.question_data do
          %{"meaning_indices" => indices} when is_list(indices) ->
            indices |> Enum.uniq() |> Enum.sort()

          _ ->
            []
        end

      # For image sentence inputs steps, populate the extraction-style
      # editing UI from the saved question_data so teachers get the
      # per-sub-question editor instead of the generic form.
      {extracted_image_sentence_input, isi_image_path} =
        if step.question_type == :image_sentence_inputs do
          qd = step.question_data || %{}

          extracted = %{
            example: qd["example"] || "",
            sub_questions: qd["sub_questions"] || [],
            image_path: qd["image_path"]
          }

          {extracted, qd["image_path"]}
        else
          {nil, nil}
        end

      {:noreply,
       socket
       |> assign(:show_step_form, true)
       |> assign(:editing_step, step)
       |> assign(:step_changeset, changeset)
       |> assign(:step_form, to_form(changeset, as: :step))
       |> assign(:step_type, step.question_type)
       |> assign(:new_option_text, "")
       |> assign(:grammar_pattern_elements, grammar_pattern_elements)
       |> assign(:selected_word, nil)
       |> assign(:selected_kanji, nil)
       |> assign(:meaning_step_type, meaning_step_type)
       |> assign(:meaning_indices, meaning_indices)
       |> assign(:extracted_image_sentence_input, extracted_image_sentence_input)
       |> assign(:image_sentence_inputs_image_path, isi_image_path)}
    else
      {:noreply, put_flash(socket, :error, gettext("Step not found."))}
    end
  end

  @impl true
  def handle_event("update_step", %{"step" => step_params}, socket) do
    step = socket.assigns.editing_step
    step_type = socket.assigns.step_type

    # Parse options from textarea (newline-separated)
    attrs =
      step_params
      |> parse_options_from_params()
      |> Map.put("step_type", step_type_to_category(step_type))
      |> Map.put("question_type", step_type)

    # Include question_data from the current changeset if it exists
    # Normalize pattern to list if it's a map (from form data)
    attrs =
      case socket.assigns.step_changeset do
        %{changes: %{question_data: data}} when is_map(data) and map_size(data) > 0 ->
          normalized_data =
            data
            |> normalize_pattern_in_question_data()
            |> normalize_question_data_for_type(step_type)

          Map.put(attrs, "question_data", normalized_data)

        _ ->
          attrs
      end

    # For fill type, add reading_answer and include_reading to question_data
    attrs =
      if step_type == :fill do
        reading_answer = socket.assigns.reading_answer
        include_reading = socket.assigns.include_reading
        points = if include_reading, do: 3, else: 2

        question_data = Map.get(attrs, "question_data", %{})
        question_data = Map.put(question_data, "include_reading", include_reading)

        question_data =
          if include_reading && reading_answer && reading_answer != "" do
            Map.put(question_data, "reading_answer", reading_answer)
          else
            question_data
          end

        attrs
        |> Map.put("question_data", question_data)
        |> Map.put("points", points)
      else
        attrs
      end

    # For make question/answer steps, canonicalize the examples textarea into
    # an examples list so student rendering can rely on question_data["examples"]
    attrs =
      if step_type == :grammar_make_question_answer do
        question_data =
          attrs
          |> Map.get("question_data", %{})
          |> normalize_make_question_answer_examples()

        Map.put(attrs, "question_data", question_data)
      else
        attrs
      end

    # For grammar step types, set a default correct_answer (not applicable)
    attrs =
      if step_type in [
           :sentence_validation,
           :conjugation,
           :conjugation_multichoice,
           :word_order,
           :grammar_make_question_answer
         ] do
        Map.put_new(attrs, "correct_answer", "N/A")
      else
        attrs
      end

    # For conjugation multichoice, prepend the generated answer to options
    attrs =
      if step_type == :conjugation_multichoice do
        question_data = Map.get(attrs, "question_data", %{})
        generated_answer = question_data["generated_answer"]
        options = Map.get(attrs, "options", [])

        if generated_answer && generated_answer != "" do
          # Prepend correct answer to options, avoiding duplicates
          new_options =
            [generated_answer | Enum.reject(options, &(String.trim(&1) == generated_answer))]

          Map.put(attrs, "options", new_options)
        else
          attrs
        end
      else
        attrs
      end

    # For listening steps, handle audio upload and prepend correct answer to options
    attrs = handle_audio_upload(socket, attrs)

    attrs =
      if step_type == :listening do
        correct = Map.get(attrs, "correct_answer", "")
        options = Map.get(attrs, "options", [])

        if correct != "" and correct not in options do
          Map.put(attrs, "options", [correct | options])
        else
          attrs
        end
      else
        attrs
      end

    # For meaning_to_word / meaning_to_text steps, derive question_data,
    # question, and correct_answer from the attached word and selected segments
    attrs = apply_meaning_step_attrs(socket, attrs)

    case Tests.update_test_step(step, attrs) do
      {:ok, _updated_step} ->
        test = socket.assigns.test
        steps = Tests.list_test_steps(test.id)
        test = Tests.get_test!(test.id)

        {:noreply,
         socket
         |> assign(:steps, steps)
         |> assign(:test, test)
         |> assign(:show_step_form, false)
         |> assign(:editing_step, nil)
         |> assign(:step_changeset, nil)
         |> assign(:step_form, nil)
         |> reset_attempts_flash(test, gettext("Step updated successfully."))}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:step_changeset, changeset)
         |> assign(:step_form, to_form(changeset, as: :step))}
    end
  end

  @impl true
  def handle_event("delete_step", %{"step-id" => step_id}, socket) do
    step = Tests.get_test_step(step_id)

    if step do
      case Tests.delete_test_step(step) do
        {:ok, _} ->
          test = socket.assigns.test
          steps = Tests.list_test_steps(test.id)
          test = Tests.get_test!(test.id)

          {:noreply,
           socket
           |> assign(:steps, steps)
           |> assign(:step_count, length(steps))
           |> assign(:test, test)
           |> reset_attempts_flash(test, gettext("Step deleted."))}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to delete step."))}
      end
    else
      {:noreply, put_flash(socket, :error, gettext("Step not found."))}
    end
  end

  @impl true
  def handle_event("reorder_steps", %{"step_ids" => step_ids}, socket) do
    test_id = socket.assigns.test.id

    # Update order in database
    Tests.reorder_steps(test_id, step_ids)

    # Reload steps and test
    steps = Tests.list_test_steps(test_id)
    test = Tests.get_test!(test_id)

    {:noreply,
     socket
     |> assign(:steps, steps)
     |> assign(:test, test)
     |> reset_attempts_flash(test, gettext("Steps reordered."))}
  end

  @impl true
  def handle_event("mark_ready", _params, socket) do
    test = socket.assigns.test

    if socket.assigns.step_count == 0 do
      {:noreply,
       put_flash(socket, :error, gettext("Add at least one step before marking ready."))}
    else
      case Tests.mark_test_ready(test) do
        {:ok, _updated_test} ->
          {:noreply,
           socket
           |> put_flash(:info, gettext("Test marked as ready for publishing."))
           |> push_navigate(to: ~p"/teacher/tests/#{test.id}")}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to update test status."))}
      end
    end
  end

  @impl true
  def handle_event("add_option", _params, socket) do
    value = socket.assigns.new_option_text
    trimmed = String.trim(value)

    if trimmed == "" do
      {:noreply, socket}
    else
      current_form = socket.assigns.step_form
      existing_options = current_form[:options].value || []
      correct_answer = current_form[:correct_answer].value
      step_type = socket.assigns.step_type

      # Don't add if already exists (case-insensitive check)
      already_exists =
        Enum.any?(existing_options, fn opt ->
          String.downcase(String.trim(opt)) == String.downcase(trimmed)
        end)

      if already_exists do
        socket =
          socket
          |> assign(:new_option_text, "")
          |> put_flash(:error, gettext("This option already exists."))

        # Schedule flash clear after 5 seconds
        Process.send_after(self(), :clear_flash, 5000)

        {:noreply, push_event(socket, "clear_option_input", %{})}
      else
        # Add new option (wrong answer)
        new_options = existing_options ++ [trimmed]

        # Preserve question_data for auto-generate functionality
        question_data = current_form[:question_data].value || %{}

        updated_params = %{
          "question" => current_form[:question].value,
          "correct_answer" => correct_answer,
          "word_id" => current_form[:word_id].value,
          "options" => new_options,
          "hints" => current_form[:hints].value,
          "explanation" => current_form[:explanation].value,
          "kanji_id" => current_form[:kanji_id].value,
          "question_data" => question_data
        }

        # For picture_multichoice, also track option_word_ids
        socket =
          if step_type == :picture_multichoice do
            # Initialize option_word_ids if not exists
            current_word_ids = socket.assigns[:option_word_ids] || %{}
            # We don't have a word_id here - just text was typed
            # This will be filled in when a word is selected from search
            assign(socket, :option_word_ids, current_word_ids)
          else
            socket
          end

        changeset =
          %TestStep{}
          |> TestStep.changeset(updated_params)
          |> Map.put(:action, :validate)

        socket =
          socket
          |> assign(:step_changeset, changeset)
          |> assign(:step_form, to_form(changeset, as: :step))
          |> assign(:new_option_text, "")

        {:noreply, push_event(socket, "clear_option_input", %{})}
      end
    end
  end

  @impl true
  def handle_event("remove_option", %{"index" => index}, socket) do
    index = String.to_integer(index)
    current_form = socket.assigns.step_form
    existing_options = current_form[:options].value || []
    step_type = socket.assigns.step_type

    # Remove option at index
    new_options = List.delete_at(existing_options, index)

    # For picture_multichoice, also remove the corresponding word_id
    # Note: option_word_ids includes correct word at index 0, options don't
    # So we need to add 1 to the index to get the correct position in option_word_ids
    socket =
      if step_type == :picture_multichoice do
        option_word_ids = socket.assigns[:option_word_ids] || []
        # +1 because option_word_ids[0] is the correct answer
        new_word_ids = List.delete_at(option_word_ids, index + 1)
        assign(socket, :option_word_ids, new_word_ids)
      else
        socket
      end

    # Preserve question_data for auto-generate functionality
    question_data = current_form[:question_data].value || %{}

    updated_params = %{
      "question" => current_form[:question].value,
      "correct_answer" => current_form[:correct_answer].value,
      "word_id" => current_form[:word_id].value,
      "options" => new_options,
      "hints" => current_form[:hints].value,
      "explanation" => current_form[:explanation].value,
      "kanji_id" => current_form[:kanji_id].value,
      "question_data" => question_data
    }

    changeset =
      %TestStep{}
      |> TestStep.changeset(updated_params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event("update_new_option", %{"value" => value}, socket) do
    {:noreply, assign(socket, :new_option_text, value)}
  end

  @impl true
  def handle_event("update_correct_answer", %{"value" => new_answer}, socket) do
    current_form = socket.assigns.step_form
    existing_options = current_form[:options].value || []
    old_answer = current_form[:correct_answer].value

    new_answer_trimmed = String.trim(new_answer)
    old_answer_trimmed = if old_answer, do: String.trim(old_answer), else: ""

    # Only update if the answer has actually changed
    if new_answer_trimmed == "" or new_answer_trimmed == old_answer_trimmed do
      {:noreply, socket}
    else
      # Replace old correct answer with new one in the options list
      updated_options =
        existing_options
        |> Enum.map(fn opt ->
          if String.trim(opt) == old_answer_trimmed do
            new_answer_trimmed
          else
            opt
          end
        end)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq_by(&String.downcase(String.trim(&1)))

      # Ensure new answer is in options if it wasn't there
      updated_options =
        if Enum.any?(updated_options, fn opt ->
             String.downcase(String.trim(opt)) == String.downcase(new_answer_trimmed)
           end) do
          updated_options
        else
          [new_answer_trimmed | updated_options]
        end

      updated_params = %{
        "question" => current_form[:question].value,
        "correct_answer" => new_answer_trimmed,
        "word_id" => current_form[:word_id].value,
        "options" => updated_options,
        "hints" => current_form[:hints].value,
        "explanation" => current_form[:explanation].value,
        "kanji_id" => current_form[:kanji_id].value
      }

      changeset =
        %TestStep{}
        |> TestStep.changeset(updated_params)
        |> Map.put(:action, :validate)

      {:noreply,
       socket
       |> assign(:step_changeset, changeset)
       |> assign(:step_form, to_form(changeset, as: :step))}
    end
  end

  @impl true
  def handle_event("search_words", %{"value" => query}, socket) do
    words =
      if String.length(query) >= 1 do
        Content.search_words(query, limit: 10)
      else
        []
      end

    # Detect search type based on input
    search_type = detect_search_type(query)

    {:noreply,
     socket
     |> assign(:word_search_query, query)
     |> assign(:available_words, words)
     |> assign(:search_type, search_type)}
  end

  @impl true
  def handle_event("search_option_words", %{"value" => query}, socket) do
    # For picture_multichoice - search words with images only
    words =
      if String.length(query) >= 1 do
        Content.search_words(query, limit: 10)
        |> Enum.filter(&(&1.image_path && &1.image_path != ""))
      else
        []
      end

    {:noreply,
     socket
     |> assign(:option_word_search_query, query)
     |> assign(:available_option_words, words)}
  end

  @impl true
  def handle_event("select_option_word", %{"word-id" => word_id}, socket) do
    # For picture_multichoice - add a word as a wrong option
    word = Content.get_word!(word_id)
    current_form = socket.assigns.step_form
    existing_options = current_form[:options].value || []
    correct_answer = current_form[:correct_answer].value
    option_word_ids = socket.assigns[:option_word_ids] || []

    localized_meaning = Content.get_localized_meaning(word, socket.assigns.locale)
    trimmed_meaning = String.trim(localized_meaning)

    # Don't add if already exists
    already_exists =
      Enum.any?(existing_options, fn opt ->
        String.downcase(String.trim(opt)) == String.downcase(trimmed_meaning)
      end)

    if already_exists do
      socket =
        socket
        |> assign(:option_word_search_query, "")
        |> assign(:available_option_words, [])
        |> put_flash(:error, gettext("This option already exists."))

      Process.send_after(self(), :clear_flash, 5000)

      {:noreply, socket}
    else
      # Add the word's meaning as option and track its word_id
      new_options = existing_options ++ [trimmed_meaning]
      new_option_word_ids = option_word_ids ++ [word_id]

      updated_params = %{
        "question" => current_form[:question].value,
        "correct_answer" => correct_answer,
        "word_id" => current_form[:word_id].value,
        "options" => new_options,
        "hints" => current_form[:hints].value,
        "explanation" => current_form[:explanation].value,
        "kanji_id" => current_form[:kanji_id].value
      }

      changeset =
        %TestStep{}
        |> TestStep.changeset(updated_params)
        |> Map.put(:action, :validate)

      {:noreply,
       socket
       |> assign(:step_changeset, changeset)
       |> assign(:step_form, to_form(changeset, as: :step))
       |> assign(:option_word_ids, new_option_word_ids)
       |> assign(:option_word_search_query, "")
       |> assign(:available_option_words, [])}
    end
  end

  @impl true
  def handle_event("select_word", %{"word-id" => word_id}, socket) do
    word = Content.get_word!(word_id)
    search_type = socket.assigns.search_type

    # Update the form with word info - merge with existing form data
    current_form = socket.assigns.step_form
    step_type = socket.assigns.step_type

    # Generate question based on search type and step type
    # Use localized meaning for the teacher's locale
    localized_meaning = Content.get_localized_meaning(word, socket.assigns.locale)

    meaning_step_type = socket.assigns[:meaning_step_type]

    {question, correct_answer} =
      if meaning_step_type do
        joined =
          word.meaning |> MeaningSegments.split() |> MeaningSegments.join()

        {if(joined == "", do: word.meaning, else: joined), "#{word.text} / #{word.reading}"}
      else
        case {step_type, search_type} do
          {:multichoice, :reading} ->
            # User searched by reading (hiragana/katakana)
            {gettext("How do you read '%{meaning}'?", meaning: localized_meaning), word.text}

          {:multichoice, _} ->
            # User searched by meaning (English) or other
            {gettext("What is the meaning of '%{word}'?", word: word.text), localized_meaning}

          {_, _} ->
            # Default for fill and other types
            {gettext("What is the meaning of '%{word}'?", word: word.text), localized_meaning}
        end
      end

    # For multichoice, ensure correct_answer is in options and trimmed
    trimmed_answer = String.trim(correct_answer)
    existing_options = current_form[:options].value || []

    # Clean up existing options - remove empty strings and the old correct answer if any
    cleaned_options =
      existing_options
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    options =
      if step_type in [:multichoice, :picture_multichoice] do
        # Don't duplicate if already exists
        if trimmed_answer in cleaned_options do
          cleaned_options
        else
          [trimmed_answer | cleaned_options]
        end
      else
        cleaned_options
      end

    updated_params = %{
      "question" => question,
      "correct_answer" => trimmed_answer,
      "word_id" => word_id,
      "options" => options,
      "hints" => current_form[:hints].value,
      "explanation" => current_form[:explanation].value
    }

    changeset =
      %TestStep{}
      |> TestStep.changeset(updated_params)
      |> Map.put(:action, :validate)

    socket =
      socket
      |> assign(:step_changeset, changeset)
      |> assign(:step_form, to_form(changeset, as: :step))
      |> assign(:selected_word, word)
      |> assign(:word_search_query, "")
      |> assign(:available_words, [])
      |> assign(:search_type, nil)

    # For picture_multichoice, store the correct word_id as first in option_word_ids
    socket =
      if step_type == :picture_multichoice do
        assign(socket, :option_word_ids, [word_id])
      else
        socket
      end

    # For fill type, also store selected word and reset custom meaning
    socket =
      if step_type == :fill do
        socket
        |> assign(:selected_word, word)
        |> assign(:custom_meaning, "")
        |> assign(:use_default_meaning, true)
        |> assign(:reading_answer, word.reading)
        |> assign(:include_reading, true)
      else
        socket
      end

    # For meaning_to_word / meaning_to_text, default to all meaning segments selected
    socket =
      if meaning_step_type do
        segment_count = word.meaning |> MeaningSegments.split() |> length()

        meaning_indices =
          if segment_count > 0, do: Enum.to_list(0..(segment_count - 1)), else: []

        assign(socket, :meaning_indices, meaning_indices)
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("toggle_default_meaning", _params, socket) do
    current_value = socket.assigns.use_default_meaning
    new_value = not current_value

    # Update correct_answer based on toggle
    selected_word = socket.assigns.selected_word

    correct_answer =
      cond do
        new_value and selected_word ->
          # Switching to default - use localized word meaning
          Content.get_localized_meaning(selected_word, socket.assigns.locale)

        not new_value ->
          # Switching to custom - use custom meaning if set
          socket.assigns.custom_meaning

        true ->
          ""
      end

    # Update the changeset with new correct_answer
    current_form = socket.assigns.step_form

    updated_params = %{
      "question" => current_form[:question].value,
      "correct_answer" => correct_answer,
      "word_id" => current_form[:word_id].value,
      "hints" => current_form[:hints].value,
      "explanation" => current_form[:explanation].value
    }

    changeset =
      %TestStep{}
      |> TestStep.changeset(updated_params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:use_default_meaning, new_value)
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event("update_custom_meaning", %{"value" => value}, socket) do
    # Update custom meaning and correct_answer
    current_form = socket.assigns.step_form

    updated_params = %{
      "question" => current_form[:question].value,
      "correct_answer" => value,
      "word_id" => current_form[:word_id].value,
      "hints" => current_form[:hints].value,
      "explanation" => current_form[:explanation].value
    }

    changeset =
      %TestStep{}
      |> TestStep.changeset(updated_params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:custom_meaning, value)
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event("toggle_meaning_segment", %{"index" => index_str}, socket) do
    index = String.to_integer(index_str)
    current = socket.assigns[:meaning_indices] || []

    meaning_indices =
      if(index in current, do: current -- [index], else: [index | current])
      |> Enum.uniq()
      |> Enum.sort()

    # Keep the question field in sync with the selected segments
    changeset = socket.assigns.step_changeset

    changeset =
      case socket.assigns[:selected_word] do
        nil ->
          changeset

        word ->
          selected = MeaningSegments.pick_indices(word.meaning, meaning_indices)

          question =
            case selected do
              [] -> word.meaning
              _ -> MeaningSegments.join(selected)
            end

          Changeset.put_change(changeset, :question, question)
      end

    {:noreply,
     socket
     |> assign(:meaning_indices, meaning_indices)
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event("update_reading_answer", %{"value" => value}, socket) do
    {:noreply, assign(socket, :reading_answer, value)}
  end

  @impl true
  def handle_event("toggle_include_reading", _params, socket) do
    current_value = socket.assigns.include_reading
    new_value = not current_value

    # Update points based on include_reading
    # 3 points if reading is included, 2 points if only meaning
    new_points = if new_value, do: 3, else: 2

    # Update the changeset with new points
    current_form = socket.assigns.step_form

    updated_params = %{
      "question" => current_form[:question].value,
      "correct_answer" => current_form[:correct_answer].value,
      "word_id" => current_form[:word_id].value,
      "hints" => current_form[:hints].value,
      "explanation" => current_form[:explanation].value,
      "points" => new_points
    }

    changeset =
      %TestStep{}
      |> TestStep.changeset(updated_params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:include_reading, new_value)
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event("search_kanji", %{"value" => query}, socket) do
    kanji =
      if String.length(query) >= 1 do
        Content.search_kanji(query, limit: 10)
      else
        []
      end

    {:noreply,
     socket
     |> assign(:kanji_search_query, query)
     |> assign(:available_kanji, kanji)}
  end

  @impl true
  def handle_event("select_kanji", %{"kanji-id" => kanji_id}, socket) do
    kanji = Content.get_kanji_with_readings!(kanji_id)

    # Get readings for the kanji
    on_readings =
      kanji.kanji_readings
      |> Enum.filter(&(&1.reading_type == :on))
      |> Enum.map(& &1.reading)

    kun_readings =
      kanji.kanji_readings
      |> Enum.filter(&(&1.reading_type == :kun))
      |> Enum.map(& &1.reading)

    # Build readings display for explanation
    readings_text =
      case {on_readings, kun_readings} do
        {[], []} ->
          ""

        {on, []} ->
          gettext("On: %{readings}", readings: Enum.join(on, ", "))

        {[], kun} ->
          gettext("Kun: %{readings}", readings: Enum.join(kun, ", "))

        {on, kun} ->
          gettext("On: %{on_readings}, Kun: %{kun_readings}",
            on_readings: Enum.join(on, ", "),
            kun_readings: Enum.join(kun, ", ")
          )
      end

    # For the question, use the first meaning as the target word
    target_meaning = List.first(kanji.meanings) || ""

    # Extract stroke data for validation
    strokes =
      case kanji.stroke_data do
        %{"strokes" => s} when is_list(s) -> s
        _ -> []
      end

    updated_params = %{
      "question" => gettext("Draw the kanji for '%{meaning}'", meaning: target_meaning),
      "correct_answer" => String.trim(kanji.character),
      "kanji_id" => kanji_id,
      "hints" => [],
      "explanation" => readings_text,
      "question_data" => %{
        "type" => "kanji_writing",
        "kanji" => kanji.character,
        "meanings" => kanji.meanings,
        "stroke_count" => kanji.stroke_count,
        "strokes" => strokes
      }
    }

    changeset =
      %TestStep{}
      |> TestStep.changeset(updated_params)
      |> Map.put(:action, :validate)

    show_kanji_preview =
      case kanji.stroke_data do
        %{"strokes" => s} when is_list(s) and length(s) > 0 -> true
        _ -> false
      end

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))
     |> assign(:selected_kanji, kanji)
     |> assign(:show_kanji_preview, show_kanji_preview)
     |> assign(:kanji_search_query, "")
     |> assign(:available_kanji, [])}
  end

  def handle_event("add_pattern_element", %{"type" => type}, socket) do
    current_elements = socket.assigns.grammar_pattern_elements || []

    new_element =
      case type do
        "word_slot" ->
          %{
            "type" => "word_slot",
            "word_type" => "verb",
            "optional" => false
          }

        "word_class" ->
          %{
            "type" => "word_class",
            "word_class_id" => nil,
            "word_class_name" => nil,
            "optional" => false
          }

        "literal" ->
          %{
            "type" => "literal",
            "text" => ""
          }

        _ ->
          %{"type" => "literal", "text" => ""}
      end

    elements = current_elements ++ [new_element]

    # Update question_data in changeset
    changeset = socket.assigns.step_changeset

    question_data =
      (Changeset.get_field(changeset, :question_data) || %{})
      |> Map.put("pattern", elements)

    changeset =
      changeset
      |> Changeset.put_change(:question_data, question_data)

    {:noreply,
     socket
     |> assign(:grammar_pattern_elements, elements)
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  # Handle phx-click events from buttons/checkboxes
  def handle_event(
        "update_pattern_element",
        %{"index" => index, "field" => field, "value" => value},
        socket
      ) do
    update_pattern_element_by_index(socket, String.to_integer(index), field, value)
  end

  @impl true
  # Handle phx-change events from form selects/inputs
  def handle_event(
        "update_pattern_element",
        %{"_target" => target, "step" => step_params},
        socket
      ) do
    # Extract index and field from _target path like ["step", "question_data", "pattern", "0", "grammar_form"]
    case target do
      ["step", "question_data", "pattern", index_str, field] ->
        index = String.to_integer(index_str)
        # Get the value from nested params
        value =
          get_in(step_params, ["question_data", "pattern", index_str, field])

        update_pattern_element_by_index(socket, index, field, value)

      _ ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("remove_pattern_element", %{"index" => index}, socket) do
    index = String.to_integer(index)
    elements = socket.assigns.grammar_pattern_elements || []

    elements = List.delete_at(elements, index)

    # Update question_data in changeset
    changeset = socket.assigns.step_changeset

    question_data =
      (Changeset.get_field(changeset, :question_data) || %{})
      |> Map.put("pattern", elements)

    changeset =
      changeset
      |> Changeset.put_change(:question_data, question_data)

    {:noreply,
     socket
     |> assign(:grammar_pattern_elements, elements)
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  # ============================================================================
  # Conjugation Auto-generate Events
  # ============================================================================

  @impl true
  # Handle checkbox click - toggle the current state
  def handle_event("toggle_auto_generate", _params, socket) do
    changeset = socket.assigns.step_changeset
    question_data = Changeset.get_field(changeset, :question_data) || %{}

    # Toggle auto_generate flag
    current_value = question_data["auto_generate"] || false
    new_value = not current_value

    updated_question_data = Map.put(question_data, "auto_generate", new_value)

    # Clear auto-generated fields if switching to manual
    updated_question_data =
      if not new_value do
        updated_question_data
        |> Map.delete("generated_question")
        |> Map.delete("generated_answer")
        |> Map.delete("selected_word")
        |> Map.delete("selected_word_text")
        |> Map.delete("word_search_results")
      else
        updated_question_data
      end

    changeset =
      changeset
      |> Changeset.put_change(:question_data, updated_question_data)

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event(
        "update_conjugation_word_type",
        %{"step" => %{"question_data" => %{"word_type" => word_type}}},
        socket
      ) do
    changeset = socket.assigns.step_changeset
    question_data = Changeset.get_field(changeset, :question_data) || %{}

    updated_question_data =
      question_data
      |> Map.put("word_type", word_type)
      |> Map.delete("selected_word")
      |> Map.delete("selected_word_text")
      |> Map.delete("word_search_results")
      |> Map.delete("generated_question")
      |> Map.delete("generated_answer")

    changeset =
      changeset
      |> Changeset.put_change(:question_data, updated_question_data)

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event(
        "search_conjugation_word",
        %{"step" => %{"question_data" => %{"base_word_search" => query}}},
        socket
      ) do
    changeset = socket.assigns.step_changeset
    question_data = Changeset.get_field(changeset, :question_data) || %{}
    word_type = question_data["word_type"]

    # Search for words matching query and word_type
    words =
      if String.length(query) >= 1 do
        Medoru.Content.search_words_by_type(query, word_type, limit: 10)
      else
        []
      end

    updated_question_data = Map.put(question_data, "word_search_results", words)

    changeset =
      changeset
      |> Changeset.put_change(:question_data, updated_question_data)

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  def handle_event("search_conjugation_word", _, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event(
        "select_conjugation_word",
        %{"word-id" => word_id, "word-text" => text, "word-reading" => reading},
        socket
      ) do
    changeset = socket.assigns.step_changeset
    question_data = Changeset.get_field(changeset, :question_data) || %{}

    updated_question_data =
      question_data
      |> Map.put("selected_word", word_id)
      |> Map.put("selected_word_text", text)
      |> Map.put("selected_word_reading", reading)
      |> Map.delete("word_search_results")
      |> Map.delete("base_word_search")

    # Try to generate if we have all required fields
    updated_question_data =
      maybe_generate_conjugation(updated_question_data, socket.assigns.grammar_forms)

    changeset =
      changeset
      |> Changeset.put_change(:question_data, updated_question_data)

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event("clear_selected_conjugation_word", _, socket) do
    changeset = socket.assigns.step_changeset
    question_data = Changeset.get_field(changeset, :question_data) || %{}

    updated_question_data =
      question_data
      |> Map.delete("selected_word")
      |> Map.delete("selected_word_text")
      |> Map.delete("selected_word_reading")
      |> Map.delete("generated_question")
      |> Map.delete("generated_answer")

    changeset =
      changeset
      |> Changeset.put_change(:question_data, updated_question_data)

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  @impl true
  def handle_event(
        "update_target_form",
        %{"step" => %{"question_data" => %{"target_form" => target_form}}},
        socket
      ) do
    changeset = socket.assigns.step_changeset
    question_data = Changeset.get_field(changeset, :question_data) || %{}

    updated_question_data =
      question_data
      |> Map.put("target_form", target_form)

    # Try to generate if we have all required fields
    updated_question_data =
      maybe_generate_conjugation(updated_question_data, socket.assigns.grammar_forms)

    changeset =
      changeset
      |> Changeset.put_change(:question_data, updated_question_data)

    {:noreply,
     socket
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  # Helper to generate conjugation question and answer when all fields are present
  defp maybe_generate_conjugation(
         %{"selected_word" => word_id, "target_form" => target_form, "word_type" => word_type} =
           question_data,
         grammar_forms
       )
       when is_binary(word_id) and is_binary(target_form) and is_binary(word_type) do
    # Find the grammar form matching both name and word_type
    form =
      Enum.find(grammar_forms, fn f -> f.name == target_form and f.word_type == word_type end)

    if form do
      base_word = question_data["selected_word_text"]
      reading = question_data["selected_word_reading"] || base_word

      # Generate question text
      question_template = get_conjugation_question_template(target_form, word_type)
      generated_question = String.replace(question_template, "{word}", base_word)

      # Generate correct answer by applying conjugation
      generated_answer = conjugate_word(base_word, reading, target_form, word_type, form)

      question_data
      |> Map.put("generated_question", generated_question)
      |> Map.put("generated_answer", generated_answer)
      |> Map.put("question", generated_question)
      |> Map.put("base_word", base_word)
    else
      question_data
    end
  end

  defp maybe_generate_conjugation(question_data, _), do: question_data

  # Question templates for each form
  defp get_conjugation_question_template("te-form", "verb"),
    do: "Conjugate {word} to te-form (て形)"

  defp get_conjugation_question_template("ta-form", "verb"),
    do: "Conjugate {word} to ta-form (た形 - past tense)"

  defp get_conjugation_question_template("nai-form", "verb"),
    do: "Conjugate {word} to nai-form (ない形 - negative)"

  defp get_conjugation_question_template("masu-form", "verb"),
    do: "Conjugate {word} to masu-form (ます形 - polite)"

  defp get_conjugation_question_template("potential", "verb"),
    do: "Conjugate {word} to potential form (potential - can do)"

  defp get_conjugation_question_template("conditional", "verb"),
    do: "Conjugate {word} to conditional form (ば形)"

  defp get_conjugation_question_template("volitional", "verb"),
    do: "Conjugate {word} to volitional form (意向形 - let's do)"

  defp get_conjugation_question_template("imperative", "verb"),
    do: "Conjugate {word} to imperative form (命令形)"

  defp get_conjugation_question_template("passive", "verb"),
    do: "Conjugate {word} to passive form (受身形)"

  defp get_conjugation_question_template("causative", "verb"),
    do: "Conjugate {word} to causative form (使役形)"

  defp get_conjugation_question_template("adverbial", "adjective"),
    do: "Conjugate {word} to adverbial form (く form)"

  defp get_conjugation_question_template("past", "adjective"),
    do: "Conjugate {word} to past form (かった form)"

  defp get_conjugation_question_template("negative", "adjective"),
    do: "Conjugate {word} to negative form (くない form)"

  # Legacy form names (for backward compatibility)
  defp get_conjugation_question_template("past-i", "adjective"),
    do: "Conjugate {word} to past form (かった form)"

  defp get_conjugation_question_template("negative-i", "adjective"),
    do: "Conjugate {word} to negative form (くない form)"

  defp get_conjugation_question_template(form_name, _word_type) do
    "Conjugate {word} to #{form_name} form"
  end

  # Simple conjugation logic based on suffix patterns
  defp conjugate_word(base_word, _reading, target_form, word_type, form) do
    cond do
      # Godan verbs (type 1) - end in u, tsu, ru, mu, bu, nu, ku, gu, su
      word_type == "verb" && is_godan_verb?(base_word) ->
        conjugate_godan_verb(base_word, target_form)

      # Ichidan verbs (type 2) - end in iru/eru
      word_type == "verb" ->
        conjugate_ichidan_verb(base_word, target_form)

      # I-adjectives - end in い
      word_type == "adjective" && String.ends_with?(base_word, "い") ->
        conjugate_i_adjective(base_word, target_form)

      # Na-adjectives
      word_type == "adjective" ->
        conjugate_na_adjective(base_word, target_form)

      true ->
        # Fallback - just append suffix pattern if available
        if form.suffix_pattern do
          String.replace_suffix(base_word, "", form.suffix_pattern)
        else
          base_word
        end
    end
  end

  # Determine if a verb is godan (五段) type
  defp is_godan_verb?(word) do
    # Godan verbs don't end in iru/eru (with some exceptions)
    # This is a simplified check
    not String.ends_with?(word, [
      "いる",
      "える",
      "きる",
      "ける",
      "ぎる",
      "げる",
      "しる",
      "せる",
      "ちる",
      "てる",
      "にる",
      "ねる",
      "ひる",
      "へる",
      "びる",
      "べる",
      "みる",
      "める",
      "りる",
      "れる"
    ])
  end

  # Conjugate godan verbs
  defp conjugate_godan_verb(word, "te-form"), do: godan_te_form(word)
  defp conjugate_godan_verb(word, "ta-form"), do: godan_ta_form(word)
  defp conjugate_godan_verb(word, "nai-form"), do: godan_nai_form(word)
  defp conjugate_godan_verb(word, "masu-form"), do: godan_masu_form(word)
  defp conjugate_godan_verb(word, "potential"), do: godan_potential_form(word)
  defp conjugate_godan_verb(word, "conditional"), do: godan_conditional_form(word)
  defp conjugate_godan_verb(word, "volitional"), do: godan_volitional_form(word)
  defp conjugate_godan_verb(word, "imperative"), do: godan_imperative_form(word)
  defp conjugate_godan_verb(word, "passive"), do: godan_passive_form(word)
  defp conjugate_godan_verb(word, "causative"), do: godan_causative_form(word)
  defp conjugate_godan_verb(word, _), do: word

  # Godan verb conjugations
  defp godan_te_form(word) do
    cond do
      String.ends_with?(word, "う") -> String.replace_suffix(word, "う", "って")
      String.ends_with?(word, "つ") -> String.replace_suffix(word, "つ", "って")
      String.ends_with?(word, "る") -> String.replace_suffix(word, "る", "って")
      String.ends_with?(word, "む") -> String.replace_suffix(word, "む", "んで")
      String.ends_with?(word, "ぶ") -> String.replace_suffix(word, "ぶ", "んで")
      String.ends_with?(word, "ぬ") -> String.replace_suffix(word, "ぬ", "んで")
      String.ends_with?(word, "く") -> String.replace_suffix(word, "く", "いて")
      String.ends_with?(word, "ぐ") -> String.replace_suffix(word, "ぐ", "いで")
      String.ends_with?(word, "す") -> String.replace_suffix(word, "す", "して")
      true -> word <> "て"
    end
  end

  defp godan_ta_form(word) do
    cond do
      String.ends_with?(word, "う") -> String.replace_suffix(word, "う", "った")
      String.ends_with?(word, "つ") -> String.replace_suffix(word, "つ", "った")
      String.ends_with?(word, "る") -> String.replace_suffix(word, "る", "った")
      String.ends_with?(word, "む") -> String.replace_suffix(word, "む", "んだ")
      String.ends_with?(word, "ぶ") -> String.replace_suffix(word, "ぶ", "んだ")
      String.ends_with?(word, "ぬ") -> String.replace_suffix(word, "ぬ", "んだ")
      String.ends_with?(word, "く") -> String.replace_suffix(word, "く", "いた")
      String.ends_with?(word, "ぐ") -> String.replace_suffix(word, "ぐ", "いだ")
      String.ends_with?(word, "す") -> String.replace_suffix(word, "す", "した")
      true -> word <> "た"
    end
  end

  defp godan_nai_form(word) do
    case String.last(word) do
      "う" -> String.replace_suffix(word, "う", "わ") <> "ない"
      "つ" -> String.replace_suffix(word, "つ", "た") <> "ない"
      "る" -> String.replace_suffix(word, "る", "ら") <> "ない"
      "む" -> String.replace_suffix(word, "む", "ま") <> "ない"
      "ぶ" -> String.replace_suffix(word, "ぶ", "ば") <> "ない"
      "ぬ" -> String.replace_suffix(word, "ぬ", "な") <> "ない"
      "く" -> String.replace_suffix(word, "く", "か") <> "ない"
      "ぐ" -> String.replace_suffix(word, "ぐ", "が") <> "ない"
      "す" -> String.replace_suffix(word, "す", "さ") <> "ない"
      _ -> word <> "ない"
    end
  end

  defp godan_masu_form(word) do
    case String.last(word) do
      "う" -> String.replace_suffix(word, "う", "い") <> "ます"
      "つ" -> String.replace_suffix(word, "つ", "ち") <> "ます"
      "る" -> String.replace_suffix(word, "る", "り") <> "ます"
      "む" -> String.replace_suffix(word, "む", "み") <> "ます"
      "ぶ" -> String.replace_suffix(word, "ぶ", "び") <> "ます"
      "ぬ" -> String.replace_suffix(word, "ぬ", "に") <> "ます"
      "く" -> String.replace_suffix(word, "く", "き") <> "ます"
      "ぐ" -> String.replace_suffix(word, "ぐ", "ぎ") <> "ます"
      "す" -> String.replace_suffix(word, "す", "し") <> "ます"
      _ -> word <> "ます"
    end
  end

  defp godan_potential_form(word) do
    case String.last(word) do
      "う" -> String.replace_suffix(word, "う", "え") <> "る"
      "つ" -> String.replace_suffix(word, "つ", "て") <> "る"
      "る" -> String.replace_suffix(word, "る", "れ") <> "る"
      "む" -> String.replace_suffix(word, "む", "め") <> "る"
      "ぶ" -> String.replace_suffix(word, "ぶ", "べ") <> "る"
      "ぬ" -> String.replace_suffix(word, "ぬ", "ね") <> "る"
      "く" -> String.replace_suffix(word, "く", "け") <> "る"
      "ぐ" -> String.replace_suffix(word, "ぐ", "げ") <> "る"
      "す" -> String.replace_suffix(word, "す", "せ") <> "る"
      _ -> word <> "る"
    end
  end

  defp godan_conditional_form(word) do
    case String.last(word) do
      "う" -> String.replace_suffix(word, "う", "え") <> "ば"
      "つ" -> String.replace_suffix(word, "つ", "て") <> "ば"
      "る" -> String.replace_suffix(word, "る", "れ") <> "ば"
      "む" -> String.replace_suffix(word, "む", "め") <> "ば"
      "ぶ" -> String.replace_suffix(word, "ぶ", "べ") <> "ば"
      "ぬ" -> String.replace_suffix(word, "ぬ", "ね") <> "ば"
      "く" -> String.replace_suffix(word, "く", "け") <> "ば"
      "ぐ" -> String.replace_suffix(word, "ぐ", "げ") <> "ば"
      "す" -> String.replace_suffix(word, "す", "せ") <> "ば"
      _ -> word <> "ば"
    end
  end

  defp godan_volitional_form(word) do
    case String.last(word) do
      "う" -> String.replace_suffix(word, "う", "お") <> "う"
      "つ" -> String.replace_suffix(word, "つ", "と") <> "う"
      "る" -> String.replace_suffix(word, "る", "ろ") <> "う"
      "む" -> String.replace_suffix(word, "む", "も") <> "う"
      "ぶ" -> String.replace_suffix(word, "ぶ", "ぼ") <> "う"
      "ぬ" -> String.replace_suffix(word, "ぬ", "の") <> "う"
      "く" -> String.replace_suffix(word, "く", "こ") <> "う"
      "ぐ" -> String.replace_suffix(word, "ぐ", "ご") <> "う"
      "す" -> String.replace_suffix(word, "す", "そ") <> "う"
      _ -> word <> "う"
    end
  end

  defp godan_imperative_form(word) do
    case String.last(word) do
      "う" -> String.replace_suffix(word, "う", "え")
      "つ" -> String.replace_suffix(word, "つ", "て")
      "る" -> String.replace_suffix(word, "る", "れ")
      "む" -> String.replace_suffix(word, "む", "め")
      "ぶ" -> String.replace_suffix(word, "ぶ", "べ")
      "ぬ" -> String.replace_suffix(word, "ぬ", "ね")
      "く" -> String.replace_suffix(word, "く", "け")
      "ぐ" -> String.replace_suffix(word, "ぐ", "げ")
      "す" -> String.replace_suffix(word, "す", "せ")
      _ -> word
    end
  end

  defp godan_passive_form(word) do
    case String.last(word) do
      "う" -> String.replace_suffix(word, "う", "わ") <> "れる"
      "つ" -> String.replace_suffix(word, "つ", "た") <> "れる"
      "る" -> String.replace_suffix(word, "る", "ら") <> "れる"
      "む" -> String.replace_suffix(word, "む", "ま") <> "れる"
      "ぶ" -> String.replace_suffix(word, "ぶ", "ば") <> "れる"
      "ぬ" -> String.replace_suffix(word, "ぬ", "な") <> "れる"
      "く" -> String.replace_suffix(word, "く", "か") <> "れる"
      "ぐ" -> String.replace_suffix(word, "ぐ", "が") <> "れる"
      "す" -> String.replace_suffix(word, "す", "さ") <> "れる"
      _ -> word <> "れる"
    end
  end

  defp godan_causative_form(word) do
    case String.last(word) do
      "う" -> String.replace_suffix(word, "う", "わ") <> "せる"
      "つ" -> String.replace_suffix(word, "つ", "た") <> "せる"
      "る" -> String.replace_suffix(word, "る", "ら") <> "せる"
      "む" -> String.replace_suffix(word, "む", "ま") <> "せる"
      "ぶ" -> String.replace_suffix(word, "ぶ", "ば") <> "せる"
      "ぬ" -> String.replace_suffix(word, "ぬ", "な") <> "せる"
      "く" -> String.replace_suffix(word, "く", "か") <> "せる"
      "ぐ" -> String.replace_suffix(word, "ぐ", "が") <> "せる"
      "す" -> String.replace_suffix(word, "す", "さ") <> "せる"
      _ -> word <> "せる"
    end
  end

  # Ichidan verb conjugations (simpler - just change the ending)
  defp conjugate_ichidan_verb(word, "te-form"), do: String.replace_suffix(word, "る", "て")
  defp conjugate_ichidan_verb(word, "ta-form"), do: String.replace_suffix(word, "る", "た")
  defp conjugate_ichidan_verb(word, "nai-form"), do: String.replace_suffix(word, "る", "ない")
  defp conjugate_ichidan_verb(word, "masu-form"), do: String.replace_suffix(word, "る", "ます")
  defp conjugate_ichidan_verb(word, "potential"), do: String.replace_suffix(word, "る", "られる")
  defp conjugate_ichidan_verb(word, "conditional"), do: String.replace_suffix(word, "る", "れば")
  defp conjugate_ichidan_verb(word, "volitional"), do: String.replace_suffix(word, "る", "よう")
  defp conjugate_ichidan_verb(word, "imperative"), do: String.replace_suffix(word, "る", "ろ")
  defp conjugate_ichidan_verb(word, "passive"), do: String.replace_suffix(word, "る", "られる")
  defp conjugate_ichidan_verb(word, "causative"), do: String.replace_suffix(word, "る", "させる")
  defp conjugate_ichidan_verb(word, _), do: word

  # I-adjective conjugations
  # Form names match grammar_forms table (scoped by word_type)
  defp conjugate_i_adjective(word, "adverbial"), do: String.replace_suffix(word, "い", "く")
  defp conjugate_i_adjective(word, "past"), do: String.replace_suffix(word, "い", "かった")
  defp conjugate_i_adjective(word, "negative"), do: String.replace_suffix(word, "い", "くない")

  defp conjugate_i_adjective(word, "negative-past"),
    do: String.replace_suffix(word, "い", "くなかった")

  defp conjugate_i_adjective(word, "te-form"), do: String.replace_suffix(word, "い", "くて")
  # Legacy form names (for backward compatibility)
  defp conjugate_i_adjective(word, "past-i"), do: String.replace_suffix(word, "い", "かった")
  defp conjugate_i_adjective(word, "negative-i"), do: String.replace_suffix(word, "い", "くない")

  defp conjugate_i_adjective(word, "negative-past-i"),
    do: String.replace_suffix(word, "い", "くなかった")

  defp conjugate_i_adjective(word, "te-form-adj"), do: String.replace_suffix(word, "い", "くて")
  defp conjugate_i_adjective(word, _), do: word

  # Na-adjective conjugations
  # Form names match grammar_forms table (scoped by word_type)
  defp conjugate_na_adjective(word, "adverbial"), do: word <> "に"
  defp conjugate_na_adjective(word, "past"), do: word <> "だった"
  defp conjugate_na_adjective(word, "negative"), do: word <> "ではない"
  defp conjugate_na_adjective(word, "negative-past"), do: word <> "ではなかった"
  defp conjugate_na_adjective(word, "te-form"), do: word <> "で"
  # Legacy form names (for backward compatibility)
  defp conjugate_na_adjective(word, "past-na"), do: word <> "だった"
  defp conjugate_na_adjective(word, "negative-na"), do: word <> "ではない"
  defp conjugate_na_adjective(word, "negative-past-na"), do: word <> "ではなかった"
  defp conjugate_na_adjective(word, "te-form-adj"), do: word <> "で"
  defp conjugate_na_adjective(word, _), do: word

  @impl true
  def handle_async(:extract_grammar_pattern, {:ok, {:ok, data}}, socket) do
    steps = data["steps"] || []
    examples = data["examples"] || []

    if steps == [] do
      {:noreply,
       socket
       |> assign(:extracted_grammar_pattern_steps, nil)
       |> assign(:grammar_pattern_example, nil)
       |> assign(:grammar_pattern_examples, nil)
       |> assign(:image_extract_loading, false)
       |> put_flash(
         :error,
         gettext("No grammar pattern steps could be extracted from the image.")
       )}
    else
      {:noreply,
       socket
       |> assign(:extracted_grammar_pattern_steps, steps)
       |> assign(:grammar_pattern_example, List.first(examples, ""))
       |> assign(:grammar_pattern_examples, examples)
       |> assign(:image_extract_loading, false)}
    end
  end

  @impl true
  def handle_async(:extract_grammar_pattern, {:ok, {:error, msg}}, socket) do
    {:noreply,
     socket
     |> assign(:image_extract_loading, false)
     |> assign(:error, msg)
     |> put_flash(:error, gettext("Extraction failed: %{message}", message: msg))}
  end

  @impl true
  def handle_async(:extract_grammar_pattern, {:exit, reason}, socket) do
    {:noreply,
     socket
     |> assign(:image_extract_loading, false)
     |> assign(:error, inspect(reason))
     |> put_flash(:error, gettext("Extraction process crashed."))}
  end

  @impl true
  def handle_async(:extract_writing_fill_in, {:ok, {:ok, data}}, socket) do
    steps = data["steps"] || []
    examples = data["examples"] || []

    if steps == [] do
      {:noreply,
       socket
       |> assign(:extracted_writing_fill_in_steps, nil)
       |> assign(:writing_fill_in_examples, nil)
       |> assign(:writing_fill_in_image_loading, false)
       |> put_flash(
         :error,
         gettext("No writing fill-in steps could be extracted from the image.")
       )}
    else
      {:noreply,
       socket
       |> assign(:extracted_writing_fill_in_steps, steps)
       |> assign(:writing_fill_in_examples, examples)
       |> assign(:writing_fill_in_image_loading, false)}
    end
  end

  @impl true
  def handle_async(:extract_writing_fill_in, {:ok, {:error, msg}}, socket) do
    {:noreply,
     socket
     |> assign(:writing_fill_in_image_loading, false)
     |> assign(:error, msg)
     |> put_flash(:error, gettext("Extraction failed: %{message}", message: msg))}
  end

  @impl true
  def handle_async(:extract_writing_fill_in, {:exit, reason}, socket) do
    {:noreply,
     socket
     |> assign(:writing_fill_in_image_loading, false)
     |> assign(:error, inspect(reason))
     |> put_flash(:error, gettext("Extraction process crashed."))}
  end

  @impl true
  def handle_async(:extract_grammar_make_question_answer, {:ok, {:ok, data}}, socket) do
    steps = data["steps"] || []
    examples = data["examples"] || if(data["example"], do: [data["example"]], else: [])

    if steps == [] do
      {:noreply,
       socket
       |> assign(:extracted_grammar_make_question_answer_steps, nil)
       |> assign(:make_question_answer_examples, nil)
       |> assign(:make_question_answer_image_loading, false)
       |> put_flash(
         :error,
         gettext("No make question/answer steps could be extracted from the image.")
       )}
    else
      {:noreply,
       socket
       |> assign(:extracted_grammar_make_question_answer_steps, steps)
       |> assign(:make_question_answer_examples, examples)
       |> assign(:make_question_answer_image_loading, false)}
    end
  end

  @impl true
  def handle_async(:extract_grammar_make_question_answer, {:ok, {:error, msg}}, socket) do
    {:noreply,
     socket
     |> assign(:make_question_answer_image_loading, false)
     |> assign(:error, msg)
     |> put_flash(:error, gettext("Extraction failed: %{message}", message: msg))}
  end

  @impl true
  def handle_async(:extract_grammar_make_question_answer, {:exit, reason}, socket) do
    {:noreply,
     socket
     |> assign(:make_question_answer_image_loading, false)
     |> assign(:error, inspect(reason))
     |> put_flash(:error, gettext("Extraction process crashed."))}
  end

  @impl true
  def handle_async(:extract_image_sentence_inputs, {:ok, {:ok, data}}, socket) do
    sub_questions = data.sub_questions || []

    if sub_questions == [] do
      {:noreply,
       socket
       |> assign(:extracted_image_sentence_input, nil)
       |> assign(:image_sentence_inputs_image_path, nil)
       |> assign(:image_sentence_inputs_loading, false)
       |> put_flash(
         :error,
         gettext("No sentence input exercise could be extracted from the image.")
       )}
    else
      extracted = %{
        example: data.example || "",
        sub_questions: sub_questions,
        image_path: socket.assigns.image_sentence_inputs_image_path
      }

      {:noreply,
       socket
       |> assign(:extracted_image_sentence_input, extracted)
       |> assign(:image_sentence_inputs_loading, false)}
    end
  end

  @impl true
  def handle_async(:extract_image_sentence_inputs, {:ok, {:error, msg}}, socket) do
    {:noreply,
     socket
     |> assign(:image_sentence_inputs_loading, false)
     |> assign(:image_sentence_inputs_image_path, nil)
     |> assign(:error, msg)
     |> put_flash(:error, gettext("Extraction failed: %{message}", message: msg))}
  end

  @impl true
  def handle_async(:extract_image_sentence_inputs, {:exit, reason}, socket) do
    {:noreply,
     socket
     |> assign(:image_sentence_inputs_loading, false)
     |> assign(:error, inspect(reason))
     |> put_flash(:error, gettext("Extraction process crashed."))}
  end

  @impl true
  def handle_info(:clear_flash, socket) do
    {:noreply, clear_flash(socket)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="max-w-4xl mx-auto px-4 py-8 pb-24">
        <%!-- Toolbar --%>
        <StepBuilderComponents.step_builder_toolbar
          test={@test}
          step_count={@step_count}
        />

        <%!-- Test Summary --%>
        <StepBuilderComponents.test_summary_card
          test={@test}
          step_count={@step_count}
        />

        <%= if @test.setup_state in ["ready", "published"] do %>
          <div class="alert alert-warning mb-6">
            <.icon name="hero-exclamation-triangle" class="w-6 h-6" />
            <span>
              {gettext(
                "This test is %{state}. Saving changes here will reset all existing student attempts so they take the updated version.",
                state: @test.setup_state
              )}
            </span>
          </div>
        <% end %>

        <%!-- Step Builder --%>
        <div class="bg-base-100 rounded-2xl border border-base-200 p-6">
          <div class="flex items-center justify-between mb-6">
            <h2 class="text-lg font-semibold text-base-content">{gettext("Test Steps")}</h2>
            <%= if @step_count > 0 do %>
              <button
                type="button"
                phx-click="open_step_selector"
                class="btn btn-primary btn-sm gap-2"
              >
                <.icon name="hero-plus" class="w-4 h-4" /> {gettext("Add Step")}
              </button>
            <% end %>
          </div>

          <%!-- Steps List --%>
          <StepBuilderComponents.step_builder_container
            steps={@steps}
            test={@test}
          />
        </div>

        <%!-- Floating Action Button (visible when steps exist) --%>
        <%= if @step_count > 0 do %>
          <StepBuilderComponents.add_step_fab />
        <% end %>
      </div>

      <%!-- Step Selector Modal --%>
      <%= if @show_step_selector do %>
        <div class="fixed inset-0 bg-black/50 flex items-center justify-center z-50 p-4">
          <div class="bg-base-100 rounded-2xl shadow-xl max-w-2xl w-full max-h-[90vh] overflow-y-auto">
            <div class="p-6 border-b border-base-200">
              <div class="flex items-center justify-between">
                <h3 class="text-xl font-bold text-base-content">{gettext("Add Step")}</h3>
                <button
                  type="button"
                  phx-click="close_step_selector"
                  class="p-2 text-secondary hover:text-base-content hover:bg-base-200 rounded-lg transition-colors"
                >
                  <.icon name="hero-x-mark" class="w-5 h-5" />
                </button>
              </div>
              <p class="text-secondary mt-1">
                {gettext("Choose the type of question you want to add.")}
              </p>
            </div>

            <div class="p-6">
              <StepBuilderComponents.step_type_selector on_select="select_step_type" />
            </div>
          </div>
        </div>
      <% end %>

      <%!-- Step Form Modal --%>
      <%= if @show_step_form do %>
        <div class="fixed inset-0 bg-black/50 flex items-center justify-center z-50 p-4">
          <div class="bg-base-100 rounded-2xl shadow-xl max-w-2xl w-full max-h-[90vh] overflow-y-auto">
            <div class="p-6 border-b border-base-200">
              <div class="flex items-center justify-between">
                <h3 class="text-xl font-bold text-base-content">
                  <%= if @editing_step do %>
                    {gettext("Edit Step")}
                  <% else %>
                    {gettext("New %{type} Step", type: format_question_type(@step_type))}
                  <% end %>
                </h3>
                <button
                  type="button"
                  phx-click="close_step_form"
                  class="p-2 text-secondary hover:text-base-content hover:bg-base-200 rounded-lg transition-colors"
                >
                  <.icon name="hero-x-mark" class="w-5 h-5" />
                </button>
              </div>
            </div>

            <div class="p-6 space-y-6">
              <%= if @step_type == :grammar_pattern && is_nil(@editing_step) && is_nil(@extracted_grammar_pattern_steps) do %>
                <div>
                  <label class="block text-sm font-medium text-base-content mb-2">
                    {gettext("Extract from Image")}
                  </label>
                  <form
                    id="grammar-pattern-image-form"
                    phx-change="validate_grammar_pattern_image"
                    phx-submit="extract_grammar_pattern_image"
                    class="space-y-3"
                  >
                    <div
                      class="border-2 border-dashed border-base-300 rounded-xl p-6 text-center hover:border-primary/50 transition-colors cursor-pointer"
                      phx-drop-target={@uploads.test_step_image.ref}
                    >
                      <.live_file_input upload={@uploads.test_step_image} class="hidden" />
                      <div phx-click={JS.dispatch("click", to: "##{@uploads.test_step_image.ref}")}>
                        <.icon name="hero-photo" class="w-8 h-8 mx-auto text-base-300 mb-2" />
                        <p class="text-sm text-base-content font-medium">
                          {gettext("Click or drag an image here")}
                        </p>
                        <p class="text-xs text-secondary mt-1">
                          {gettext("JPG, PNG, WebP up to 5MB")}
                        </p>
                      </div>
                    </div>

                    <%= for entry <- @uploads.test_step_image.entries do %>
                      <div class="flex items-center gap-3 p-2 bg-base-200 rounded-lg">
                        <.icon name="hero-document" class="w-4 h-4 text-primary" />
                        <span class="text-sm flex-1 truncate">{entry.client_name}</span>
                        <button
                          type="button"
                          phx-click="cancel_test_step_image_upload"
                          phx-value-ref={entry.ref}
                          class="text-secondary hover:text-error"
                        >
                          <.icon name="hero-x-mark" class="w-4 h-4" />
                        </button>
                      </div>

                      <%= for err <- upload_errors(@uploads.test_step_image, entry) do %>
                        <p class="text-error text-xs">{error_to_string(err)}</p>
                      <% end %>
                    <% end %>

                    <div class="flex justify-end">
                      <button
                        type="submit"
                        class="btn btn-accent btn-sm"
                        disabled={@uploads.test_step_image.entries == []}
                      >
                        <.icon name="hero-sparkles" class="w-4 h-4 mr-1" />
                        {gettext("Extract Steps")}
                      </button>
                    </div>
                  </form>
                </div>
              <% end %>

              <%= if @step_type == :writing_fill_in && is_nil(@editing_step) && is_nil(@extracted_writing_fill_in_steps) do %>
                <div>
                  <label class="block text-sm font-medium text-base-content mb-2">
                    {gettext("Extract from Image")}
                  </label>
                  <form
                    id="writing-fill-in-image-form"
                    phx-change="validate_writing_fill_in_image"
                    phx-submit="extract_writing_fill_in_image"
                    class="space-y-3"
                  >
                    <div
                      class="border-2 border-dashed border-base-300 rounded-xl p-6 text-center hover:border-primary/50 transition-colors cursor-pointer"
                      phx-drop-target={@uploads.test_step_image.ref}
                    >
                      <.live_file_input upload={@uploads.test_step_image} class="hidden" />
                      <div phx-click={JS.dispatch("click", to: "##{@uploads.test_step_image.ref}")}>
                        <.icon name="hero-photo" class="w-8 h-8 mx-auto text-base-300 mb-2" />
                        <p class="text-sm text-base-content font-medium">
                          {gettext("Click or drag an image here")}
                        </p>
                        <p class="text-xs text-secondary mt-1">
                          {gettext("JPG, PNG, WebP up to 5MB")}
                        </p>
                      </div>
                    </div>

                    <%= for entry <- @uploads.test_step_image.entries do %>
                      <div class="flex items-center gap-3 p-2 bg-base-200 rounded-lg">
                        <.icon name="hero-document" class="w-4 h-4 text-primary" />
                        <span class="text-sm flex-1 truncate">{entry.client_name}</span>
                        <button
                          type="button"
                          phx-click="cancel_test_step_image_upload"
                          phx-value-ref={entry.ref}
                          class="text-secondary hover:text-error"
                        >
                          <.icon name="hero-x-mark" class="w-4 h-4" />
                        </button>
                      </div>

                      <%= for err <- upload_errors(@uploads.test_step_image, entry) do %>
                        <p class="text-error text-xs">{error_to_string(err)}</p>
                      <% end %>
                    <% end %>

                    <div class="flex justify-end">
                      <button
                        type="submit"
                        class="btn btn-accent btn-sm"
                        disabled={@uploads.test_step_image.entries == []}
                      >
                        <.icon name="hero-sparkles" class="w-4 h-4 mr-1" />
                        {gettext("Extract Steps")}
                      </button>
                    </div>
                  </form>
                </div>
              <% end %>

              <%= if @step_type == :grammar_make_question_answer && is_nil(@editing_step) && is_nil(@extracted_grammar_make_question_answer_steps) do %>
                <div>
                  <.ai_context_panel
                    lessons={@ai_context_lessons}
                    grammar_lessons={@ai_context_grammar_lessons}
                    selected_lesson_ids={@selected_ai_context_lesson_ids}
                    selected_grammar_ids={@selected_ai_context_grammar_ids}
                  />

                  <label class="block text-sm font-medium text-base-content mb-2">
                    {gettext("Extract from Image")}
                  </label>
                  <form
                    id="make-question-answer-image-form"
                    phx-change="validate_make_question_answer_image"
                    phx-submit="extract_make_question_answer_image"
                    class="space-y-3"
                  >
                    <div
                      class="border-2 border-dashed border-base-300 rounded-xl p-6 text-center hover:border-primary/50 transition-colors cursor-pointer"
                      phx-drop-target={@uploads.test_step_image.ref}
                    >
                      <.live_file_input upload={@uploads.test_step_image} class="hidden" />
                      <div phx-click={JS.dispatch("click", to: "##{@uploads.test_step_image.ref}")}>
                        <.icon name="hero-photo" class="w-8 h-8 mx-auto text-base-300 mb-2" />
                        <p class="text-sm text-base-content font-medium">
                          {gettext("Click or drag an image here")}
                        </p>
                        <p class="text-xs text-secondary mt-1">
                          {gettext("JPG, PNG, WebP up to 5MB")}
                        </p>
                      </div>
                    </div>

                    <%= for entry <- @uploads.test_step_image.entries do %>
                      <div class="flex items-center gap-3 p-2 bg-base-200 rounded-lg">
                        <.icon name="hero-document" class="w-4 h-4 text-primary" />
                        <span class="text-sm flex-1 truncate">{entry.client_name}</span>
                        <button
                          type="button"
                          phx-click="cancel_test_step_image_upload"
                          phx-value-ref={entry.ref}
                          class="text-secondary hover:text-error"
                        >
                          <.icon name="hero-x-mark" class="w-4 h-4" />
                        </button>
                      </div>

                      <%= for err <- upload_errors(@uploads.test_step_image, entry) do %>
                        <p class="text-error text-xs">{error_to_string(err)}</p>
                      <% end %>
                    <% end %>

                    <div class="flex justify-end">
                      <button
                        type="submit"
                        class="btn btn-accent btn-sm"
                        disabled={@uploads.test_step_image.entries == []}
                      >
                        <.icon name="hero-sparkles" class="w-4 h-4 mr-1" />
                        {gettext("Extract Steps")}
                      </button>
                    </div>
                  </form>
                </div>
              <% end %>

              <%= if @step_type == :image_sentence_inputs && is_nil(@editing_step) && is_nil(@extracted_image_sentence_input) do %>
                <div class="space-y-4">
                  <.ai_context_panel
                    lessons={@ai_context_lessons}
                    grammar_lessons={@ai_context_grammar_lessons}
                    selected_lesson_ids={@selected_ai_context_lesson_ids}
                    selected_grammar_ids={@selected_ai_context_grammar_ids}
                  />

                  <div>
                    <div class="text-xs font-medium text-base-content mb-1">
                      {gettext("Worksheet style")}
                    </div>
                    <div class="flex gap-2">
                      <%= for {style, label} <- [{"pictures", gettext("Numbered pictures")}, {"cue_words", gettext("Cue words")}] do %>
                        <button
                          type="button"
                          phx-click="set_image_sentence_inputs_style"
                          phx-value-style={style}
                          class={[
                            "badge badge-lg cursor-pointer transition-colors",
                            @image_sentence_inputs_style == style && "badge-primary",
                            @image_sentence_inputs_style != style && "badge-outline"
                          ]}
                        >
                          {label}
                        </button>
                      <% end %>
                    </div>
                  </div>

                  <div>
                    <label class="block text-sm font-medium text-base-content mb-2">
                      {gettext("Extract from Image")}
                    </label>
                    <form
                      id="image-sentence-inputs-image-form"
                      phx-change="validate_image_sentence_inputs_image"
                      phx-submit="extract_image_sentence_inputs_image"
                      class="space-y-3"
                    >
                      <div
                        class="border-2 border-dashed border-base-300 rounded-xl p-6 text-center hover:border-primary/50 transition-colors cursor-pointer"
                        phx-drop-target={@uploads.test_step_image.ref}
                      >
                        <.live_file_input upload={@uploads.test_step_image} class="hidden" />
                        <div phx-click={JS.dispatch("click", to: "##{@uploads.test_step_image.ref}")}>
                          <.icon name="hero-photo" class="w-8 h-8 mx-auto text-base-300 mb-2" />
                          <p class="text-sm text-base-content font-medium">
                            {gettext("Click or drag an image here")}
                          </p>
                          <p class="text-xs text-secondary mt-1">
                            {gettext("JPG, PNG, WebP up to 5MB")}
                          </p>
                        </div>
                      </div>

                      <%= for entry <- @uploads.test_step_image.entries do %>
                        <div class="flex items-center gap-3 p-2 bg-base-200 rounded-lg">
                          <.icon name="hero-document" class="w-4 h-4 text-primary" />
                          <span class="text-sm flex-1 truncate">{entry.client_name}</span>
                          <button
                            type="button"
                            phx-click="cancel_test_step_image_upload"
                            phx-value-ref={entry.ref}
                            class="text-secondary hover:text-error"
                          >
                            <.icon name="hero-x-mark" class="w-4 h-4" />
                          </button>
                        </div>

                        <%= for err <- upload_errors(@uploads.test_step_image, entry) do %>
                          <p class="text-error text-xs">{error_to_string(err)}</p>
                        <% end %>
                      <% end %>

                      <div class="flex justify-end">
                        <button
                          type="submit"
                          class="btn btn-accent btn-sm"
                          disabled={@uploads.test_step_image.entries == []}
                        >
                          <.icon name="hero-sparkles" class="w-4 h-4 mr-1" />
                          {gettext("Extract Steps")}
                        </button>
                      </div>
                    </form>
                  </div>
                </div>
              <% end %>
              <%= if (@step_type != :grammar_pattern || is_nil(@extracted_grammar_pattern_steps)) && (@step_type != :writing_fill_in || is_nil(@extracted_writing_fill_in_steps)) && (@step_type != :grammar_make_question_answer || is_nil(@extracted_grammar_make_question_answer_steps)) && (@step_type != :image_sentence_inputs || is_nil(@extracted_image_sentence_input)) do %>
                <% editing_image_path =
                  @editing_step && get_in(@editing_step.question_data || %{}, ["image_path"]) %>
                <%= if @editing_step && @editing_step.question_type == :image_sentence_inputs &&
                        editing_image_path do %>
                  <div class="mb-4">
                    <img
                      src={editing_image_path}
                      alt=""
                      class="rounded-lg max-h-48 border border-base-200 object-contain"
                    />
                    <%= if example = get_in(@editing_step.question_data || %{}, ["example"]) do %>
                      <p class="text-sm text-secondary mt-2">{example}</p>
                    <% end %>
                  </div>
                <% end %>
                <.form
                  for={@step_form}
                  as={:step}
                  id="step-form"
                  phx-change="validate_step"
                  phx-submit={if @editing_step, do: "update_step", else: "save_step"}
                  class="space-y-6"
                >
                  <%!-- Hidden fields --%>
                  <% kanji_id = @selected_kanji && @selected_kanji.id %>
                  <% # For grammar steps, word_id comes from question_data - BUG 3 FIX
                  word_id =
                    if @selected_word && @selected_word.id do
                      @selected_word.id
                    else
                      get_in(@step_form[:question_data].value, ["selected_word"])
                    end %>
                  <% step_type_category =
                    cond do
                      @step_type in [
                        :sentence_validation,
                        :conjugation,
                        :conjugation_multichoice,
                        :word_order,
                        :grammar_pattern,
                        :grammar_make_question_answer
                      ] ->
                        "grammar"

                      @step_type == :listening ->
                        "listening"

                      true ->
                        "vocabulary"
                    end %>
                  <input type="hidden" name="step[question_type]" value={@step_type} />
                  <input type="hidden" name="step[step_type]" value={step_type_category} />
                  <input
                    type="hidden"
                    name="step[points]"
                    value={TestStep.default_points(@step_type)}
                  />
                  <input type="hidden" name="step[kanji_id]" value={kanji_id} />
                  <input type="hidden" name="step[word_id]" value={word_id} />

                  <%!-- Grammar Step Forms --%>
                  <%= if step_type_category == "grammar" do %>
                    <GrammarStepForm.grammar_step_form
                      step_form={@step_form}
                      step_type={@step_type}
                      step_changeset={@step_changeset}
                      grammar_forms={@grammar_forms}
                      word_classes={@word_classes}
                    />
                  <% else %>
                    <%= if step_type_category == "listening" do %>
                      <%!-- Listening Step Forms --%>

                      <%!-- Audio Upload --%>
                      <div>
                        <label class="block text-sm font-medium text-base-content mb-2">
                          {gettext("Audio File")}
                          <span class="text-error">*</span>
                        </label>
                        <div class="border-2 border-dashed border-base-300 rounded-xl p-6 text-center hover:border-primary/50 transition-colors">
                          <.live_file_input upload={@uploads.audio} class="hidden" />
                          <button
                            type="button"
                            phx-click={JS.dispatch("click", to: "##{@uploads.audio.ref}")}
                            class="btn btn-outline btn-sm"
                          >
                            <.icon name="hero-arrow-up-tray" class="w-4 h-4 mr-1" />
                            {gettext("Upload Audio")}
                          </button>
                          <p class="text-xs text-secondary mt-2">
                            {gettext("MP3 or WAV, max 10MB")}
                          </p>
                        </div>
                        <%= for entry <- @uploads.audio.entries do %>
                          <div class="mt-3 flex items-center justify-between bg-base-200 rounded-lg p-3">
                            <div class="flex items-center gap-2 min-w-0">
                              <.icon name="hero-speaker-wave" class="w-5 h-5 text-primary shrink-0" />
                              <span class="text-sm truncate">{entry.client_name}</span>
                              <span class="text-xs text-secondary">
                                {entry.progress}%
                              </span>
                            </div>
                            <button
                              type="button"
                              phx-click="cancel_audio_upload"
                              phx-value-ref={entry.ref}
                              class="p-1 text-secondary hover:text-error rounded transition-colors shrink-0"
                            >
                              <.icon name="hero-x-mark" class="w-4 h-4" />
                            </button>
                          </div>
                          <%= for err <- upload_errors(@uploads.audio, entry) do %>
                            <p class="text-error text-xs mt-1">{error_to_string(err)}</p>
                          <% end %>
                        <% end %>
                        <%= if @editing_step && @editing_step.question_data["audio_path"] do %>
                          <div class="mt-3 flex items-center gap-2 bg-base-200 rounded-lg p-3">
                            <.icon name="hero-speaker-wave" class="w-5 h-5 text-primary" />
                            <span class="text-sm">{gettext("Existing audio file")}</span>
                            <audio controls class="h-8 ml-auto">
                              <source src={@editing_step.question_data["audio_path"]} />
                            </audio>
                          </div>
                        <% end %>
                      </div>

                      <%!-- Question --%>
                      <div>
                        <label class="block text-sm font-medium text-base-content mb-2">
                          {gettext("Question")}
                          <span class="text-error">*</span>
                        </label>
                        <.input
                          field={@step_form[:question]}
                          type="textarea"
                          rows="3"
                          placeholder={gettext("Enter your question...")}
                        />
                      </div>

                      <%!-- Correct Answer --%>
                      <div>
                        <label class="block text-sm font-medium text-base-content mb-2">
                          {gettext("Correct Answer")}
                          <span class="text-error">*</span>
                        </label>
                        <.input
                          field={@step_form[:correct_answer]}
                          type="text"
                          placeholder={gettext("Enter the correct answer...")}
                        />
                      </div>

                      <%!-- Incorrect Answers --%>
                      <div>
                        <label class="block text-sm font-medium text-base-content mb-2">
                          {gettext("Incorrect Answers")}
                          <span class="text-xs text-secondary ml-2">
                            ({gettext("1-7 options required")})
                          </span>
                        </label>
                        <textarea
                          name="step[options]"
                          rows="4"
                          class="textarea textarea-bordered w-full"
                          placeholder={gettext("Enter one wrong answer per line...")}
                        ><%= format_options_for_submission(@step_form[:options].value) %></textarea>
                      </div>
                    <% else %>
                      <%!-- Vocabulary Step Forms --%>
                      <%= if @step_type == :writing_fill_in do %>
                        <WritingFillInStepForm.writing_fill_in_form
                          step_form={@step_form}
                          step_changeset={@step_changeset}
                        />
                      <% else %>
                        <%!-- Question --%>
                        <div>
                          <label class="block text-sm font-medium text-base-content mb-2">
                            {gettext("Question")}
                          </label>
                          <.input
                            field={@step_form[:question]}
                            type="textarea"
                            rows="3"
                            placeholder={gettext("Enter your question...")}
                          />
                        </div>

                        <%!-- Kanji Search (for writing type) --%>
                        <%= if @step_type == :writing do %>
                          <div>
                            <label class="block text-sm font-medium text-base-content mb-2">
                              {gettext("Select Kanji")}
                            </label>
                            <input
                              type="text"
                              phx-keyup="search_kanji"
                              phx-debounce="300"
                              class="input input-bordered w-full"
                              placeholder={gettext("Type kanji character, meaning, or reading...")}
                              value={@kanji_search_query}
                            />
                            <%= if length(@available_kanji) > 0 do %>
                              <div class="mt-2 bg-base-200 rounded-lg p-2 max-h-40 overflow-y-auto">
                                <%= for kanji <- @available_kanji do %>
                                  <% readings =
                                    if is_list(kanji.kanji_readings) and
                                         length(kanji.kanji_readings) > 0,
                                       do: Enum.map_join(kanji.kanji_readings, ", ", & &1.reading),
                                       else: "" %>
                                  <button
                                    type="button"
                                    phx-click="select_kanji"
                                    phx-value-kanji-id={kanji.id}
                                    class="w-full text-left p-2 hover:bg-base-300 rounded-lg transition-colors"
                                  >
                                    <div class="flex items-center justify-between">
                                      <span class="text-2xl font-medium">{kanji.character}</span>
                                      <div class="text-right">
                                        <div class="text-sm font-medium">
                                          {Enum.join(kanji.meanings, ", ")}
                                        </div>
                                        <div class="text-xs text-secondary">{readings}</div>
                                      </div>
                                    </div>
                                  </button>
                                <% end %>
                              </div>
                            <% end %>

                            <%!-- Selected Kanji Info & Preview --%>
                            <%= if @selected_kanji do %>
                              <div class="mt-4 bg-base-200 rounded-xl p-4">
                                <%!-- Kanji Info Header --%>
                                <div class="flex items-center justify-between mb-4">
                                  <div class="flex items-center gap-4">
                                    <span class="text-4xl font-bold text-base-content">
                                      {@selected_kanji.character}
                                    </span>
                                    <div>
                                      <p class="text-sm text-secondary">
                                        {Enum.join(@selected_kanji.meanings, ", ")}
                                      </p>
                                      <p class="text-xs text-secondary mt-1">
                                        {case @selected_kanji.stroke_data do
                                          %{"strokes" => s} when is_list(s) ->
                                            gettext("%{count} strokes", count: length(s))

                                          _ ->
                                            gettext("No stroke data")
                                        end} • N{@selected_kanji.jlpt_level}
                                      </p>
                                    </div>
                                  </div>
                                  <%= if @show_kanji_preview do %>
                                    <span class="badge badge-success badge-sm">
                                      {gettext("Ready for writing")}
                                    </span>
                                  <% else %>
                                    <span class="badge badge-error badge-sm">
                                      {gettext("No stroke data")}
                                    </span>
                                  <% end %>
                                </div>

                                <%!-- Stroke Animation Preview --%>
                                <%= if @show_kanji_preview do %>
                                  <div class="border-t border-base-300 pt-4">
                                    <p class="text-sm font-medium text-base-content mb-3">
                                      {gettext("Stroke Order Preview")}
                                    </p>
                                    <.live_component
                                      module={MedoruWeb.StrokeAnimator}
                                      id="kanji-writing-preview"
                                      stroke_data={@selected_kanji.stroke_data}
                                    />
                                  </div>
                                <% else %>
                                  <div class="bg-error/10 border border-error/30 rounded-lg p-4 text-center">
                                    <.icon
                                      name="hero-exclamation-triangle"
                                      class="w-6 h-6 text-error mb-2"
                                    />
                                    <p class="text-sm text-error">
                                      {gettext(
                                        "This kanji doesn't have stroke data. Writing validation will not work for this step."
                                      )}
                                    </p>
                                  </div>
                                <% end %>
                              </div>
                            <% end %>
                          </div>
                        <% end %>

                        <%= if @step_type in [:multichoice, :picture_multichoice, :fill] or
                            not is_nil(@meaning_step_type) do %>
                          <div>
                            <label class="block text-sm font-medium text-base-content mb-2">
                              <%= if @step_type == :picture_multichoice do %>
                                {gettext("Link to Word (required for picture questions)")}
                              <% else %>
                                {gettext("Link to Word (optional)")}
                              <% end %>
                              <%= case @search_type do %>
                                <% :reading -> %>
                                  <span class="text-xs text-info ml-2">
                                    {gettext("Reading search detected")}
                                  </span>
                                <% :meaning -> %>
                                  <span class="text-xs text-success ml-2">
                                    {gettext("Meaning search detected")}
                                  </span>
                                <% _ -> %>
                              <% end %>
                            </label>
                            <input
                              type="text"
                              phx-keyup="search_words"
                              phx-debounce="300"
                              class="input input-bordered w-full"
                              placeholder={gettext("Type to search words...")}
                              value={@word_search_query}
                            />
                            <%= if length(@available_words) > 0 do %>
                              <div class="mt-2 bg-base-200 rounded-lg p-2 max-h-40 overflow-y-auto">
                                <%= for word <- @available_words do %>
                                  <button
                                    type="button"
                                    phx-click="select_word"
                                    phx-value-word-id={word.id}
                                    class="w-full text-left p-2 hover:bg-base-300 rounded-lg transition-colors"
                                  >
                                    <div class="flex items-center justify-between">
                                      <span class="font-medium">{word.text}</span>
                                      <span class="text-sm text-secondary">
                                        {Content.get_localized_meaning(word, @locale)}
                                      </span>
                                    </div>
                                  </button>
                                <% end %>
                              </div>
                            <% end %>

                            <%!-- Meaning segment picker for meaning_to_word / meaning_to_text --%>
                            <%= if not is_nil(@meaning_step_type) and not is_nil(@selected_word) do %>
                              <div class="mt-4 bg-base-200 rounded-lg p-4">
                                <p class="text-sm font-medium text-base-content mb-1">
                                  {gettext("Meaning segments shown to students")}
                                </p>
                                <p class="text-xs text-secondary mb-3">
                                  {gettext("The question will show only the selected segments.")}
                                </p>
                                <div class="space-y-2">
                                  <%= for {segment, idx} <-
                                      Enum.with_index(MeaningSegments.split(@selected_word.meaning)) do %>
                                    <label class="flex items-center gap-2 cursor-pointer">
                                      <input
                                        type="checkbox"
                                        phx-click="toggle_meaning_segment"
                                        phx-value-index={idx}
                                        checked={idx in (@meaning_indices || [])}
                                        class="checkbox checkbox-sm checkbox-primary"
                                      />
                                      <span class="text-sm">
                                        <span class="text-secondary">{idx + 1}.</span> {segment}
                                      </span>
                                    </label>
                                  <% end %>
                                </div>
                              </div>
                            <% end %>

                            <%!-- Selected Word Info for Fill Type --%>
                            <%= if @step_type == :fill and @selected_word do %>
                              <div class="mt-4 bg-base-200 rounded-lg p-4">
                                <div class="flex items-center gap-4 mb-4">
                                  <span class="text-2xl font-bold">{@selected_word.text}</span>
                                  <div>
                                    <p class="text-sm text-secondary">{@selected_word.reading}</p>
                                    <p class="text-sm font-medium">
                                      {Content.get_localized_meaning(@selected_word, @locale)}
                                    </p>
                                  </div>
                                </div>

                                <%!-- Include Reading Checkbox --%>
                                <div class="flex items-center gap-3 mb-4 p-3 bg-base-100 rounded-lg">
                                  <label class="flex items-center gap-2 cursor-pointer">
                                    <input
                                      type="checkbox"
                                      name="step[include_reading]"
                                      phx-click="toggle_include_reading"
                                      checked={@include_reading}
                                      class="checkbox checkbox-sm checkbox-primary"
                                    />
                                    <span class="text-sm font-medium">
                                      {gettext("Also require reading in hiragana")}
                                    </span>
                                  </label>
                                  <span class="text-xs text-secondary">
                                    <%= if @include_reading do %>
                                      ({gettext("3 points total: 2 for meaning + 1 for reading")})
                                    <% else %>
                                      ({gettext("2 points for meaning only")})
                                    <% end %>
                                  </span>
                                </div>

                                <%!-- Default vs Custom Meaning Toggle --%>
                                <div class="flex items-center gap-3 mb-4">
                                  <label class="flex items-center gap-2 cursor-pointer">
                                    <input
                                      type="checkbox"
                                      phx-click="toggle_default_meaning"
                                      checked={@use_default_meaning}
                                      class="checkbox checkbox-sm checkbox-primary"
                                    />
                                    <span class="text-sm">
                                      {gettext("Use default meaning as answer")}
                                    </span>
                                  </label>
                                </div>

                                <%!-- Custom Meaning Input --%>
                                <%= if not @use_default_meaning do %>
                                  <div class="mb-4">
                                    <label class="block text-sm font-medium text-base-content mb-2">
                                      {gettext("Custom Meaning Answer")}
                                    </label>
                                    <input
                                      type="text"
                                      name="step[custom_meaning]"
                                      value={@custom_meaning}
                                      phx-keyup="update_custom_meaning"
                                      class="input input-bordered w-full"
                                      placeholder={gettext("Enter custom meaning...")}
                                    />
                                    <p class="text-xs text-secondary mt-1">
                                      {gettext("Students must match this exactly (case-insensitive)")}
                                    </p>
                                  </div>
                                <% end %>

                                <%!-- Reading Answer (Hiragana) - Only show if include_reading is checked --%>
                                <%= if @include_reading do %>
                                  <div>
                                    <label class="block text-sm font-medium text-base-content mb-2">
                                      {gettext("Reading Answer (Hiragana)")}
                                      <span class="text-xs text-secondary ml-1">
                                        - {gettext("students must also enter this")}
                                      </span>
                                    </label>
                                    <input
                                      type="text"
                                      name="step[reading_answer]"
                                      value={@reading_answer || @selected_word.reading}
                                      phx-keyup="update_reading_answer"
                                      class="input input-bordered w-full"
                                      placeholder={gettext("Enter hiragana reading (e.g., あおい)...")}
                                    />
                                    <p class="text-xs text-secondary mt-1">
                                      {gettext(
                                        "Default from word database. Edit if you want a different reading accepted."
                                      )}
                                    </p>
                                  </div>
                                <% end %>
                              </div>
                            <% end %>
                          </div>
                        <% end %>

                        <%!-- Correct Answer --%>
                        <div>
                          <label class="block text-sm font-medium text-base-content mb-2">
                            {gettext("Correct Answer")}
                          </label>
                          <.input
                            field={@step_form[:correct_answer]}
                            type="text"
                            placeholder={gettext("Enter the correct answer...")}
                            phx-keyup="update_correct_answer"
                            phx-debounce="3000"
                          />
                          <p class="text-xs text-secondary mt-1">
                            {gettext(
                              "Changes will update the correct option after 3 seconds of inactivity."
                            )}
                          </p>
                        </div>

                        <%!-- Options for multichoice types --%>
                        <%= if @step_type in [:multichoice, :picture_multichoice, :conjugation_multichoice] do %>
                          <div>
                            <label class="block text-sm font-medium text-base-content mb-2">
                              <%= if @step_type == :picture_multichoice do %>
                                {gettext("Answer Options (must be words with images)")}
                              <% else %>
                                {gettext("Answer Options")}
                              <% end %>
                              <span class="text-xs text-secondary ml-2">
                                ({gettext("4-8 options required")})
                              </span>
                            </label>

                            <% options = @step_form[:options].value || [] %>
                            <% question_data = @step_form[:question_data].value || %{} %>
                            <% correct =
                              if @step_type == :conjugation_multichoice do
                                question_data["generated_answer"] || @step_form[:correct_answer].value
                              else
                                @step_form[:correct_answer].value
                              end %>
                            <% correct_trimmed = if correct, do: String.trim(correct), else: "" %>

                            <%!-- Options as tags --%>
                            <div class="flex flex-wrap gap-2 mb-3 min-h-[40px] p-3 bg-base-200 rounded-lg">
                              <%!-- Correct answer tag (not removable) --%>
                              <%= if correct_trimmed != "" do %>
                                <div class="inline-flex items-center gap-2 px-3 py-1.5 bg-success/20 text-success border border-success/30 rounded-lg">
                                  <.icon name="hero-check-circle" class="w-4 h-4" />
                                  <span class="font-medium">{correct_trimmed}</span>
                                  <span class="text-xs opacity-70">({gettext("correct")})</span>
                                </div>
                              <% end %>

                              <%!-- Wrong answer tags (removable) --%>
                              <%= for {option, index} <- Enum.with_index(options) do %>
                                <% trimmed = if is_binary(option), do: String.trim(option), else: "" %>
                                <% is_correct = correct_trimmed == trimmed %>
                                <%= if not is_correct and trimmed != "" do %>
                                  <div class="inline-flex items-center gap-2 px-3 py-1.5 bg-base-100 border border-base-300 rounded-lg group">
                                    <span>{trimmed}</span>
                                    <button
                                      type="button"
                                      phx-click="remove_option"
                                      phx-value-index={index}
                                      class="text-secondary hover:text-error transition-colors"
                                      title={gettext("Remove option")}
                                    >
                                      <.icon name="hero-x-mark" class="w-4 h-4" />
                                    </button>
                                  </div>
                                <% end %>
                              <% end %>

                              <%!-- Empty state --%>
                              <%= if length(options) < 4 do %>
                                <span class="text-sm text-secondary italic">
                                  {gettext("Add %{count} more option(s)", count: 4 - length(options))}
                                </span>
                              <% end %>
                            </div>

                            <%!-- Add new option input --%>
                            <%= if @step_type == :picture_multichoice do %>
                              <%!-- For picture_multichoice: search and select words with images --%>
                              <div>
                                <label class="block text-xs font-medium text-secondary mb-1">
                                  {gettext("Search for a word with image to add as option")}
                                </label>
                                <input
                                  type="text"
                                  phx-keyup="search_option_words"
                                  phx-debounce="300"
                                  class="input input-bordered w-full"
                                  placeholder={gettext("Type to search words with images...")}
                                  value={@option_word_search_query}
                                />
                                <%= if length(@available_option_words) > 0 do %>
                                  <div class="mt-2 bg-base-200 rounded-lg p-2 max-h-40 overflow-y-auto">
                                    <%= for word <- @available_option_words do %>
                                      <button
                                        type="button"
                                        phx-click="select_option_word"
                                        phx-value-word-id={word.id}
                                        class="w-full text-left p-2 hover:bg-base-300 rounded-lg transition-colors flex items-center gap-3"
                                      >
                                        <%= if word.image_path do %>
                                          <img
                                            src={word.image_path}
                                            alt={word.text}
                                            class="w-10 h-10 object-cover rounded"
                                          />
                                        <% end %>
                                        <div>
                                          <span class="font-medium">{word.text}</span>
                                          <span class="text-sm text-secondary ml-2">
                                            {Content.get_localized_meaning(word, @locale)}
                                          </span>
                                        </div>
                                      </button>
                                    <% end %>
                                  </div>
                                <% end %>
                              </div>
                            <% else %>
                              <%!-- For regular multichoice: type text --%>
                              <div class="flex gap-2">
                                <input
                                  type="text"
                                  id="new-option-input"
                                  value={@new_option_text}
                                  phx-keyup="update_new_option"
                                  phx-hook="OptionInput"
                                  class="input input-bordered flex-1"
                                  placeholder={gettext("Type a wrong answer and press Enter...")}
                                />
                                <button
                                  type="button"
                                  phx-click="add_option"
                                  disabled={String.trim(@new_option_text) == ""}
                                  class="btn btn-outline btn-sm"
                                >
                                  <.icon name="hero-plus" class="w-4 h-4" /> {gettext("Add")}
                                </button>
                              </div>
                            <% end %>

                            <%!-- Validation messages --%>
                            <%= if @step_changeset && @step_changeset.errors[:options] do %>
                              <p class="text-error text-sm mt-2">
                                {elem(@step_changeset.errors[:options], 0)}
                              </p>
                            <% end %>
                            <%= if @step_changeset && @step_changeset.errors[:correct_answer] do %>
                              <p class="text-error text-sm mt-2">
                                {elem(@step_changeset.errors[:correct_answer], 0)}
                              </p>
                            <% end %>

                            <%!-- Textarea for form submission ( visually hidden but functionally present) --%>
                            <% all_options =
                              if correct_trimmed != "",
                                do: [
                                  correct_trimmed
                                  | Enum.reject(options, &(String.trim(&1) == correct_trimmed))
                                ],
                                else: options %>
                            <textarea
                              name="step[options]"
                              class="sr-only"
                              aria-hidden="true"
                              readonly
                            >{format_options_for_submission(all_options)}</textarea>
                          </div>
                        <% end %>
                        <%!-- End of multichoice options --%>
                      <% end %>
                    <% end %>
                    <%!-- End of vocabulary branch --%>
                  <% end %>
                  <%!-- End of listening/vocabulary/grammar conditional --%>

                  <%!-- Hints --%>
                  <div>
                    <label class="block text-sm font-medium text-base-content mb-2">
                      {gettext("Hint (optional)")}
                    </label>
                    <.input
                      field={@step_form[:hints]}
                      type="text"
                      placeholder={gettext("Give students a hint...")}
                    />
                  </div>

                  <%!-- Explanation --%>
                  <div>
                    <label class="block text-sm font-medium text-base-content mb-2">
                      {gettext("Explanation (shown after answering)")}
                    </label>
                    <.input
                      field={@step_form[:explanation]}
                      type="textarea"
                      rows="2"
                      placeholder={gettext("Explain the correct answer...")}
                    />
                  </div>

                  <%!-- Form Actions --%>
                  <div class="flex items-center justify-end gap-3 pt-4 border-t border-base-200">
                    <button
                      type="button"
                      phx-click="close_step_form"
                      class="btn btn-ghost"
                    >
                      {gettext("Cancel")}
                    </button>
                    <button type="submit" class="btn btn-primary">
                      <%= if @editing_step do %>
                        {gettext("Update Step")}
                      <% else %>
                        {gettext("Add Step")}
                      <% end %>
                    </button>
                  </div>
                </.form>
              <% end %>

              <%= if @step_type == :grammar_pattern && @extracted_grammar_pattern_steps do %>
                <div class="space-y-6">
                  <%!-- Examples --%>
                  <%= if @grammar_pattern_examples && @grammar_pattern_examples != [] do %>
                    <div class="bg-base-200 rounded-lg p-4 space-y-2">
                      <div class="text-sm text-secondary mb-1">{gettext("Examples")}</div>
                      <%= for example <- @grammar_pattern_examples do %>
                        <div class="font-jp text-base-content">{example}</div>
                      <% end %>
                    </div>
                  <% end %>

                  <%!-- Steps --%>
                  <div class="space-y-4">
                    <h4 class="font-medium">
                      {gettext("Extracted Steps")}
                      <span class="badge badge-primary badge-sm ml-2">
                        {length(@extracted_grammar_pattern_steps)}
                      </span>
                    </h4>

                    <%= for {step, index} <- Enum.with_index(@extracted_grammar_pattern_steps) do %>
                      <div class="bg-base-100 border border-base-200 rounded-lg p-4 space-y-3">
                        <div class="flex items-center gap-2">
                          <span class="text-sm text-secondary font-medium">#{step["number"]}</span>
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Question")}</span>
                          </label>
                          <div class="text-sm text-base-content">
                            {gettext("Build a sentence following the example")}
                          </div>
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Words")}</span>
                          </label>
                          <input
                            type="text"
                            value={step["words"]}
                            phx-change="update_extracted_step"
                            phx-value-index={index}
                            phx-value-field="words"
                            phx-debounce="300"
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Correct Answer")}</span>
                          </label>
                          <input
                            type="text"
                            value={step["correct_answer"]}
                            phx-change="update_extracted_step"
                            phx-value-index={index}
                            phx-value-field="correct_answer"
                            phx-debounce="300"
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">
                              {gettext("Alternative Answers (optional)")}
                            </span>
                          </label>
                          <textarea
                            phx-change="update_extracted_step"
                            phx-value-index={index}
                            phx-value-field="alt_correct_answers_text"
                            phx-debounce="300"
                            class="textarea textarea-bordered textarea-sm w-full font-jp"
                            rows="2"
                            placeholder={gettext("One per line")}
                          ><%= Enum.join(step["alt_correct_answers"] || [], "\n") %></textarea>
                        </div>
                      </div>
                    <% end %>
                  </div>

                  <%!-- Actions --%>
                  <div class="flex justify-end gap-3">
                    <button
                      type="button"
                      phx-click="close_step_form"
                      class="btn btn-ghost"
                    >
                      {gettext("Cancel")}
                    </button>
                    <button
                      type="button"
                      phx-click="save_grammar_pattern_steps"
                      class="btn btn-primary"
                    >
                      <.icon name="hero-plus" class="w-5 h-5 mr-2" />
                      {gettext("Save All Steps")}
                    </button>
                  </div>
                </div>
              <% end %>

              <%= if @step_type == :writing_fill_in && @extracted_writing_fill_in_steps do %>
                <div class="space-y-6">
                  <%!-- Examples --%>
                  <%= if @writing_fill_in_examples && @writing_fill_in_examples != [] do %>
                    <div class="bg-base-200 rounded-lg p-4 space-y-2">
                      <div class="text-sm text-secondary mb-1">{gettext("Examples")}</div>
                      <%= for example <- @writing_fill_in_examples do %>
                        <div class="font-jp text-base-content">{example}</div>
                      <% end %>
                    </div>
                  <% end %>

                  <%!-- Steps --%>
                  <div class="space-y-4">
                    <h4 class="font-medium">
                      {gettext("Extracted Steps")}
                      <span class="badge badge-primary badge-sm ml-2">
                        {length(@extracted_writing_fill_in_steps)}
                      </span>
                    </h4>

                    <%= for {step, index} <- Enum.with_index(@extracted_writing_fill_in_steps) do %>
                      <div class="bg-base-100 border border-base-200 rounded-lg p-4 space-y-3">
                        <div class="flex items-center gap-2">
                          <span class="text-sm text-secondary font-medium">#{step["number"]}</span>
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Template")}</span>
                          </label>
                          <textarea
                            phx-change="update_extracted_writing_fill_in_step"
                            phx-value-index={index}
                            phx-value-field="template"
                            phx-debounce="300"
                            class="textarea textarea-bordered textarea-sm w-full font-jp"
                            rows="2"
                          ><%= step["template"] || "" %></textarea>
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Correct Answer")}</span>
                          </label>
                          <input
                            type="text"
                            value={step["correct_answer"]}
                            phx-change="update_extracted_writing_fill_in_step"
                            phx-value-index={index}
                            phx-value-field="correct_answer"
                            phx-debounce="300"
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">
                              {gettext("Alternative Answers (optional)")}
                            </span>
                          </label>
                          <textarea
                            phx-change="update_extracted_writing_fill_in_step"
                            phx-value-index={index}
                            phx-value-field="alt_correct_answers_text"
                            phx-debounce="300"
                            class="textarea textarea-bordered textarea-sm w-full font-jp"
                            rows="2"
                            placeholder={gettext("One per line")}
                          ><%= Enum.join(step["alt_correct_answers"] || [], "\n") %></textarea>
                        </div>
                      </div>
                    <% end %>
                  </div>

                  <%!-- Actions --%>
                  <div class="flex justify-end gap-3">
                    <button
                      type="button"
                      phx-click="close_step_form"
                      class="btn btn-ghost"
                    >
                      {gettext("Cancel")}
                    </button>
                    <button
                      type="button"
                      phx-click="save_writing_fill_in_steps"
                      class="btn btn-primary"
                    >
                      <.icon name="hero-plus" class="w-5 h-5 mr-2" />
                      {gettext("Save All Steps")}
                    </button>
                  </div>
                </div>
              <% end %>
              <%= if @step_type == :grammar_make_question_answer && @extracted_grammar_make_question_answer_steps do %>
                <div class="space-y-6">
                  <%!-- Examples --%>
                  <%= if @make_question_answer_examples && @make_question_answer_examples != [] do %>
                    <div class="bg-base-200 rounded-lg p-4 space-y-2">
                      <div class="text-sm text-secondary mb-1">{gettext("Examples")}</div>
                      <%= for example <- @make_question_answer_examples do %>
                        <div class="font-jp text-base-content">
                          <%= for line <- String.split(example, "\n") do %>
                            <div>{line}</div>
                          <% end %>
                        </div>
                      <% end %>
                    </div>
                  <% end %>

                  <div class="space-y-4">
                    <h4 class="font-medium">
                      {gettext("Extracted Steps")}
                      <span class="badge badge-primary badge-sm ml-2">
                        {length(@extracted_grammar_make_question_answer_steps)}
                      </span>
                    </h4>

                    <%= for {step, index} <- Enum.with_index(@extracted_grammar_make_question_answer_steps) do %>
                      <div class="bg-base-100 border border-base-200 rounded-lg p-4 space-y-3">
                        <div class="flex items-center gap-2">
                          <span class="text-sm text-secondary font-medium">#{step["number"]}</span>
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Requirement")}</span>
                          </label>
                          <input
                            type="text"
                            value={step["requirement"]}
                            phx-change="update_extracted_make_question_answer_step"
                            phx-value-index={index}
                            phx-value-field="requirement"
                            phx-debounce="300"
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Expected Question")}</span>
                          </label>
                          <input
                            type="text"
                            value={step["expected_question"]}
                            phx-change="update_extracted_make_question_answer_step"
                            phx-value-index={index}
                            phx-value-field="expected_question"
                            phx-debounce="300"
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Expected Answer")}</span>
                          </label>
                          <input
                            type="text"
                            value={step["expected_answer"]}
                            phx-change="update_extracted_make_question_answer_step"
                            phx-value-index={index}
                            phx-value-field="expected_answer"
                            phx-debounce="300"
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">
                              {gettext("Expected Question Reading (kana only)")}
                            </span>
                          </label>
                          <input
                            type="text"
                            value={step["expected_question_reading"]}
                            phx-change="update_extracted_make_question_answer_step"
                            phx-value-index={index}
                            phx-value-field="expected_question_reading"
                            phx-debounce="300"
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">
                              {gettext("Expected Answer Reading (kana only)")}
                            </span>
                          </label>
                          <input
                            type="text"
                            value={step["expected_answer_reading"]}
                            phx-change="update_extracted_make_question_answer_step"
                            phx-value-index={index}
                            phx-value-field="expected_answer_reading"
                            phx-debounce="300"
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>
                      </div>
                    <% end %>
                  </div>

                  <%!-- Actions --%>
                  <div class="flex justify-end gap-3">
                    <button
                      type="button"
                      phx-click="close_step_form"
                      class="btn btn-ghost"
                    >
                      {gettext("Cancel")}
                    </button>
                    <button
                      type="button"
                      phx-click="save_make_question_answer_steps"
                      class="btn btn-primary"
                    >
                      <.icon name="hero-plus" class="w-5 h-5 mr-2" />
                      {gettext("Save All Steps")}
                    </button>
                  </div>
                </div>
              <% end %>
              <%= if @step_type == :image_sentence_inputs && @extracted_image_sentence_input do %>
                <.form
                  for={%{}}
                  as={:image_sentence_inputs}
                  id="image-sentence-inputs-form"
                  phx-change="update_extracted_image_sentence_input"
                  class="space-y-6"
                >
                  <%= if @extracted_image_sentence_input.image_path do %>
                    <img
                      src={@extracted_image_sentence_input.image_path}
                      alt={gettext("Worksheet")}
                      class="w-full max-w-md rounded-xl border border-base-200"
                    />
                  <% end %>

                  <div>
                    <label class="label text-xs py-0">
                      <span class="label-text">{gettext("Example")}</span>
                    </label>
                    <textarea
                      name="example"
                      phx-debounce="300"
                      class="textarea textarea-bordered textarea-sm w-full font-jp"
                      rows="2"
                    ><%= @extracted_image_sentence_input.example %></textarea>
                  </div>

                  <div class="space-y-4">
                    <h4 class="font-medium">
                      {gettext("Sub-questions")}
                      <span class="badge badge-primary badge-sm ml-2">
                        {length(@extracted_image_sentence_input.sub_questions)}
                      </span>
                    </h4>

                    <%= for {sub_question, index} <-
                        Enum.with_index(@extracted_image_sentence_input.sub_questions) do %>
                      <div class="bg-base-100 border border-base-200 rounded-lg p-4 space-y-3">
                        <div class="flex items-center gap-3">
                          <input
                            type="text"
                            name={"sub:#{index}:label"}
                            value={sub_question["label"] || "#{index + 1})"}
                            phx-debounce="300"
                            class="input input-bordered input-sm w-20 font-jp"
                          />
                          <input
                            type="number"
                            name={"sub:#{index}:points"}
                            min="1"
                            value={sub_question["points"] || 5}
                            phx-debounce="300"
                            class="input input-bordered input-sm w-20"
                          />
                          <span class="text-xs text-secondary">{gettext("points")}</span>
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Cue")}</span>
                          </label>
                          <input
                            type="text"
                            name={"sub:#{index}:cue"}
                            value={sub_question["cue"] || ""}
                            phx-debounce="300"
                            placeholder={gettext("Cue word (cue-word worksheets)")}
                            class="input input-bordered input-sm w-full font-jp"
                          />
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">{gettext("Correct Answer")}</span>
                          </label>
                          <textarea
                            name={"sub:#{index}:correct_answer"}
                            phx-debounce="300"
                            class="textarea textarea-bordered textarea-sm w-full font-jp"
                            rows="2"
                          ><%= sub_question["correct_answer"] || "" %></textarea>
                        </div>

                        <div>
                          <label class="label text-xs py-0">
                            <span class="label-text">
                              {gettext("Alternative Answers (optional)")}
                            </span>
                          </label>
                          <textarea
                            name={"sub:#{index}:alt_answers"}
                            phx-debounce="300"
                            class="textarea textarea-bordered textarea-sm w-full font-jp"
                            rows="2"
                            placeholder={gettext("One per line")}
                          ><%= Enum.join(sub_question["alt_answers"] || [], "\n") %></textarea>
                        </div>
                      </div>
                    <% end %>
                  </div>

                  <div class="flex justify-end gap-3">
                    <button
                      type="button"
                      phx-click="close_step_form"
                      class="btn btn-ghost"
                    >
                      {gettext("Cancel")}
                    </button>
                    <button
                      type="button"
                      phx-click="save_image_sentence_input_step"
                      class="btn btn-primary"
                    >
                      <.icon name="hero-plus" class="w-5 h-5 mr-2" />
                      {gettext("Save Step")}
                    </button>
                  </div>
                </.form>
              <% end %>
            </div>
          </div>
        </div>
      <% end %>
    </Layouts.app>
    """
  end

  # Helper functions

  attr :lessons, :list, required: true
  attr :grammar_lessons, :list, required: true
  attr :selected_lesson_ids, :list, required: true
  attr :selected_grammar_ids, :list, required: true

  defp ai_context_panel(assigns) do
    ~H"""
    <%= if @lessons != [] or @grammar_lessons != [] do %>
      <div class="bg-base-200 rounded-lg p-4 space-y-3 mb-4">
        <div class="text-sm text-secondary">
          {gettext("Optional: include lesson context in the AI extraction")}
        </div>

        <%= if @lessons != [] do %>
          <div>
            <div class="text-xs font-medium text-base-content mb-1">
              {gettext("Vocabulary lessons")}
            </div>
            <div class="flex flex-wrap gap-2">
              <%= for lesson <- @lessons do %>
                <% selected = lesson.id in @selected_lesson_ids %>
                <button
                  type="button"
                  phx-click="toggle_ai_context_lesson"
                  phx-value-lesson-id={lesson.id}
                  class={[
                    "badge badge-lg cursor-pointer transition-colors",
                    selected && "badge-primary",
                    not selected && "badge-outline"
                  ]}
                >
                  {lesson.title}
                </button>
              <% end %>
            </div>
          </div>
        <% end %>

        <%= if @grammar_lessons != [] do %>
          <div>
            <div class="text-xs font-medium text-base-content mb-1">
              {gettext("Grammar lessons")}
            </div>
            <div class="flex flex-wrap gap-2">
              <%= for lesson <- @grammar_lessons do %>
                <% selected = lesson.id in @selected_grammar_ids %>
                <button
                  type="button"
                  phx-click="toggle_ai_context_grammar_lesson"
                  phx-value-lesson-id={lesson.id}
                  class={[
                    "badge badge-lg cursor-pointer transition-colors",
                    selected && "badge-primary",
                    not selected && "badge-outline"
                  ]}
                >
                  {lesson.title}
                </button>
              <% end %>
            </div>
          </div>
        <% end %>
      </div>
    <% end %>
    """
  end

  defp finish_image_sentence_input_save(socket, message) do
    test = socket.assigns.test
    steps = Tests.list_test_steps(test.id)
    test = Tests.get_test!(test.id)

    {:noreply,
     socket
     |> assign(:show_step_form, false)
     |> assign(:step_changeset, nil)
     |> assign(:step_form, nil)
     |> assign(:steps, steps)
     |> assign(:step_count, length(steps))
     |> assign(:test, test)
     |> assign(:extracted_image_sentence_input, nil)
     |> assign(:image_sentence_inputs_image_path, nil)
     |> reset_attempts_flash(test, message)}
  end

  defp normalize_extracted_sub_field("alt_answers", value) when is_binary(value) do
    value
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp normalize_extracted_sub_field("points", value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {n, _} when n > 0 -> n
      _ -> 5
    end
  end

  defp normalize_extracted_sub_field(_field, value), do: value

  defp build_ai_context(socket) do
    lessons =
      socket.assigns.ai_context_lessons
      |> Enum.filter(&(&1.id in socket.assigns.selected_ai_context_lesson_ids))

    grammar_lessons =
      socket.assigns.ai_context_grammar_lessons
      |> Enum.filter(&(&1.id in socket.assigns.selected_ai_context_grammar_ids))

    vocab_parts =
      for lesson <- lessons do
        words =
          for clw <- lesson.custom_lesson_words || [],
              word = clw.word do
            "#{word.text} (#{word.reading}) — #{word.meaning}"
          end

        "Lesson \"#{lesson.title}\":\n" <> Enum.join(words, "\n")
      end

    grammar_parts =
      for lesson <- grammar_lessons do
        steps =
          for step <- lesson.grammar_lesson_steps || [] do
            explanation =
              (step.explanation || "")
              |> String.slice(0, 300)

            "- #{step.title}: #{explanation}"
          end

        "Grammar lesson \"#{lesson.title}\":\n" <> Enum.join(steps, "\n")
      end

    (vocab_parts ++ grammar_parts)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n\n")
  end

  defp format_question_type(:multichoice), do: gettext("Multiple Choice")
  defp format_question_type(:picture_multichoice), do: gettext("Picture Multiple Choice")
  defp format_question_type(:reading_text), do: gettext("Reading")
  defp format_question_type(:fill), do: gettext("Fill in Blank")
  defp format_question_type(:writing), do: gettext("Writing")
  defp format_question_type(:writing_fill_in), do: gettext("Writing Fill In")
  defp format_question_type(:image_sentence_inputs), do: gettext("Image Sentence Inputs")
  defp format_question_type(:grammar_make_question_answer), do: gettext("Make Question & Answer")
  defp format_question_type(:listening), do: gettext("Listening")
  defp format_question_type(other), do: to_string(other)

  # Handle audio upload for listening steps
  defp handle_audio_upload(socket, attrs) do
    step_type = socket.assigns.step_type

    if step_type == :listening do
      uploads_dir = Application.get_env(:medoru, :uploads_dir)

      uploaded_paths =
        consume_uploaded_entries(socket, :audio, fn %{path: path}, entry ->
          ext = Path.extname(entry.client_name) |> String.downcase()
          filename = "#{Ecto.UUID.generate()}#{ext}"
          dest_dir = Path.join(uploads_dir, "listening_audio")
          File.mkdir_p!(dest_dir)
          dest_path = Path.join(dest_dir, filename)
          File.cp!(path, dest_path)
          {:ok, "/uploads/listening_audio/#{filename}"}
        end)

      question_data = Map.get(attrs, "question_data") || %{}

      question_data =
        case uploaded_paths do
          [audio_path | _] ->
            Map.put(question_data, "audio_path", audio_path)

          [] ->
            # No new upload - preserve existing audio_path when editing
            existing_audio =
              case socket.assigns.editing_step do
                %{question_data: %{"audio_path" => path}} -> path
                _ -> nil
              end

            if existing_audio do
              Map.put_new(question_data, "audio_path", existing_audio)
            else
              question_data
            end
        end

      Map.put(attrs, "question_data", question_data)
    else
      attrs
    end
  end

  defp error_to_string(:too_large), do: gettext("File is too large (max 10MB)")
  defp error_to_string(:too_many_files), do: gettext("You can only upload 1 file")
  defp error_to_string(:not_accepted), do: gettext("Invalid file type")
  defp error_to_string(_), do: gettext("Upload failed")

  defp format_options_for_submission(options) when is_list(options) do
    options
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp format_options_for_submission(_), do: ""

  defp parse_options_from_params(%{"options" => options_text} = params)
       when is_binary(options_text) do
    options =
      options_text
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    params = Map.put(params, "options", options)
    parse_options_from_params(params)
  end

  defp parse_options_from_params(%{"hints" => hints_text} = params)
       when is_binary(hints_text) do
    hints =
      hints_text
      |> String.trim()
      |> case do
        "" -> []
        text -> [text]
      end

    Map.put(params, "hints", hints)
  end

  defp parse_options_from_params(%{"question_data" => question_data} = params)
       when is_map(question_data) do
    # Normalize pattern from map (form data) to list if present
    question_data = normalize_pattern_in_question_data(question_data)

    # Continue processing with normalized question_data
    params
    |> Map.put("question_data", question_data)
    |> parse_options_from_params()
  end

  defp parse_options_from_params(%{"question_data" => question_data_json} = params)
       when is_binary(question_data_json) do
    # Parse JSON question_data from hidden field
    decoded =
      case Jason.decode(question_data_json) do
        {:ok, data} when is_map(data) -> data
        _ -> %{}
      end

    # Replace with decoded map
    params
    |> Map.put("question_data", decoded)
    |> Map.delete("question_data_json")
    |> parse_options_from_params()
  end

  defp parse_options_from_params(params) do
    # Ensure correct_answer is always trimmed
    params =
      case Map.get(params, "correct_answer") do
        nil -> params
        answer -> Map.put(params, "correct_answer", String.trim(answer))
      end

    # Normalize checkbox values in question_data
    params =
      case Map.get(params, "question_data") do
        question_data when is_map(question_data) ->
          normalized_data = normalize_checkbox_values(question_data)
          Map.put(params, "question_data", normalized_data)

        _ ->
          params
      end

    params
  end

  defp parse_alt_correct_answers_text(step) when is_map(step) do
    case step do
      %{"alt_correct_answers" => list} when is_list(list) ->
        Enum.map(list, &String.trim/1) |> Enum.reject(&(&1 == ""))

      %{"alt_correct_answers_text" => text} when is_binary(text) ->
        text |> String.split("\n") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

      _ ->
        []
    end
  end

  # Normalize checkbox values from "on" to true, and absence to false
  defp normalize_checkbox_values(question_data) do
    question_data
    |> Enum.map(fn {key, value} ->
      normalized_value =
        if key in ["show_pattern", "auto_generate", "is_correct", "include_reading"] do
          case value do
            "on" -> true
            true -> true
            "true" -> true
            false -> false
            "false" -> false
            nil -> false
            _ -> false
          end
        else
          value
        end

      {key, normalized_value}
    end)
    |> Enum.into(%{})
  end

  # Ensure each element has a type field based on its structure
  # Normalize pattern from map with string keys ("0", "1", etc.) to a list
  defp normalize_pattern_in_question_data(%{"pattern" => pattern} = question_data)
       when is_map(pattern) do
    # Convert map like %{"0" => elem0, "1" => elem1} to list [elem0, elem1]
    normalized_pattern =
      pattern
      |> Enum.sort_by(fn {k, _v} -> String.to_integer(k) end)
      |> Enum.map(fn {_k, v} -> v end)
      |> Enum.map(&add_type_to_element/1)

    Map.put(question_data, "pattern", normalized_pattern)
  end

  defp normalize_pattern_in_question_data(question_data), do: question_data

  # Convert grammar_pattern textareas to lists
  # Each worked example is a multi-line block; teachers separate multiple
  # examples with a blank line. Each block keeps its internal newlines.
  defp normalize_make_question_answer_examples(%{"examples_text" => text} = question_data)
       when is_binary(text) do
    examples =
      text
      |> String.split(~r/\n\s*\n/, trim: true)
      |> Enum.map(fn block ->
        block
        |> String.split("\n")
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
        |> Enum.join("\n")
      end)
      |> Enum.reject(&(&1 == ""))

    question_data
    |> Map.put("examples", examples)
    |> Map.delete("examples_text")
    |> Map.delete("example")
  end

  defp normalize_make_question_answer_examples(%{"example" => example} = question_data)
       when is_binary(example) and example != "" do
    question_data
    |> Map.put("examples", [String.trim(example)])
    |> Map.delete("example")
  end

  defp normalize_make_question_answer_examples(question_data), do: question_data

  # Make-question-answer steps keep multi-line example blocks (blank-line
  # separated), so they must not go through the grammar-pattern normalizer,
  # which splits examples_text per line. Argument order fits pipelines:
  # question_data |> normalize_question_data_for_type(step_type)
  defp normalize_question_data_for_type(question_data, :grammar_make_question_answer) do
    normalize_make_question_answer_examples(question_data)
  end

  defp normalize_question_data_for_type(question_data, _step_type) do
    normalize_grammar_pattern_question_data(question_data)
  end

  defp normalize_grammar_pattern_question_data(question_data) do
    question_data
    |> normalize_examples_text()
    |> normalize_examples_list()
    |> normalize_example_string()
    |> normalize_alt_correct_answers_text()
  end

  defp normalize_examples_text(%{"examples_text" => text} = question_data)
       when is_binary(text) do
    examples =
      text
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    question_data
    |> Map.put("examples", examples)
    |> Map.delete("examples_text")
    |> Map.delete("example")
  end

  defp normalize_examples_text(question_data), do: question_data

  defp normalize_examples_list(%{"examples" => examples} = question_data)
       when is_list(examples) do
    cleaned =
      examples
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    question_data
    |> Map.put("examples", cleaned)
    |> Map.delete("example")
  end

  defp normalize_examples_list(question_data), do: question_data

  defp normalize_example_string(%{"example" => example} = question_data)
       when is_binary(example) and example != "" do
    question_data
    |> Map.put("examples", [String.trim(example)])
    |> Map.delete("example")
  end

  defp normalize_example_string(question_data), do: question_data

  defp normalize_alt_correct_answers_text(%{"alt_correct_answers_text" => text} = question_data)
       when is_binary(text) do
    answers =
      text
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    question_data
    |> Map.put("alt_correct_answers", answers)
    |> Map.delete("alt_correct_answers_text")
  end

  defp normalize_alt_correct_answers_text(question_data), do: question_data

  # Ensure each element has a type field based on its structure
  defp add_type_to_element(%{"type" => _} = element), do: element

  defp add_type_to_element(%{"word_type" => _} = element),
    do: Map.put(element, "type", "word_slot")

  defp add_type_to_element(%{"word_class_id" => _} = element),
    do: Map.put(element, "type", "word_class")

  defp add_type_to_element(%{"text" => _} = element), do: Map.put(element, "type", "literal")
  defp add_type_to_element(element), do: Map.put(element, "type", "literal")

  # Detects if the search query is hiragana/katakana (reading search) or English (meaning search)
  defp detect_search_type(""), do: nil

  defp detect_search_type(query) do
    query = String.trim(query)

    # Check if query contains hiragana (\u3040-\u309F) or katakana (\u30A0-\u30FF)
    hiragana_range = ~r/[\x{3040}-\x{309F}]/u
    katakana_range = ~r/[\x{30A0}-\x{30FF}]/u

    cond do
      Regex.match?(hiragana_range, query) -> :reading
      Regex.match?(katakana_range, query) -> :reading
      # If mostly ASCII letters, it's likely a meaning search
      String.match?(query, ~r/^[a-zA-Z\s'-]+$/) -> :meaning
      true -> :mixed
    end
  end

  # Validates that all words in a picture_multichoice step have images
  # option_word_ids is a list where:
  #   - index 0 is the correct answer word_id
  #   - index 1+ are the wrong option word_ids
  # Returns {:ok, attrs_with_question_data} or {:error, error_message}
  defp validate_picture_multichoice_words(attrs, option_word_ids) do
    _correct_answer = attrs["correct_answer"] || ""
    options = attrs["options"] || []

    # Validate we have word_ids for all options
    # options includes correct answer + wrong options
    # option_word_ids should match the count of options
    expected_count = length(options)

    if length(option_word_ids) < expected_count do
      missing_count = expected_count - length(option_word_ids)

      error =
        gettext(
          "Missing word links for %{count} option(s). Please search and select words for all options.",
          count: missing_count
        )

      {:error, error}
    else
      # Fetch all words and check for images
      words =
        option_word_ids
        |> Enum.map(&Content.get_word/1)
        |> Enum.reject(&is_nil/1)

      words_missing_images =
        words
        |> Enum.filter(fn word ->
          is_nil(word.image_path) or word.image_path == ""
        end)

      case words_missing_images do
        [] ->
          # All words have images - build question_data
          # Get word details for display
          correct_word = List.first(words)

          image_options =
            words
            |> Enum.map(fn word ->
              %{
                "word_id" => word.id,
                "word_text" => word.text,
                "image_path" => word.image_path
              }
            end)

          # Build question_data for image_to_meaning
          question_data = %{
            "type" => "image_to_meaning",
            "word_text" => correct_word.text,
            "word_reading" => correct_word.reading,
            "option_word_ids" => option_word_ids,
            "image_options" => image_options
          }

          # Update attrs with question_data and word_id
          attrs =
            attrs
            |> Map.put("question_data", question_data)
            |> Map.put("word_id", correct_word.id)
            |> Map.put("question_type", "multichoice")

          {:ok, attrs}

        missing_words ->
          # Some words don't have images
          word_texts = Enum.map(missing_words, & &1.text)

          error =
            gettext(
              "The following words don't have images: %{words}. Please select words with images.",
              words: Enum.join(word_texts, ", ")
            )

          {:error, error}
      end
    end
  end

  # For meaning_to_word / meaning_to_text steps, build question_data, question,
  # and correct_answer from the attached word and the selected meaning segments.
  defp apply_meaning_step_attrs(socket, attrs) do
    case {socket.assigns[:meaning_step_type], socket.assigns[:selected_word]} do
      {meaning_type, word}
      when meaning_type in [:meaning_to_word, :meaning_to_text] and not is_nil(word) ->
        indices =
          (socket.assigns[:meaning_indices] || [])
          |> Enum.uniq()
          |> Enum.sort()

        selected = MeaningSegments.pick_indices(word.meaning, indices)

        question =
          case selected do
            [] -> word.meaning
            _ -> MeaningSegments.join(selected)
          end

        question_data = %{
          "type" => Atom.to_string(meaning_type),
          "word_id" => word.id,
          "word_text" => word.text,
          "word_reading" => word.reading,
          "meaning_indices" => indices
        }

        question_data =
          if meaning_type == :meaning_to_text do
            Map.put(question_data, "text_mode", "word_or_reading")
          else
            question_data
          end

        correct_answer = "#{word.text} / #{word.reading}"

        attrs =
          attrs
          |> Map.put("question_data", question_data)
          |> Map.put("question", question)
          |> Map.put("correct_answer", correct_answer)
          |> Map.put("word_id", word.id)

        if meaning_type == :meaning_to_word do
          options = Map.get(attrs, "options") || []

          if Enum.any?(options, fn opt -> String.trim(opt) == correct_answer end) do
            attrs
          else
            Map.put(attrs, "options", options ++ [correct_answer])
          end
        else
          attrs
        end

      _ ->
        attrs
    end
  end

  # Helper to convert step_type to category (grammar or vocabulary)
  defp step_type_to_category(step_type) do
    if step_type in [
         :sentence_validation,
         :conjugation,
         :conjugation_multichoice,
         :word_order,
         :grammar_make_question_answer
       ] do
      :grammar
    else
      :vocabulary
    end
  end

  # Private helper for updating pattern elements
  defp update_pattern_element_by_index(socket, index, field, value) do
    elements = socket.assigns.grammar_pattern_elements || []

    elements =
      List.update_at(elements, index, fn element ->
        case field do
          "word_type" ->
            # Reset grammar_form when word_type changes
            element
            |> Map.put("word_type", value)
            |> Map.put("grammar_form", nil)

          "word_class_id" ->
            # Find the word class name
            word_class =
              Enum.find(socket.assigns.word_classes, fn wc ->
                to_string(wc.id) == value
              end)

            element
            |> Map.put("word_class_id", value)
            |> Map.put("word_class_name", if(word_class, do: word_class.display_name, else: nil))

          "text" ->
            Map.put(element, "text", value)

          "optional" ->
            # Handle checkbox value - can be string or boolean
            is_optional =
              if is_binary(value) do
                value in ["true", "on"]
              else
                !!value
              end

            Map.put(element, "optional", is_optional)

          "grammar_form" ->
            # Find the grammar form name to store for student display
            grammar_form =
              if value && value != "" do
                Enum.find(socket.assigns.grammar_forms, fn f ->
                  to_string(f.id) == to_string(value)
                end)
              else
                nil
              end

            element
            |> Map.put("grammar_form", value)
            |> Map.put("forms", if(grammar_form, do: [grammar_form.name], else: []))

          _ ->
            element
        end
      end)

    # Update question_data in changeset
    changeset = socket.assigns.step_changeset

    question_data =
      (Changeset.get_field(changeset, :question_data) || %{})
      |> Map.put("pattern", elements)

    changeset =
      changeset
      |> Changeset.put_change(:question_data, question_data)

    {:noreply,
     socket
     |> assign(:grammar_pattern_elements, elements)
     |> assign(:step_changeset, changeset)
     |> assign(:step_form, to_form(changeset, as: :step))}
  end

  # When a published/ready test is edited, reset all student attempts so they
  # take the updated version on their next try.
  defp reset_attempts_flash(socket, test, base_message) do
    if test.setup_state in ["ready", "published"] do
      count =
        Classrooms.reset_all_attempts_for_test(
          test.id,
          socket.assigns.current_scope.current_user.id
        )

      if count > 0 do
        put_flash(
          socket,
          :info,
          base_message <>
            " " <>
            gettext("%{count} student attempt(s) have been reset.", count: count)
        )
      else
        put_flash(socket, :info, base_message)
      end
    else
      put_flash(socket, :info, base_message)
    end
  end
end
