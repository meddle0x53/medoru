defmodule MedoruWeb.MangaPageLiveTest do
  use MedoruWeb.ConnCase

  import Phoenix.LiveViewTest
  import Medoru.AccountsFixtures

  alias Medoru.AI.Manga, as: AIManga
  alias Medoru.AI.Quota
  alias Medoru.Manga

  @png_base64 "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

  defp setup_page(user) do
    {:ok, collection} = Manga.create_collection(user.id, %{title: "Series"})
    {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1", description: "A story"})

    {:ok, page} =
      Manga.create_page(volume.id, %{
        image_path: "/uploads/manga/#{user.id}/page.png",
        position: 1,
        ocr_text: %{
          "blocks" => [
            %{
              "id" => 1,
              "text" => "konnichiwa",
              "box" => %{"x" => 0.1, "y" => 0.2, "w" => 0.3, "h" => 0.1},
              "vertical" => false
            },
            %{
              "id" => 2,
              "text" => "oyasuminasai",
              "box" => %{"x" => 0.5, "y" => 0.6, "w" => 0.3, "h" => 0.1},
              "vertical" => false
            }
          ]
        }
      })

    {volume, page}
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

  defp with_translate_stub(fun) do
    original = Application.get_env(:medoru, :manga_translate_req_opts)

    Application.put_env(
      :medoru,
      :manga_translate_req_opts,
      plug: {Req.Test, AIManga}
    )

    try do
      fun.()
    after
      if original,
        do: Application.put_env(:medoru, :manga_translate_req_opts, original),
        else: Application.delete_env(:medoru, :manga_translate_req_opts)
    end
  end

  test "renders the page with OCR block overlays", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, _view, html} = live(conn, ~p"/manga/pages/#{page.id}")

    assert html =~ "konnichiwa"
    assert html =~ "oyasuminasai"
    assert html =~ page.image_path
    assert html =~ ~s{id="block-1"}
  end

  test "text panel toggles and lists extracted blocks", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    html =
      view
      |> element(~s{button[phx-click="toggle_text_panel"]})
      |> render_click()

    assert html =~ "konnichiwa"
    assert html =~ "oyasuminasai"

    empty_user = user_fixture()
    {:ok, collection} = Manga.create_collection(empty_user.id, %{title: "Empty"})
    {:ok, volume} = Manga.create_volume(collection.id, %{title: "V"})

    {:ok, empty_page} =
      Manga.create_page(volume.id, %{image_path: "/uploads/manga/x.png", position: 1})

    empty_conn = log_in_user(Phoenix.ConnTest.build_conn(), empty_user)
    {:ok, view, _html} = live(empty_conn, ~p"/manga/pages/#{empty_page.id}")

    html =
      view
      |> element(~s{button[phx-click="toggle_text_panel"]})
      |> render_click()

    assert html =~ "No text extracted yet"
  end

  test "text-on-image toggle renders block text and prefers segments", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)

    {:ok, _} =
      Manga.upsert_translation(page.id, "en", %{
        1 => %{"text" => "hello there", "source" => "user"}
      })

    conn = log_in_user(conn, user)
    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    html =
      view
      |> element(~s{button[phx-click="toggle_text_on_image"]})
      |> render_click()

    assert html =~ "bg-white/90"
    assert html =~ "hello there"
    assert html =~ "oyasuminasai"
  end

  test "update_block_box persists the corrected box", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    render_click(view, "update_block_box", %{
      "block_id" => "1",
      "x" => "0.15",
      "y" => "0.25",
      "w" => "0.35",
      "h" => "0.15"
    })

    {:ok, updated} = Manga.get_user_page(user.id, page.id)
    [b1 | _] = updated.ocr_text["blocks"]
    assert b1["box"] == %{"x" => 0.15, "y" => 0.25, "w" => 0.35, "h" => 0.15}
    assert length(updated.ocr_text["blocks"]) == 2
  end

  test "update_block_box triggers a snapshot re-render when one exists", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    {:ok, page} = Manga.update_page(page, %{rendered_translations: %{"en" => "/uploads/x.png"}})
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    view
    |> render_click("update_block_box", %{
      "block_id" => "1",
      "x" => "0.15",
      "y" => "0.25",
      "w" => "0.35",
      "h" => "0.15"
    })

    assert_push_event(view, "manga:render_and_save", %{"locale" => "en"})
  end

  test "update_block_box rejects invalid coordinates", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    render_click(view, "update_block_box", %{
      "block_id" => "1",
      "x" => "2",
      "y" => "0.1",
      "w" => "0.3",
      "h" => "0.1"
    })

    {:ok, unchanged} = Manga.get_user_page(user.id, page.id)
    [b1 | _] = unchanged.ocr_text["blocks"]
    assert b1["box"] == %{"x" => 0.1, "y" => 0.2, "w" => 0.3, "h" => 0.1}
  end

  test "box editing mode toggles and exposes the resize affordance", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, html} = live(conn, ~p"/manga/pages/#{page.id}")
    assert html =~ "Edit boxes"
    assert html =~ ~s{data-boxes-editable="false"}
    refute html =~ "manga-block-resize"

    html =
      view
      |> element(~s{button[phx-click="toggle_box_editing"]})
      |> render_click()

    assert html =~ "Lock boxes"
    assert html =~ ~s{data-boxes-editable="true"}
    assert html =~ "manga-block-resize"
  end

  test "set_block_font_scale persists per-block font size", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    render_click(view, "set_block_font_scale", %{"block_id" => "1", "scale" => "1.5"})

    {:ok, updated} = Manga.get_user_page(user.id, page.id)
    [b1, b2] = updated.ocr_text["blocks"]
    assert b1["font_scale"] == 1.5
    refute Map.has_key?(b2, "font_scale")

    render_click(view, "set_block_font_scale", %{"block_id" => "1", "scale" => "9"})
    {:ok, unchanged} = Manga.get_user_page(user.id, page.id)
    assert hd(unchanged.ocr_text["blocks"])["font_scale"] == 1.5
  end

  test "translations render horizontal in LTR languages, original stays vertical", %{
    conn: conn
  } do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    Manga.update_page(page, %{
      ocr_text: %{
        "blocks" => [
          %{
            "id" => 1,
            "text" => "tateyamaka",
            "box" => %{"x" => 0.1, "y" => 0.2, "w" => 0.1, "h" => 0.3},
            "vertical" => true
          }
        ]
      }
    })

    {:ok, page} = Manga.get_user_page(user.id, page.id)
    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    html =
      view
      |> element(~s{button[phx-click="toggle_text_on_image"]})
      |> render_click()

    assert html =~ ~s{data-vertical="true"}
    assert html =~ "[writing-mode:vertical-rl]"

    render_click(view, "save_segment", %{
      "block_id" => "1",
      "text" => "hello",
      "locale" => "en"
    })

    view |> element(~s{button[phx-click="toggle_text_on_image"]}) |> render_click()
    html = view |> element(~s{button[phx-click="toggle_text_on_image"]}) |> render_click()

    assert html =~ ~s{data-vertical="false"}
    refute html =~ "[writing-mode:vertical-rl]"
  end

  test "redirects when the page belongs to another user", %{conn: conn} do
    user = user_fixture()
    other = user_fixture()
    {_volume, page} = setup_page(other)
    conn = log_in_user(conn, user)

    assert {:error, {:redirect, %{to: _to}}} = live(conn, ~p"/manga/pages/#{page.id}")
  end

  test "selecting a block shows the context menu with a word lookup link", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    html =
      view
      |> element(~s{#block-1[phx-click="select_block"]})
      |> render_click()

    assert html =~ "Look up"
    assert html =~ ~s{href="/words/konnichiwa"}
    assert html =~ ~s{target="_blank"}
    assert html =~ "AI translate"
  end

  test "saving a segment persists it and re-renders", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    view
    |> element("#block-1")
    |> render_click()

    view
    |> form("#segment-form", %{"block_id" => "1", "text" => "hello there"})
    |> render_submit()

    {:ok, translation} = Manga.get_translation(page.id, "en")
    assert translation.segments["1"] == %{"text" => "hello there", "source" => "user"}

    html = render(view)
    assert html =~ "hello there"
  end

  test "AI translate persists an ai-source segment and consumes quota on success", %{
    conn: conn
  } do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    with_api_key(fn ->
      with_translate_stub(fn ->
        Req.Test.stub(AIManga, fn conn ->
          Req.Test.json(conn, %{"choices" => [%{"message" => %{"content" => "good morning"}}]})
        end)

        {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

        view |> element("#block-1") |> render_click()

        view
        |> element(~s{button[phx-click="ai_translate_block"][phx-value-block_id="1"]})
        |> render_click()

        {:ok, translation} = Manga.get_translation(page.id, "en")
        assert translation.segments["1"] == %{"text" => "good morning", "source" => "ai"}

        assert Quota.usage_count(user) == 1
      end)
    end)
  end

  test "AI translate failure flashes an error and does not consume quota", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    with_api_key(fn ->
      with_translate_stub(fn ->
        Req.Test.stub(AIManga, fn conn ->
          Req.Test.json(conn, %{"error" => %{"message" => "boom"}})
        end)

        {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

        view |> element("#block-1") |> render_click()

        html =
          view
          |> element(~s{button[phx-click="ai_translate_block"][phx-value-block_id="1"]})
          |> render_click()

        assert html =~ "AI translation failed"
        assert {:error, :not_found} = Manga.get_translation(page.id, "en")
        assert Quota.usage_count(user) == 0
      end)
    end)
  end

  test "quota exceeded shows a flash and does not call the AI", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    original_quota = Application.get_env(:medoru, :ai_daily_quota)
    Application.put_env(:medoru, :ai_daily_quota, 0)

    try do
      {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

      view |> element("#block-1") |> render_click()

      html =
        view
        |> element(~s{button[phx-click="ai_translate_block"][phx-value-block_id="1"]})
        |> render_click()

      assert html =~ "quota exceeded"
      assert {:error, :not_found} = Manga.get_translation(page.id, "en")
    after
      Application.put_env(:medoru, :ai_daily_quota, original_quota)
    end
  end

  test "compare view shows original, user, and AI columns", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, _translation} =
      Manga.upsert_translation(page.id, "en", %{
        1 => %{"text" => "my version", "source" => "user"},
        2 => %{"text" => "ai version", "source" => "ai"}
      })

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    view |> element("#block-1") |> render_click()
    html = view |> element(~s{button[phx-click="toggle_compare"]}) |> render_click()

    assert html =~ "Original"
    assert html =~ "Your translation"
    assert html =~ "AI translation"
    assert html =~ "konnichiwa"
    assert html =~ "my version"
    assert html =~ "ai version"
  end

  test "locale switch shows the other locale's segments", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, _} =
      Manga.upsert_translation(page.id, "en", %{1 => %{"text" => "english", "source" => "user"}})

    {:ok, _} =
      Manga.upsert_translation(page.id, "bg", %{1 => %{"text" => "bulgarski", "source" => "user"}})

    {:ok, view, html} = live(conn, ~p"/manga/pages/#{page.id}")
    assert html =~ "english"

    html = view |> form("#locale-form", %{"locale" => "bg"}) |> render_change()

    assert html =~ "bulgarski"
    refute html =~ "english"
  end

  test "save_rendered writes the PNG and updates rendered_translations", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    uploads_dir = Application.get_env(:medoru, :uploads_dir)
    dest = Path.join([uploads_dir, "manga", user.id, "rendered", "#{page.id}-en.png"])
    on_exit(fn -> File.rm(dest) end)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    view
    |> render_hook("save_rendered", %{
      "locale" => "en",
      "data_url" => "data:image/png;base64,#{@png_base64}"
    })

    assert File.exists?(dest)

    {:ok, updated} = Manga.get_user_page(user.id, page.id)

    assert updated.rendered_translations["en"] ==
             "/uploads/manga/#{user.id}/rendered/#{page.id}-en.png"
  end

  test "saving a segment pushes render_and_save when a snapshot exists for the locale", %{
    conn: conn
  } do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    {:ok, page} = Manga.update_page(page, %{rendered_translations: %{"en" => "/uploads/x.png"}})
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    view |> element("#block-1") |> render_click()

    view
    |> form("#segment-form", %{"block_id" => "1", "text" => "updated text"})
    |> render_submit()

    assert_push_event(view, "manga:render_and_save", %{"locale" => "en"})
  end

  test "saving a segment does not push render_and_save without a snapshot", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    view |> element("#block-1") |> render_click()

    view
    |> form("#segment-form", %{"block_id" => "1", "text" => "updated text"})
    |> render_submit()

    refute_push_event(view, "manga:render_and_save", %{})
  end

  test "save_rendered rejects invalid data URLs", %{conn: conn} do
    user = user_fixture()
    {_volume, page} = setup_page(user)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manga/pages/#{page.id}")

    html =
      view
      |> render_hook("save_rendered", %{"locale" => "en", "data_url" => "not-a-data-url"})

    assert html =~ "Failed to save rendered translation"

    {:ok, updated} = Manga.get_user_page(user.id, page.id)
    assert updated.rendered_translations == %{}
  end
end
