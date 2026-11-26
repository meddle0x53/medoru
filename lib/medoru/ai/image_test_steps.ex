defmodule Medoru.AI.ImageTestSteps do
  @moduledoc """
  Extracts grammar pattern test step data from uploaded images using OpenAI's Vision API.
  """

  require Logger

  @default_model "gpt-4o-mini"

  @doc """
  Extracts grammar pattern test steps from an image binary.

  Expected response:
  {
    "examples": ["-complete example sentence 1-", "-complete example sentence 2-"],
    "steps": [
      {
        "number": 1,
        "words": "word1 / word2 / word3",
        "correct_answer": "-complete answer sentence-",
        "alt_correct_answers": ["-alternative 1-", "-alternative 2-"]
      }
    ]
  }
  """
  def extract_grammar_pattern_steps(image_binary, opts \\ []) do
    model = Keyword.get(opts, :model, @default_model)
    mime_type = Keyword.get(opts, :mime_type, "image/png")
    api_key = get_api_key()

    if api_key == "" do
      {:error, "API key is not configured"}
    else
      prompt = Keyword.get(opts, :prompt, default_grammar_pattern_prompt())
      req_opts = Keyword.get(opts, :req_opts, [])

      case call_vision_api(image_binary, mime_type, prompt,
             api_key: api_key,
             model: model,
             req_opts: req_opts
           ) do
        {:ok, content} -> parse_response(content)
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def call_vision_api(image_binary, mime_type, prompt, opts \\ []) do
    api_key = Keyword.get(opts, :api_key, get_api_key())
    model = Keyword.get(opts, :model, @default_model)
    req_opts = Keyword.get(opts, :req_opts, [])

    base_url = System.get_env("OPENAI_API_BASE", "https://api.openai.com/v1")

    body = %{
      model: model,
      messages: [
        %{
          role: "user",
          content: [
            %{type: "text", text: prompt},
            %{
              type: "image_url",
              image_url: %{
                url: "data:#{mime_type};base64,#{Base.encode64(image_binary)}"
              }
            }
          ]
        }
      ],
      response_format: %{type: "json_object"},
      max_tokens: 2500
    }

    req =
      Req.new(
        url: "#{base_url}/chat/completions",
        headers: [{"Authorization", "Bearer #{api_key}"}, {"Content-Type", "application/json"}],
        json: body
      )
      |> Req.merge(req_opts)

    case Req.post(req) do
      {:ok, %{status: 200, body: response_body}} ->
        extract_content(response_body)

      {:ok, %{status: status, body: body}} ->
        Logger.error("OpenAI Vision API error: status=#{status}, body=#{inspect(body)}")
        {:error, "API request failed with status #{status}"}

      {:error, reason} ->
        Logger.error("OpenAI Vision API request failed: #{inspect(reason)}")
        {:error, "Request failed: #{inspect(reason)}"}
    end
  end

  defp extract_content(%{"choices" => [%{"message" => %{"refusal" => refusal}} | _]})
       when is_binary(refusal) and refusal != "" do
    {:error, "OpenAI refused: #{refusal}"}
  end

  defp extract_content(%{"choices" => [%{"message" => %{"content" => content}} | _]})
       when is_binary(content) do
    {:ok, strip_markdown_code_blocks(content)}
  end

  defp extract_content(_), do: {:error, "Unexpected API response format"}

  defp strip_markdown_code_blocks(content) do
    content
    |> String.replace(~r/^```(?:json)?\s*/, "")
    |> String.replace(~r/\s*```$/, "")
    |> String.trim()
  end

  defp parse_response(content) when is_binary(content) do
    case Jason.decode(content) do
      {:ok, decoded} -> parse_response(decoded)
      {:error, reason} -> {:error, "Failed to parse JSON: #{inspect(reason)}"}
    end
  end

  defp parse_response(%{"steps" => steps} = data) when is_list(steps) do
    normalized_steps = Enum.map(steps, &normalize_step/1)

    examples =
      case data do
        %{"examples" => examples} when is_list(examples) ->
          examples |> Enum.map(&single_line/1) |> Enum.reject(&(&1 == ""))

        %{"example" => ex} when is_binary(ex) and ex != "" ->
          [single_line(ex)]

        _ ->
          []
      end

    {:ok,
     %{
       "examples" => examples,
       "example" => List.first(examples, ""),
       "steps" => normalized_steps
     }}
  end

  defp parse_response(_), do: {:error, "Invalid response structure: missing steps"}

  defp normalize_step(step) when is_map(step) do
    correct_answer =
      [
        step["answer"],
        step["correct_answer"],
        step["sentence"]
      ]
      |> get_first_non_empty()
      |> single_line()

    words =
      get_first_non_empty([
        step["words"],
        step["word_bank"],
        step["word_choices"],
        step["choices"]
      ])
      |> normalize_words_separator()

    alt_answers =
      case step["alt_correct_answers"] do
        list when is_list(list) ->
          list
          |> Enum.filter(&(is_binary(&1) && String.trim(&1) != ""))
          |> Enum.map(&single_line/1)

        _ ->
          []
      end

    %{
      "number" => parse_number(step["number"]),
      "words" => words,
      "correct_answer" => correct_answer,
      "alt_correct_answers" => alt_answers
    }
  end

  defp parse_number(nil), do: nil
  defp parse_number(n) when is_integer(n), do: n
  defp parse_number(n) when is_binary(n), do: String.to_integer(n)

  defp get_first_non_empty(values) do
    Enum.find(values, "", fn v -> is_binary(v) && String.trim(v) != "" end)
  end

  defp normalize_words_separator(""), do: ""

  defp normalize_words_separator(words) when is_binary(words) do
    words
    |> String.replace("・", " / ")
    |> String.replace(",", " / ")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  defp single_line(text) when is_binary(text) do
    text
    |> String.split(~r/\r\n?|\n/)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" ")
  end

  defp single_line(text), do: text

  @doc """
  Extracts writing fill-in test steps from an image binary.

  Expected response:
  {
    "examples": ["-complete example sentence shown in the image-"],
    "steps": [
      {
        "number": 1,
        "template": "あなたは（___）ですか。",
        "correct_answer": "あなたは（学生）ですか。",
        "alt_correct_answers": ["-alternative full sentence 1-"]
      }
    ]
  }
  """
  def extract_writing_fill_in_steps(image_binary, opts \\ []) do
    model = Keyword.get(opts, :model, @default_model)
    mime_type = Keyword.get(opts, :mime_type, "image/png")
    api_key = get_api_key()

    if api_key == "" do
      {:error, "API key is not configured"}
    else
      prompt = Keyword.get(opts, :prompt, default_writing_fill_in_prompt())
      req_opts = Keyword.get(opts, :req_opts, [])

      case call_vision_api(image_binary, mime_type, prompt,
             api_key: api_key,
             model: model,
             req_opts: req_opts
           ) do
        {:ok, content} -> parse_writing_fill_in_response(content)
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp parse_writing_fill_in_response(content) when is_binary(content) do
    case Jason.decode(content) do
      {:ok, decoded} -> parse_writing_fill_in_response(decoded)
      {:error, reason} -> {:error, "Failed to parse JSON: #{inspect(reason)}"}
    end
  end

  defp parse_writing_fill_in_response(%{"steps" => steps} = data) when is_list(steps) do
    normalized_steps = Enum.map(steps, &normalize_writing_fill_in_step/1)

    examples =
      case data do
        %{"examples" => examples} when is_list(examples) ->
          examples |> Enum.map(&single_line/1) |> Enum.reject(&(&1 == ""))

        %{"example" => ex} when is_binary(ex) and ex != "" ->
          [single_line(ex)]

        _ ->
          []
      end

    {:ok, %{"examples" => examples, "steps" => normalized_steps}}
  end

  defp parse_writing_fill_in_response(_),
    do: {:error, "Invalid response structure: missing steps"}

  defp normalize_writing_fill_in_step(step) when is_map(step) do
    correct_answer =
      [
        step["correct_answer"],
        step["answer"],
        step["sentence"]
      ]
      |> get_first_non_empty()
      |> single_line()

    template =
      [
        step["template"],
        step["question"]
      ]
      |> get_first_non_empty()
      |> single_line()

    alt_answers =
      case step["alt_correct_answers"] do
        list when is_list(list) ->
          list
          |> Enum.filter(&(is_binary(&1) && String.trim(&1) != ""))
          |> Enum.map(&single_line/1)

        _ ->
          []
      end

    %{
      "number" => parse_number(step["number"]),
      "template" => normalize_template(template),
      "correct_answer" => correct_answer,
      "alt_correct_answers" => alt_answers
    }
  end

  defp normalize_template(template) when is_binary(template) do
    template
    |> String.replace(~r/（\s*）/, "（___）")
    |> String.replace(~r/\(\s*\)/, "(___)")
    |> String.replace(~r/_+/, "___")
  end

  defp normalize_template(template), do: template

  defp default_grammar_make_question_answer_prompt do
    """
    You are an AI assistant helping extract Japanese "make a question and answer it"
    grammar exercises from an image of a worksheet.

    The worksheet has exactly two parts:

    1. A WORKED EXAMPLE at the TOP, labeled 例 (れい). It shows the pattern:
       a prompt line ending with a （はい/いいえ） hint, then one or more → lines
       forming the question, then a …… line with the short answer.
       Example of the SHAPE (content is illustrative only, never copy it):
         例：カラオケに 行きます（いいえ）
             → カラオケに 行った ことが ありますか。
             ……いいえ、ありません。

    2. NUMBERED PRACTICE ITEMS below it, labeled 1), 2), 3), ... Each is a
       prompt line ending with a （はい/いいえ） hint, sometimes with a qualifier
       like （いいえ、一度も）. There are NO arrows and NO …… answers on these
       lines — the student must produce them.

    Return ONLY a valid JSON object:

    {
      "example": "-the worked example's FULL text as printed, every line in order, joined with \\n-",
      "steps": [
        {
          "number": 1,
          "requirement": "-the numbered item's prompt line exactly as printed, with its hint-",
          "expected_question": "-the complete question a student should write, in the example's pattern-",
          "expected_answer": "-the complete short answer matching the hint and any qualifier-",
          "expected_question_reading": "-reading of expected_question, kana only-",
          "expected_answer_reading": "-reading of expected_answer, kana only-"
        }
      ]
    }

    Rules:
    - `example` is the 例 block VERBATIM from the image — never a numbered item,
      never a generated question, never text from these instructions.
    - `steps` gets one object per numbered item, in order, none skipped: if the
      page shows 1) through 4), return exactly 4 steps.
    - A numbered item's expected_question/expected_answer must NEVER appear in
      `example` — that would reveal the answer to students.
    - `expected_question`/`expected_answer` end with 。？；readings are kana only.
    - Qualifiers are preserved: （いいえ、一度も） → 「いいえ、一度もありません。」
    - If the image has no valid exercises, return {"example": "", "steps": []}.

    Every Japanese sentence in your output must come from the IMAGE, except
    expected_question/expected_answer/readings which you compose following the
    example's pattern.
    """
  end

  @doc """
  Extracts "make a question and answer it" grammar steps from an image binary.

  Expected response:
  {
    "examples": ["この 公園で サッカー（はい）\nこの公園でサッカーができますか。\n……はい、できます。"],
    "steps": [
      {
        "number": 1,
        "requirement": "家の 部屋で 料理（いいえ）",
        "expected_question": "家の部屋で料理ができますか。",
        "expected_answer": "いいえ、できません。",
        "expected_question_reading": "いえのへやでりょうりができますか",
        "expected_answer_reading": "いいえできません"
      }
    ]
  }
  """
  def extract_grammar_make_question_answer_steps(image_binary, opts \\ []) do
    # Uses the full vision model (not mini): reliably separating the worked
    # 例 from the numbered items requires stronger visual understanding.
    model = Keyword.get(opts, :model, default_vision_model())
    mime_type = Keyword.get(opts, :mime_type, "image/png")
    api_key = get_api_key()

    if api_key == "" do
      {:error, "API key is not configured"}
    else
      prompt = Keyword.get(opts, :prompt, default_grammar_make_question_answer_prompt())
      prompt = maybe_add_context(prompt, Keyword.get(opts, :context))
      req_opts = Keyword.get(opts, :req_opts, [])

      case call_vision_api(image_binary, mime_type, prompt,
             api_key: api_key,
             model: model,
             req_opts: req_opts
           ) do
        {:ok, content} ->
          Logger.debug("make_question_answer extraction raw response: #{content}")
          parse_grammar_make_question_answer_response(content)

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  defp parse_grammar_make_question_answer_response(content) when is_binary(content) do
    case Jason.decode(content) do
      {:ok, decoded} -> parse_grammar_make_question_answer_response(decoded)
      {:error, reason} -> {:error, "Failed to parse JSON: #{inspect(reason)}"}
    end
  end

  defp parse_grammar_make_question_answer_response(%{"steps" => steps} = data)
       when is_list(steps) do
    normalized_steps = Enum.map(steps, &normalize_make_question_answer_step(&1, []))
    examples = extract_make_question_answer_examples(data)
    examples = reject_answer_leaking_examples(examples, normalized_steps)
    normalized_steps = Enum.map(normalized_steps, &Map.put(&1, "examples", examples))
    {:ok, %{"examples" => examples, "steps" => normalized_steps}}
  end

  defp parse_grammar_make_question_answer_response(_),
    do: {:error, "Invalid response structure: missing steps"}

  # Drops any example that contains a step's expected question — such an
  # "example" would reveal the answer to students. Answers are deliberately
  # NOT matched: the 例's own answer line often shares phrasing with item
  # answers (e.g. 「いいえ、ありません。」), which must not disqualify it.
  defp reject_answer_leaking_examples(examples, steps) do
    revealed_questions =
      steps
      |> Enum.map(& &1["expected_question"])
      |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))

    Enum.reject(examples, fn example ->
      is_binary(example) and
        Enum.any?(revealed_questions, &String.contains?(example, &1))
    end)
  end

  defp extract_make_question_answer_examples(data) do
    case data do
      %{"examples" => examples} when is_list(examples) ->
        examples |> Enum.map(&multi_line/1) |> Enum.reject(&(&1 == ""))

      %{"example" => ex} when is_binary(ex) and ex != "" ->
        [multi_line(ex)]

      _ ->
        []
    end
  end

  defp normalize_make_question_answer_step(step, examples) when is_map(step) do
    expected_question =
      get_first_non_empty([
        step["expected_question"],
        step["question"],
        step["correct_question"]
      ])
      |> single_line()

    expected_answer =
      get_first_non_empty([
        step["expected_answer"],
        step["answer"],
        step["correct_answer"]
      ])
      |> single_line()

    %{
      "number" => parse_number(step["number"]),
      "example" => step["example"] |> multi_line(),
      "requirement" => step["requirement"] |> single_line(),
      "expected_question" => expected_question,
      "expected_answer" => expected_answer,
      "expected_question_reading" =>
        step["expected_question_reading"] |> single_line() |> strip_reading_punctuation(),
      "expected_answer_reading" =>
        step["expected_answer_reading"] |> single_line() |> strip_reading_punctuation(),
      "examples" => examples
    }
  end

  # Normalizes an example string, keeping its internal line structure:
  # trims each line and drops empty lines, but does NOT join lines.
  defp multi_line(text) when is_binary(text) do
    text
    |> String.split(~r/\r\n?|\n/)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp multi_line(text), do: text

  # Readings should be kana-only; strip any stray punctuation/whitespace the
  # model may have included so grading comparisons stay robust.
  defp strip_reading_punctuation(reading) when is_binary(reading) do
    String.replace(reading, ~r/[\s。、！？!?,.・]+/u, "")
  end

  defp strip_reading_punctuation(reading), do: reading

  defp default_grammar_pattern_prompt do
    """
    You are an AI assistant helping extract Japanese grammar pattern exercises from an image.

    The image may contain an example sentence plus one or more numbered questions. Each question has:
    - A set of words to rearrange
    - A correct answer sentence

    Return ONLY a valid JSON object in this exact format:

    {
      "examples": ["-complete example sentence shown in the image-"],
      "steps": [
        {
          "number": 1,
          "words": "word1 / word2 / word3 / ...",
          "correct_answer": "-complete correct sentence-",
          "alt_correct_answers": ["-alternative correct sentence 1-", "-alternative correct sentence 2-"]
        }
      ]
    }

    Rules:
    - In `words`, separate each word with ` / ` exactly (e.g. "私 / は / 学生 / です").
    - If the image uses `・` between words, convert it to ` / `.
    - `correct_answer` must be a complete sentence, not just the missing part.
    - For each numbered question, generate the answer sentence by applying the example's grammar pattern to the given words.
    - If there are alternative valid answers (different particles, kanji vs kana, etc.), include them in `alt_correct_answers`.
    - Return ALL example sentences from the image in the `examples` array.
    - If there is no example, return an empty array for `examples`.
    - If the image contains no valid grammar pattern exercises, return {"examples": [], "steps": []}.
    """
  end

  defp default_writing_fill_in_prompt do
    """
    You are an AI assistant helping extract Japanese writing fill-in exercises from an image.

    The image shows an example sentence with a filled blank, followed by numbered questions.
    Each numbered question usually has TWO parts:
    1. A sentence template with one or more blanks (e.g. "あなたは（ ）ですか。").
    2. A short answer/response line directly below it (e.g. "……はい、ミラーです。" or "……いいえ、アメリカ人じゃ ありません。 イギリス人です。").

    Return ONLY a valid JSON object in this exact format:

    {
      "examples": ["-complete example sentence shown in the image-"],
      "steps": [
        {
          "number": 1,
          "template": "-question line plus the answer/response line below it, with ___ for each blank-",
          "correct_answer": "-complete sentence with blanks filled in-",
          "alt_correct_answers": ["-alternative full sentence 1-"]
        }
      ]
    }

    Rules:
    - In `template`, replace every blank with `___` (three underscores).
    - `template` must contain ALL text for the numbered item: the question line with the blank AND the answer/response line below it. Join them into one continuous line separated by a single space. Do NOT drop the second line.
    - `correct_answer` must be the complete sentence with the blank filled in, NOT the response line by itself. For example, if the template is "あなたは（___）ですか。 ……はい、ミラーです。", the correct_answer should be "あなたは（ミラー）ですか。".
    - `correct_answer`, each `example`, and each item in `alt_correct_answers` must also be a single line. Do not split any sentence across multiple lines.
    - If there are alternative valid full sentences (different particles, kanji vs kana, etc.), include them in `alt_correct_answers`.
    - Return ALL example sentences from the image in the `examples` array.
    - If there is no example, return an empty array for `examples`.
    - If the image contains no valid writing fill-in exercises, return {"examples": [], "steps": []}.
    """
  end

  @doc """
  Extracts an "image sentence inputs" step from a worksheet image.

  The worksheet shows ONE example sentence plus NUMBERED pictures
  (e.g. 1), 2), 3), 4)). For each numbered picture the student must write
  a Japanese sentence following the example.

  Expected response:
  {
    "example": "-complete example sentence shown in the image-",
    "sub_questions": [
      {
        "number": 1,
        "label": "1)",
        "correct_answer": "-complete expected Japanese sentence-",
        "alt_answers": ["-alternative sentence 1-"]
      }
    ]
  }

  Returns `{:ok, %{example: ..., sub_questions: [...]}}` where each
  sub_question is a map with string keys `"label"`, `"correct_answer"`,
  `"alt_answers"` and `"points"` (defaults to 5).
  """
  def extract_image_sentence_input_step(image_binary, opts \\ []) do
    model = Keyword.get(opts, :model, @default_model)
    mime_type = Keyword.get(opts, :mime_type, "image/png")
    api_key = get_api_key()

    if api_key == "" do
      {:error, "API key is not configured"}
    else
      prompt = Keyword.get(opts, :prompt, default_image_sentence_inputs_prompt())
      prompt = maybe_add_context(prompt, Keyword.get(opts, :context))
      req_opts = Keyword.get(opts, :req_opts, [])

      case call_vision_api(image_binary, mime_type, prompt,
             api_key: api_key,
             model: model,
             req_opts: req_opts
           ) do
        {:ok, content} -> parse_image_sentence_inputs_response(content)
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp maybe_add_context(prompt, nil), do: prompt
  defp maybe_add_context(prompt, ""), do: prompt

  defp maybe_add_context(prompt, context) when is_binary(context) do
    prompt <>
      "\n\nLesson context to prefer when writing the expected sentences (vocabulary words, grammar patterns):\n" <>
      context <> "\n"
  end

  defp parse_image_sentence_inputs_response(content) when is_binary(content) do
    case Jason.decode(content) do
      {:ok, decoded} -> parse_image_sentence_inputs_response(decoded)
      {:error, reason} -> {:error, "Failed to parse JSON: #{inspect(reason)}"}
    end
  end

  defp parse_image_sentence_inputs_response(%{"sub_questions" => sub_questions} = data)
       when is_list(sub_questions) do
    normalized =
      sub_questions
      |> Enum.map(&normalize_image_sentence_input_sub_question/1)
      |> Enum.reject(&(&1["correct_answer"] == ""))

    example =
      [
        data["example"],
        data["examples"] |> List.wrap() |> List.first()
      ]
      |> get_first_non_empty()
      |> single_line()

    {:ok, %{example: example, sub_questions: normalized}}
  end

  defp parse_image_sentence_inputs_response(_),
    do: {:error, "Invalid response structure: missing sub_questions"}

  defp normalize_image_sentence_input_sub_question(sq) when is_map(sq) do
    correct_answer =
      [
        sq["correct_answer"],
        sq["answer"],
        sq["sentence"]
      ]
      |> get_first_non_empty()
      |> single_line()

    label =
      get_first_non_empty([
        sq["label"],
        if(sq["number"], do: "#{sq["number"]})", else: "")
      ])
      |> single_line()

    alt_answers =
      case sq["alt_answers"] || sq["alt_correct_answers"] do
        list when is_list(list) ->
          list
          |> Enum.filter(&(is_binary(&1) && String.trim(&1) != ""))
          |> Enum.map(&single_line/1)

        _ ->
          []
      end

    points =
      case sq["points"] do
        p when is_integer(p) and p > 0 -> p
        _ -> 5
      end

    %{
      "label" => label,
      "correct_answer" => correct_answer,
      "alt_answers" => alt_answers,
      "points" => points
    }
  end

  defp default_image_sentence_inputs_prompt do
    """
    You are an AI assistant helping extract a Japanese "look at the picture and write a sentence"
    exercise from an image of a JLPT-style worksheet.

    The worksheet shows ONE worked example sentence at the top, followed by NUMBERED
    pictures (e.g. 1), 2), 3), 4)). For each numbered picture, a student must write ONE
    complete Japanese sentence following the example's pattern.

    Return ONLY a valid JSON object in this exact format:

    {
      "example": "-the complete example sentence shown in the image-",
      "sub_questions": [
        {
          "number": 1,
          "label": "1)",
          "correct_answer": "-the complete expected Japanese sentence for picture 1-",
          "alt_answers": ["-alternative valid sentence 1-"]
        }
      ]
    }

    Rules:
    - One object per numbered picture, in order. `label` must be the picture's label exactly
      as shown (e.g. "1)", "2）", "③").
    - `correct_answer` must be a complete, natural Japanese sentence describing the picture
      and following the example's grammar pattern.
    - `example`, `correct_answer` and each item in `alt_answers` must be a single line.
    - If there are alternative valid sentences (different particles, kanji vs kana, polite
      vs plain form), include them in `alt_answers`.
    - If the image contains no such exercise, return {"example": "", "sub_questions": []}.
    """
  end

  defp default_vision_model do
    Application.get_env(:medoru, :openai_vision_model, "gpt-4o")
  end

  @doc """
  Extracts an "image cue sentences" step from a worksheet image.

  The worksheet shows ONE worked example (例) demonstrating a transformation
  pattern, followed by NUMBERED cue words (which may have furigana printed
  above them — read the kanji, ignore the furigana), usually with pictures.
  For each numbered cue the student writes ONE complete Japanese sentence
  following the example's pattern.

  Expected response:
  {
    "example": "-the complete worked example, verbatim-",
    "sub_questions": [
      {
        "number": 1,
        "cue": "-the cue word or phrase, kanji only-",
        "correct_answer": "-the complete expected Japanese sentence-",
        "alt_answers": ["-alternative sentence 1-"]
      }
    ]
  }

  Returns `{:ok, %{example: ..., sub_questions: [...]}}` where each
  sub_question is a map with string keys `"label"`, `"cue"`,
  `"correct_answer"`, `"alt_answers"` and `"points"` (defaults to 5).

  Uses the full vision model (not mini): reliably pairing each cue with its
  picture and reading kanji under furigana needs stronger visual
  understanding.
  """
  def extract_image_cue_sentence_steps(image_binary, opts \\ []) do
    model = Keyword.get(opts, :model, default_vision_model())
    mime_type = Keyword.get(opts, :mime_type, "image/png")
    api_key = get_api_key()

    if api_key == "" do
      {:error, "API key is not configured"}
    else
      prompt = Keyword.get(opts, :prompt, default_image_cue_sentences_prompt())
      prompt = maybe_add_context(prompt, Keyword.get(opts, :context))
      req_opts = Keyword.get(opts, :req_opts, [])

      case call_vision_api(image_binary, mime_type, prompt,
             api_key: api_key,
             model: model,
             req_opts: req_opts
           ) do
        {:ok, content} ->
          Logger.debug("image_cue_sentences extraction raw response: #{content}")
          parse_image_cue_sentences_response(content)

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  defp parse_image_cue_sentences_response(content) when is_binary(content) do
    case Jason.decode(content) do
      {:ok, decoded} -> parse_image_cue_sentences_response(decoded)
      {:error, reason} -> {:error, "Failed to parse JSON: #{inspect(reason)}"}
    end
  end

  defp parse_image_cue_sentences_response(%{"sub_questions" => sub_questions} = data)
       when is_list(sub_questions) do
    normalized =
      sub_questions
      |> Enum.map(&normalize_image_cue_sub_question/1)
      |> Enum.reject(&(&1["correct_answer"] == ""))

    example =
      [
        data["example"],
        data["examples"] |> List.wrap() |> List.first()
      ]
      |> get_first_non_empty()
      |> single_line()

    {:ok, %{example: example, sub_questions: normalized}}
  end

  defp parse_image_cue_sentences_response(_),
    do: {:error, "Invalid response structure: missing sub_questions"}

  defp normalize_image_cue_sub_question(sq) when is_map(sq) do
    correct_answer =
      [
        sq["correct_answer"],
        sq["answer"],
        sq["sentence"]
      ]
      |> get_first_non_empty()
      |> single_line()

    label =
      get_first_non_empty([
        sq["label"],
        if(sq["number"], do: "#{sq["number"]})", else: "")
      ])
      |> single_line()

    cue =
      get_first_non_empty([
        sq["cue"],
        sq["cue_word"],
        sq["word"]
      ])
      |> single_line()

    alt_answers =
      case sq["alt_answers"] || sq["alt_correct_answers"] do
        list when is_list(list) ->
          list
          |> Enum.filter(&(is_binary(&1) && String.trim(&1) != ""))
          |> Enum.map(&single_line/1)

        _ ->
          []
      end

    points =
      case sq["points"] do
        p when is_integer(p) and p > 0 -> p
        _ -> 5
      end

    %{
      "label" => label,
      "cue" => cue,
      "correct_answer" => correct_answer,
      "alt_answers" => alt_answers,
      "points" => points
    }
  end

  defp default_image_cue_sentences_prompt do
    """
    You are an AI assistant helping extract a Japanese "write a sentence from a cue word"
    exercise from an image of a JLPT-style worksheet.

    The worksheet has TWO parts:

    (a) A WORKED EXAMPLE at the top, marked 例, showing the transformation pattern:
    a cue (after the 例：) with an arrow → followed by ONE complete example sentence.

    (b) NUMBERED CUE WORDS below (1), 2), 3), ...), each usually with a picture.
    The cue word may have furigana printed ABOVE it — read the kanji and IGNORE
    the furigana; put only the cue word itself in `cue`.

    Return ONLY a valid JSON object in this exact format:

    {
      "example": "-the complete worked example line, verbatim as shown (cue → example sentence)-",
      "sub_questions": [
        {
          "number": 1,
          "cue": "-the cue word or phrase for item 1, kanji only, no furigana-",
          "correct_answer": "-the complete expected Japanese sentence for cue 1, following the example pattern-",
          "alt_answers": ["-alternative valid sentence 1-"]
        }
      ]
    }

    Rules:
    - One object per numbered cue, in order. Never skip a numbered cue.
    - `example` must be the worked example line ONLY — it must NOT contain any
      numbered cue or its answer.
    - `correct_answer` must be a complete, natural Japanese sentence applying the
      example's grammar pattern to the cue (e.g. ～たり～たり します for list-like
      patterns).
    - `example`, `cue`, `correct_answer` and each item in `alt_answers` must be a
      single line.
    - If there are alternative valid sentences (different particles, kanji vs
      kana, polite vs plain form), include them in `alt_answers`.
    - If the image contains no such exercise, return {"example": "", "sub_questions": []}.
    """
  end

  defp get_api_key do
    Application.get_env(:medoru, :openai_api_key) ||
      System.get_env("OPENAI_API_KEY") ||
      ""
  end
end
