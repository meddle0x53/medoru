defmodule MedoruWeb.MangaLiveTest do
  use MedoruWeb.ConnCase

  import Phoenix.LiveViewTest
  import Medoru.AccountsFixtures

  alias Medoru.Manga
  alias Medoru.AI.Manga, as: AIManga

  @png_base64 "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

  # Stubs the OpenAI extraction call the volume LiveView makes, returning the
  # given block map JSON. Also provides the API key extract_blocks requires.
  defp stub_extraction(blocks_json) do
    old_key = Application.get_env(:medoru, :openai_api_key)
    old_opts = Application.get_env(:medoru, :manga_extract_req_opts)
    Application.put_env(:medoru, :openai_api_key, "test-key")
    Application.put_env(:medoru, :manga_extract_req_opts, plug: {Req.Test, AIManga})

    Req.Test.stub(AIManga, fn conn ->
      Req.Test.json(conn, %{"choices" => [%{"message" => %{"content" => blocks_json}}]})
    end)

    on_exit(fn ->
      Application.put_env(:medoru, :openai_api_key, old_key)
      if old_opts, do: Application.put_env(:medoru, :manga_extract_req_opts, old_opts)
    end)
  end

  @one_block Jason.encode!(%{
               "blocks" => [
                 %{
                   "id" => 1,
                   "text" => "konnichiwa",
                   "box" => %{"x" => 0.1, "y" => 0.2, "w" => 0.3, "h" => 0.1},
                   "vertical" => false
                 }
               ]
             })

  defp png_data_url, do: "data:image/png;base64,#{@png_base64}"

  # Creates a page whose image actually exists on disk (extraction reads the file).
  defp create_page_with_file(volume, filename \\ "page.png") do
    image_path = "/uploads/manga/#{filename}"
    disk_path = Path.join(Application.get_env(:medoru, :uploads_dir), "manga/#{filename}")
    File.mkdir_p!(Path.dirname(disk_path))
    File.write!(disk_path, Base.decode64!(@png_base64))
    on_exit(fn -> File.rm(disk_path) end)

    {:ok, page} = Manga.create_page(volume.id, %{image_path: image_path, position: 1})
    page
  end

  describe "Index" do
    test "renders for logged-in users", %{conn: conn} do
      user = user_fixture()
      conn = log_in_user(conn, user)

      {:ok, _view, html} = live(conn, ~p"/manga")

      assert html =~ "Manga"
    end

    test "redirects anonymous users", %{conn: conn} do
      {:error, {:redirect, %{to: _to}}} = live(conn, ~p"/manga")
    end

    test "lists collections and creates a new one", %{conn: conn} do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My Series"})
      conn = log_in_user(conn, user)

      {:ok, view, html} = live(conn, ~p"/manga")
      assert html =~ "My Series"

      view
      |> form("#collection-form", %{"manga_collection" => %{title: "New Series"}})
      |> render_submit()

      assert Manga.list_collections(user.id) |> Enum.map(& &1.title) |> Enum.sort() ==
               ["My Series", "New Series"]

      assert collection.title == "My Series"
    end

    test "deletes a collection", %{conn: conn} do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "To Delete"})
      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/manga")

      view
      |> element(~s{button[phx-click="delete"][phx-value-id="#{collection.id}"]})
      |> render_click()

      assert Manga.list_collections(user.id) == []
    end

    test "edits a collection title and description", %{conn: conn} do
      user = user_fixture()

      {:ok, collection} =
        Manga.create_collection(user.id, %{title: "Old Title", description: "Old desc"})

      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/manga")

      view
      |> element(~s{button[phx-click="edit"][phx-value-id="#{collection.id}"]})
      |> render_click()

      view
      |> form("#collection-edit-form", %{
        "manga_collection" => %{title: "New Title", description: "New desc"}
      })
      |> render_submit()

      {:ok, updated} = Manga.get_user_collection(user.id, collection.id)
      assert updated.title == "New Title"
      assert updated.description == "New desc"
      assert render(view) =~ "New Title"
    end
  end

  describe "CollectionLive.Show" do
    test "shows volumes and creates one with description", %{conn: conn} do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "Series"})
      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/manga/collections/#{collection.id}")

      view
      |> form("#volume-form", %{
        "manga_volume" => %{title: "Vol 1", description: "First vol"}
      })
      |> render_submit()

      volumes = Manga.list_volumes(collection.id)
      assert [%{title: "Vol 1", description: "First vol", position: 1}] = volumes
    end

    test "redirects when collection belongs to another user", %{conn: conn} do
      user = user_fixture()
      other = user_fixture()
      {:ok, collection} = Manga.create_collection(other.id, %{title: "Secret"})
      conn = log_in_user(conn, user)

      assert {:error, {:redirect, %{to: _to}}} =
               live(conn, ~p"/manga/collections/#{collection.id}")
    end

    test "moving a volume down swaps positions with the next volume", %{conn: conn} do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "Series"})
      {:ok, v1} = Manga.create_volume(collection.id, %{title: "Vol 1", position: 1})
      {:ok, v2} = Manga.create_volume(collection.id, %{title: "Vol 2", position: 2})
      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/manga/collections/#{collection.id}")

      view
      |> element(~s{button[phx-click="move"][phx-value-id="#{v1.id}"][phx-value-dir="down"]})
      |> render_click()

      volumes = Manga.list_volumes(collection.id)
      assert Enum.map(volumes, &{&1.id, &1.position}) == [{v2.id, 1}, {v1.id, 2}]

      # moving the first volume up is a no-op
      view
      |> element(~s{button[phx-click="move"][phx-value-id="#{v2.id}"][phx-value-dir="up"]})
      |> render_click()

      assert Enum.map(Manga.list_volumes(collection.id), &{&1.id, &1.position}) ==
               [{v2.id, 1}, {v1.id, 2}]
    end
  end

  describe "VolumeLive.Show" do
    setup %{conn: conn} do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "Series"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})
      %{user: user, collection: collection, volume: volume, conn: log_in_user(conn, user)}
    end

    test "uploads pages and auto-increments positions", %{conn: conn, volume: volume} do
      {:ok, view, _html} = live(conn, ~p"/manga/volumes/#{volume.id}")

      view
      |> render_hook("upload_pages", %{"data_urls" => [png_data_url(), png_data_url()]})

      pages = Manga.list_pages(volume.id)
      assert length(pages) == 2
      assert Enum.map(pages, & &1.position) == [1, 2]
      assert Enum.all?(pages, &String.starts_with?(&1.image_path, "/uploads/manga/"))
    end

    test "rejects invalid MIME on page upload", %{conn: conn, volume: volume} do
      {:ok, view, _html} = live(conn, ~p"/manga/volumes/#{volume.id}")

      html =
        view
        |> render_hook("upload_pages", %{"data_urls" => ["data:text/plain;base64,aGVsbG8="]})

      assert Manga.list_pages(volume.id) == []
      assert html =~ "Invalid image format"
    end

    test "extracts text via the AI extraction path", %{
      conn: conn,
      user: user,
      volume: volume
    } do
      stub_extraction(@one_block)

      page = create_page_with_file(volume, "extract_a.png")

      {:ok, view, _html} = live(conn, ~p"/manga/volumes/#{volume.id}")

      view
      |> element(~s{button[phx-value-id="#{page.id}"][phx-click="extract_with_ai"]})
      |> render_click()

      {:ok, updated} = Manga.get_user_page(user.id, page.id)
      assert [%{"id" => 1, "text" => "konnichiwa"}] = updated.ocr_text["blocks"]
    end

    test "re-extraction drops orphaned segments across locales", %{
      conn: conn,
      user: user,
      volume: volume
    } do
      stub_extraction(
        Jason.encode!(%{
          "blocks" => [
            %{
              "id" => 2,
              "text" => "ohayou",
              "box" => %{"x" => 0.1, "y" => 0.2, "w" => 0.3, "h" => 0.1},
              "vertical" => false
            },
            %{
              "id" => 3,
              "text" => "oyasumi",
              "box" => %{"x" => 0.1, "y" => 0.5, "w" => 0.3, "h" => 0.1},
              "vertical" => false
            }
          ]
        })
      )

      page = create_page_with_file(volume, "re.png")

      for locale <- ["en", "bg"] do
        {:ok, _} =
          Manga.upsert_translation(page.id, locale, %{
            "1" => %{"text" => "hello"},
            "3" => %{"text" => "good night"}
          })
      end

      {:ok, view, _html} = live(conn, ~p"/manga/volumes/#{volume.id}")

      view
      |> element(~s{button[phx-value-id="#{page.id}"][phx-click="extract_with_ai"]})
      |> render_click()

      {:ok, page} = Manga.get_user_page(user.id, page.id)
      assert Enum.map(page.ocr_text["blocks"], & &1["id"]) == [2, 3]

      for locale <- ["en", "bg"] do
        {:ok, translation} = Manga.get_translation(page.id, locale)
        assert translation.segments == %{"3" => %{"text" => "good night"}}
      end
    end

    test "redirects when volume belongs to another user", %{conn: _conn, volume: volume} do
      other = user_fixture()
      conn = log_in_user(build_conn(), other)
      assert {:error, {:redirect, %{to: _to}}} = live(conn, ~p"/manga/volumes/#{volume.id}")
    end

    test "moving a page up swaps positions with the previous page", %{
      conn: conn,
      volume: volume
    } do
      {:ok, p1} =
        Manga.create_page(volume.id, %{image_path: "/uploads/manga/a.png", position: 1})

      {:ok, p2} =
        Manga.create_page(volume.id, %{image_path: "/uploads/manga/b.png", position: 2})

      {:ok, view, _html} = live(conn, ~p"/manga/volumes/#{volume.id}")

      view
      |> element(~s{button[phx-click="move_page"][phx-value-id="#{p2.id}"][phx-value-dir="up"]})
      |> render_click()

      pages = Manga.list_pages(volume.id)
      assert Map.new(pages, &{&1.id, &1.position}) == Map.new([{p1.id, 2}, {p2.id, 1}])

      # moving the first page up is a no-op
      view
      |> element(~s{button[phx-click="move_page"][phx-value-id="#{p2.id}"][phx-value-dir="up"]})
      |> render_click()

      pages = Manga.list_pages(volume.id)
      assert Map.new(pages, &{&1.id, &1.position}) == Map.new([{p1.id, 2}, {p2.id, 1}])
      assert Enum.map(pages, & &1.id) == [p2.id, p1.id]
    end

    test "renders the Extract text button when the AI gate is open", %{
      conn: conn,
      volume: volume
    } do
      {:ok, _page} =
        Manga.create_page(volume.id, %{image_path: "/uploads/manga/ai.png", position: 1})

      {:ok, _view, html} = live(conn, ~p"/manga/volumes/#{volume.id}")

      assert html =~ "Extract text"
      assert html =~ ~s{phx-click="extract_with_ai"}
    end

    test "warns when extraction finds no text", %{conn: conn, volume: volume} do
      stub_extraction(Jason.encode!(%{"blocks" => []}))

      page = create_page_with_file(volume, "empty.png")

      {:ok, view, _html} = live(conn, ~p"/manga/volumes/#{volume.id}")

      html =
        view
        |> element(~s{button[phx-value-id="#{page.id}"][phx-click="extract_with_ai"]})
        |> render_click()

      assert html =~ "No text found in this image"
    end
  end
end
