defmodule Medoru.AI.Manga do
  @moduledoc """
  Extracts and translates text blocks from manga page images using OpenAI's
  Vision API.

  `extract_blocks/2` sends a manga page image to the vision model and returns
  text blocks with normalized (0-1) bounding boxes. `translate_block/3`
  translates a single block's text to English using optional volume/page
  descriptions and neighboring blocks as context.
  """

  @openai_chat_url "https://api.openai.com/v1/chat/completions"

  @extraction_prompt """
  You are analyzing a page from a Japanese manga. Your most important task is
  to report PRECISE bounding boxes for the text.

  The image is %{width} pixels wide and %{height} pixels tall. Give all
  coordinates in PIXELS as integers measured from the image's top-left corner
  (x grows to the right, y grows downward).

  Identify every distinct text block (speech bubbles, thought bubbles,
  narration boxes, sound effects, and small captions) that contains readable
  Japanese text.

  Return ONLY a JSON object with this exact structure:
  {"blocks": [{"id": 1, "text": "...", "box": {"x": 100, "y": 200, "w": 300, "h": 80}, "vertical": false}]}

  Rules:
  - "id": a unique integer per block, in reading order (top-to-bottom, right-to-left for vertical text).
  - "text": the exact Japanese text as it appears, preserving line breaks.
  - "box": must TIGHTLY bound the actual TEXT GLYPHS only — not the whole
    speech bubble, not the panel, not the character.
  - "x", "y": top-left corner of the text area in pixels. "w", "h": its width
    and height in pixels. x >= 0, y >= 0, x + w <= %{width}, y + h <= %{height}.
  - "vertical": true when the text is written vertically (top-to-bottom columns).
  - Do not translate anything. Return only the JSON object, no markdown, no explanations.
  """

  @doc """
  Extracts text blocks from a manga page image file.

  ## Options

    * `:model` - OpenAI model to use. Defaults to the configured model or "gpt-4o-mini".
    * `:req_opts` - Extra options passed to `Req.post` (useful for testing).

  ## Returns

    * `{:ok, %{"blocks" => [map]}} - Blocks with string keys, float-normalized boxes
    * `{:error, :invalid_response}` - The model returned data that does not match
      the block contract (missing fields, non-numeric or out-of-range coordinates)
    * `{:error, String.t()}` - API or parsing error message
  """
  def extract_blocks(image_path, opts \\ []) do
    model = Keyword.get(opts, :model, default_model())
    api_key = api_key()
    req_opts = Keyword.get(opts, :req_opts, [])

    if is_nil(api_key) or api_key == "" do
      {:error, "OpenAI API key is not configured. Set OPENAI_API_KEY environment variable."}
    else
      with {:ok, image_binary} <- File.read(image_path),
           base64_image <- Base.encode64(image_binary),
           mime_type <- detect_mime_type(image_binary),
           data_url <- "data:#{mime_type};base64,#{base64_image}",
           {:ok, width, height} <- image_dimensions(image_binary, mime_type) do
        prompt = String.replace(@extraction_prompt, "%{width}", Integer.to_string(width))
        prompt = String.replace(prompt, "%{height}", Integer.to_string(height))
        call_extraction_api(data_url, prompt, {width, height}, model, api_key, req_opts)
      else
        {:error, reason} when is_binary(reason) -> {:error, reason}
        _ -> {:error, :invalid_response}
      end
    end
  end

  defp image_dimensions(<<0x89, "PNG\r\n\x1a\n", _::binary-8, w::32, h::32, _::binary>>, _mime),
    do: {:ok, w, h}

  defp image_dimensions(binary, "image/jpeg"), do: jpeg_dimensions(binary)

  defp image_dimensions(_, _), do: {:error, "Unsupported image format for extraction."}

  defp jpeg_dimensions(<<0xFF, 0xD8, rest::binary>>), do: jpeg_dimensions(rest)

  defp jpeg_dimensions(<<>>), do: {:error, "Could not read JPEG dimensions."}

  defp jpeg_dimensions(<<0xFF, marker, rest::binary>>)
       when marker in [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7] do
    case rest do
      <<_len::16, _precision, h::16, w::16, _::binary>> -> {:ok, w, h}
      _ -> {:error, "Could not read JPEG dimensions."}
    end
  end

  defp jpeg_dimensions(<<0xFF, _marker, len::16, rest::binary>>) when len >= 2 do
    skip = len - 2

    if byte_size(rest) >= skip do
      <<_skipped::binary-size(skip), next::binary>> = rest
      jpeg_dimensions(next)
    else
      {:error, "Could not read JPEG dimensions."}
    end
  end

  defp jpeg_dimensions(<<_byte, rest::binary>>), do: jpeg_dimensions(rest)

  @doc """
  Translates a single manga text block to the target locale.

  The `context` map may contain `:volume_description`, `:page_description`
  (strings or nil) and `:neighbors` (list of strings). Nil or empty context
  parts are omitted from the prompt entirely.

  ## Options

    * `:model` - OpenAI model to use. Defaults to the configured model or "gpt-4o-mini".
    * `:req_opts` - Extra options passed to `Req.post` (useful for testing).
    * `:target_locale` - "en" (default), "bg", or "ja" — the language the
      translation is returned in.

  ## Returns

    * `{:ok, String.t()}` - The translated text only
    * `{:error, String.t()}` - API or parsing error message
  """
  def translate_block(block_text, context, opts \\ []) do
    model = Keyword.get(opts, :model, default_model())
    api_key = api_key()
    req_opts = Keyword.get(opts, :req_opts, [])
    target_locale = Keyword.get(opts, :target_locale, "en")

    if is_nil(api_key) or api_key == "" do
      {:error, "OpenAI API key is not configured. Set OPENAI_API_KEY environment variable."}
    else
      prompt = build_translation_prompt(block_text, context, target_locale)
      call_translation_api(prompt, target_locale, model, api_key, req_opts)
    end
  end

  defp target_language("bg"), do: "Bulgarian"
  defp target_language("ja"), do: "Japanese"
  defp target_language(_), do: "English"

  defp build_translation_prompt(block_text, context, target_locale) do
    language = target_language(target_locale)
    volume_description = Map.get(context, :volume_description)
    page_description = Map.get(context, :page_description)
    neighbors = Map.get(context, :neighbors) || []

    sections = []

    sections =
      if is_binary(volume_description) and volume_description != "" do
        ["Volume context: #{volume_description}" | sections]
      else
        sections
      end

    sections =
      if is_binary(page_description) and page_description != "" do
        ["Page context: #{page_description}" | sections]
      else
        sections
      end

    sections =
      if is_list(neighbors) and neighbors != [] do
        neighbor_lines = Enum.map_join(neighbors, "\n", &"- #{&1}")
        ["Neighboring blocks:\n#{neighbor_lines}" | sections]
      else
        sections
      end

    context_section =
      case Enum.reverse(sections) do
        [] -> ""
        parts -> "\n\n" <> Enum.join(parts, "\n\n")
      end

    """
    Translate the following Japanese manga text into natural, fluent #{language}.
    Reply in #{language} only — do not use any other language.

    Rules:
    - Return ONLY the translated text, no explanations, no notes, no quotation marks.
    - Preserve the tone (casual, formal, shouting, whispering, etc.).
    - Sound effects (onomatopoeia) should be translated to a natural #{language} equivalent.

    Japanese text:
    #{block_text}#{context_section}
    """
  end

  defp call_extraction_api(data_url, prompt, dims, model, api_key, req_opts) do
    body = %{
      model: model,
      messages: [
        %{
          role: "user",
          content: [
            %{type: "text", text: prompt},
            %{type: "image_url", image_url: %{url: data_url, detail: "high"}}
          ]
        }
      ],
      response_format: %{type: "json_object"},
      temperature: 0.1
    }

    opts =
      [
        headers: [{"authorization", "Bearer #{api_key}"}],
        json: body,
        receive_timeout: 60_000
      ] ++ req_opts

    case Req.post(@openai_chat_url, opts) do
      {:ok, %{status: 200, body: response_body}} ->
        parse_extraction_response(response_body, dims)

      {:ok, %{status: status, body: response_body}} when is_map(response_body) ->
        error_message =
          get_in(response_body, ["error", "message"]) || "OpenAI API returned status #{status}"

        {:error, error_message}

      {:ok, %{status: status}} ->
        {:error, "OpenAI API returned status #{status}"}

      {:error, exception} ->
        {:error, "Request failed: #{Exception.message(exception)}"}
    end
  end

  defp parse_extraction_response(
         %{"choices" => [%{"message" => %{"content" => content}} | _]},
         dims
       )
       when is_binary(content) do
    with {:ok, data} <- decode_json_content(content),
         {:ok, blocks} <- validate_blocks(data, dims) do
      {:ok, %{"blocks" => blocks}}
    end
  end

  defp parse_extraction_response(_, _dims),
    do: {:error, "Unexpected response format from OpenAI API"}

  defp decode_json_content(content) do
    json_text = extract_json_from_text(content)

    case Jason.decode(json_text) do
      {:ok, data} when is_map(data) ->
        {:ok, data}

      {:ok, _} ->
        {:error, :invalid_response}

      {:error, decode_error} ->
        {:error, "Failed to parse OpenAI response: #{Exception.message(decode_error)}"}
    end
  end

  defp extract_json_from_text(text) do
    text = String.trim(text)

    case Regex.run(~r/```(?:json)?\s*([\s\S]*?)\s*```/, text) do
      [_, inner] -> String.trim(inner)
      _ -> text
    end
  end

  defp validate_blocks(%{"blocks" => blocks}, {width, height}) when is_list(blocks) do
    if blocks == [] do
      {:ok, []}
    else
      blocks
      |> Enum.reduce_while({:ok, []}, fn block, {:ok, acc} ->
        case validate_block(block, width, height) do
          {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)
      |> case do
        {:ok, acc} -> {:ok, Enum.reverse(acc)}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp validate_blocks(_, _), do: {:error, :invalid_response}

  defp validate_block(block, width, height) when is_map(block) do
    with {:ok, id} <- validate_id(block),
         {:ok, text} <- validate_text(block),
         {:ok, box} <- validate_box(block, width, height),
         {:ok, vertical} <- validate_vertical(block) do
      {:ok, %{"id" => id, "text" => text, "box" => box, "vertical" => vertical}}
    end
  end

  defp validate_block(_, _, _), do: {:error, :invalid_response}

  defp validate_id(%{"id" => id}) when is_integer(id), do: {:ok, id}

  defp validate_id(%{"id" => id}) when is_float(id) and id == trunc(id), do: {:ok, trunc(id)}

  defp validate_id(_), do: {:error, :invalid_response}

  defp validate_text(%{"text" => text}) when is_binary(text), do: {:ok, text}
  defp validate_text(_), do: {:error, :invalid_response}

  defp validate_box(%{"box" => box}, width, height) when is_map(box) do
    with {:ok, x} <- validate_coord(box, "x", width),
         {:ok, y} <- validate_coord(box, "y", height),
         {:ok, w} <- validate_coord(box, "w", width),
         {:ok, h} <- validate_coord(box, "h", height) do
      {:ok, %{"x" => x, "y" => y, "w" => w, "h" => h}}
    end
  end

  defp validate_box(_, _, _), do: {:error, :invalid_response}

  defp validate_coord(box, key, size) do
    case box do
      %{^key => value} when is_number(value) ->
        normalized = value / size * 1.0

        if normalized >= 0.0 and normalized <= 1.0 do
          {:ok, Float.round(normalized, 4)}
        else
          {:error, :invalid_response}
        end

      _ ->
        {:error, :invalid_response}
    end
  end

  defp validate_vertical(%{"vertical" => vertical}) when is_boolean(vertical), do: {:ok, vertical}

  defp validate_vertical(%{"vertical" => _}), do: {:error, :invalid_response}

  defp validate_vertical(_), do: {:ok, false}

  defp call_translation_api(prompt, target_locale, model, api_key, req_opts) do
    body = %{
      model: model,
      messages: [
        %{
          role: "system",
          content:
            "You are a professional Japanese to #{target_language(target_locale)} manga translator."
        },
        %{role: "user", content: prompt}
      ],
      temperature: 0.3
    }

    opts =
      [
        headers: [{"authorization", "Bearer #{api_key}"}],
        json: body,
        receive_timeout: 30_000
      ] ++ req_opts

    case Req.post(@openai_chat_url, opts) do
      {:ok, %{status: 200, body: response_body}} ->
        parse_translation_response(response_body)

      {:ok, %{status: status, body: response_body}} when is_map(response_body) ->
        error_message =
          get_in(response_body, ["error", "message"]) || "OpenAI API returned status #{status}"

        {:error, error_message}

      {:ok, %{status: status}} ->
        {:error, "OpenAI API returned status #{status}"}

      {:error, exception} ->
        {:error, "Request failed: #{Exception.message(exception)}"}
    end
  end

  defp parse_translation_response(%{"choices" => [%{"message" => %{"content" => content}} | _]})
       when is_binary(content) do
    translated = String.trim(content)

    if translated == "" do
      {:error, "OpenAI returned empty translation"}
    else
      {:ok, translated}
    end
  end

  defp parse_translation_response(_), do: {:error, "Unexpected response format from OpenAI API"}

  defp detect_mime_type(<<0x89, 0x50, 0x4E, 0x47, _::binary>>), do: "image/png"
  defp detect_mime_type(<<0xFF, 0xD8, _::binary>>), do: "image/jpeg"
  defp detect_mime_type(<<0x52, 0x49, 0x46, 0x46, _::binary>>), do: "image/webp"
  defp detect_mime_type(_), do: "image/jpeg"

  defp default_model do
    Application.get_env(:medoru, :openai_model, "gpt-4o-mini")
  end

  defp api_key do
    Application.get_env(:medoru, :openai_api_key)
  end
end
