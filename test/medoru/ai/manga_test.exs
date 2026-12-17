defmodule Medoru.AI.MangaTest do
  use ExUnit.Case, async: false

  alias Medoru.AI.Manga

  # Minimal JPEG header with an SOF0 segment declaring 80x100 pixels.
  @dummy_jpeg <<0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x64, 0x00, 0x50, 0xFF, 0xD9>>

  defp image_path do
    path = Path.join(System.tmp_dir!(), "manga_test_#{System.unique_integer([:positive])}.jpg")
    File.write!(path, @dummy_jpeg)
    on_exit(fn -> File.rm(path) end)
    path
  end

  describe "extract_blocks/2" do
    test "returns error when API key is not configured" do
      without_api_key(fn ->
        assert {:error, message} = Manga.extract_blocks(image_path())
        assert message =~ "API key is not configured"
      end)
    end

    test "returns error when image file does not exist" do
      with_api_key(fn ->
        assert {:error, _} = Manga.extract_blocks("/nonexistent/manga.jpg")
      end)
    end

    test "returns normalized blocks with float boxes" do
      with_api_key(fn ->
        response = %{
          "choices" => [
            %{
              "message" => %{
                "content" =>
                  Jason.encode!(%{
                    "blocks" => [
                      %{
                        "id" => 1,
                        "text" => "おはよう",
                        "box" => %{"x" => 40, "y" => 25, "w" => 24, "h" => 10},
                        "vertical" => false
                      },
                      %{
                        "id" => 2.0,
                        "text" => "縦書きのテキスト",
                        "box" => %{"x" => 0, "y" => 100, "w" => 80, "h" => 0},
                        "vertical" => true
                      }
                    ]
                  })
              }
            }
          ]
        }

        Req.Test.stub(Manga, fn conn -> Req.Test.json(conn, response) end)

        assert {:ok, %{"blocks" => blocks}} =
                 Manga.extract_blocks(image_path(), req_opts: [plug: {Req.Test, Manga}])

        assert [b1, b2] = blocks
        assert b1["id"] == 1
        assert b1["text"] == "おはよう"
        assert b1["box"] == %{"x" => 0.5, "y" => 0.25, "w" => 0.3, "h" => 0.1}
        assert is_float(b1["box"]["x"])
        assert b1["vertical"] == false

        # Integer coords and float ids are coerced.
        assert b2["id"] == 2
        assert b2["box"] == %{"x" => 0.0, "y" => 1.0, "w" => 1.0, "h" => 0.0}
        assert b2["vertical"] == true
      end)
    end

    test "handles markdown code block wrapper in the response" do
      with_api_key(fn ->
        content = "```json\n{\"blocks\": []}\n```"

        response = %{"choices" => [%{"message" => %{"content" => content}}]}

        Req.Test.stub(Manga, fn conn -> Req.Test.json(conn, response) end)

        assert {:ok, %{"blocks" => []}} =
                 Manga.extract_blocks(image_path(), req_opts: [plug: {Req.Test, Manga}])
      end)
    end

    test "returns invalid_response when coordinates are out of range" do
      with_api_key(fn ->
        response = %{
          "choices" => [
            %{
              "message" => %{
                "content" =>
                  Jason.encode!(%{
                    "blocks" => [
                      %{
                        "id" => 1,
                        "text" => "あ",
                        "box" => %{"x" => 120, "y" => 20, "w" => 24, "h" => 10},
                        "vertical" => false
                      }
                    ]
                  })
              }
            }
          ]
        }

        Req.Test.stub(Manga, fn conn -> Req.Test.json(conn, response) end)

        assert {:error, :invalid_response} =
                 Manga.extract_blocks(image_path(), req_opts: [plug: {Req.Test, Manga}])
      end)
    end

    test "returns invalid_response when box coordinates are missing or not numbers" do
      with_api_key(fn ->
        response = %{
          "choices" => [
            %{
              "message" => %{
                "content" =>
                  Jason.encode!(%{
                    "blocks" => [
                      %{
                        "id" => 1,
                        "text" => "あ",
                        "box" => %{"x" => "left", "y" => 20, "w" => 24},
                        "vertical" => false
                      }
                    ]
                  })
              }
            }
          ]
        }

        Req.Test.stub(Manga, fn conn -> Req.Test.json(conn, response) end)

        assert {:error, :invalid_response} =
                 Manga.extract_blocks(image_path(), req_opts: [plug: {Req.Test, Manga}])
      end)
    end

    test "returns invalid_response when the JSON structure is wrong" do
      with_api_key(fn ->
        response = %{"choices" => [%{"message" => %{"content" => Jason.encode!(["nope"])}}]}

        Req.Test.stub(Manga, fn conn -> Req.Test.json(conn, response) end)

        assert {:error, :invalid_response} =
                 Manga.extract_blocks(image_path(), req_opts: [plug: {Req.Test, Manga}])
      end)
    end

    test "returns error string on API error status" do
      with_api_key(fn ->
        Req.Test.stub(Manga, fn conn ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(500, Jason.encode!(%{"error" => %{"message" => "boom"}}))
        end)

        assert {:error, "boom"} =
                 Manga.extract_blocks(image_path(), req_opts: [plug: {Req.Test, Manga}])
      end)
    end
  end

  describe "translate_block/3" do
    test "returns error when API key is not configured" do
      without_api_key(fn ->
        assert {:error, message} = Manga.translate_block("こんにちは", %{})
        assert message =~ "API key is not configured"
      end)
    end

    test "translates a block and returns the text only" do
      with_api_key(fn ->
        response = %{
          "choices" => [%{"message" => %{"content" => "  Good morning!  \n"}}]
        }

        Req.Test.stub(Manga, fn conn -> Req.Test.json(conn, response) end)

        assert {:ok, "Good morning!"} =
                 Manga.translate_block("おはよう", %{}, req_opts: [plug: {Req.Test, Manga}])
      end)
    end

    test "includes volume/page descriptions and neighbors in the prompt when present" do
      with_api_key(fn ->
        test_pid = self()

        response = %{"choices" => [%{"message" => %{"content" => "Yes."}}]}

        Req.Test.stub(Manga, fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_pid, {:request_body, Jason.decode!(body)})
          Req.Test.json(conn, response)
        end)

        context = %{
          volume_description: "A high school romance story.",
          page_description: "The main characters meet on a rooftop.",
          neighbors: ["先輩!", "どうしてここに?"]
        }

        assert {:ok, "Yes."} =
                 Manga.translate_block("会いたかった", context, req_opts: [plug: {Req.Test, Manga}])

        assert_received {:request_body, body}
        messages = body["messages"]
        prompt = Enum.find_value(messages, fn m -> m["role"] == "user" && m["content"] end)

        assert prompt =~ "会いたかった"
        assert prompt =~ "Volume context: A high school romance story."
        assert prompt =~ "Page context: The main characters meet on a rooftop."
        assert prompt =~ "- 先輩!"
        assert prompt =~ "- どうしてここに?"
      end)
    end

    test "omits nil and empty context parts from the prompt" do
      with_api_key(fn ->
        test_pid = self()

        response = %{"choices" => [%{"message" => %{"content" => "Hi."}}]}

        Req.Test.stub(Manga, fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_pid, {:request_body, Jason.decode!(body)})
          Req.Test.json(conn, response)
        end)

        context = %{volume_description: nil, page_description: "", neighbors: []}

        assert {:ok, "Hi."} =
                 Manga.translate_block("よろしく", context, req_opts: [plug: {Req.Test, Manga}])

        assert_received {:request_body, body}
        prompt = get_in(body, ["messages", Access.at(1), "content"])

        assert prompt =~ "よろしく"
        refute prompt =~ "Volume context"
        refute prompt =~ "Page context"
        refute prompt =~ "Neighboring blocks"
      end)
    end

    test "targets the requested locale in the system message" do
      with_api_key(fn ->
        test_pid = self()

        response = %{"choices" => [%{"message" => %{"content" => "Здравей."}}]}

        Req.Test.stub(Manga, fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_pid, {:request_body, Jason.decode!(body)})
          Req.Test.json(conn, response)
        end)

        assert {:ok, "Здравей."} =
                 Manga.translate_block("よろしく", %{},
                   req_opts: [plug: {Req.Test, Manga}],
                   target_locale: "bg"
                 )

        assert_received {:request_body, body}
        system = get_in(body, ["messages", Access.at(0), "content"])
        user_prompt = get_in(body, ["messages", Access.at(1), "content"])

        assert system =~ "Japanese to Bulgarian"
        refute system =~ "Japanese to English"
        assert user_prompt =~ "fluent Bulgarian"
        assert user_prompt =~ "Reply in Bulgarian only"
      end)
    end

    test "returns error on unexpected response format" do
      with_api_key(fn ->
        Req.Test.stub(Manga, fn conn -> Req.Test.json(conn, %{"unexpected" => true}) end)

        assert {:error, message} =
                 Manga.translate_block("テスト", %{}, req_opts: [plug: {Req.Test, Manga}])

        assert message =~ "Unexpected response format"
      end)
    end
  end

  defp without_api_key(fun) do
    original = Application.get_env(:medoru, :openai_api_key)
    Application.put_env(:medoru, :openai_api_key, nil)

    try do
      fun.()
    after
      Application.put_env(:medoru, :openai_api_key, original)
    end
  end

  defp with_api_key(fun) do
    original = Application.get_env(:medoru, :openai_api_key)
    Application.put_env(:medoru, :openai_api_key, "test-key")

    try do
      fun.()
    after
      Application.put_env(:medoru, :openai_api_key, original)
    end
  end
end
