defmodule Medoru.MangaTest do
  use Medoru.DataCase

  import Medoru.AccountsFixtures

  alias Medoru.Manga

  describe "collections" do
    test "list_collections/1 returns only the user's collections" do
      user = user_fixture()
      other = user_fixture()

      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, _} = Manga.create_collection(other.id, %{title: "Other manga"})

      assert Manga.list_collections(user.id) |> Enum.map(& &1.id) == [collection.id]
    end

    test "get_collection!/1 returns the collection" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})

      assert Manga.get_collection!(collection.id).id == collection.id
    end

    test "get_user_collection/2 returns the collection when owned" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})

      assert {:ok, fetched} = Manga.get_user_collection(user.id, collection.id)
      assert fetched.id == collection.id
    end

    test "get_user_collection/2 returns {:error, :not_found} for another user's collection" do
      user = user_fixture()
      other = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})

      assert {:error, :not_found} = Manga.get_user_collection(other.id, collection.id)
      assert {:error, :not_found} = Manga.get_user_collection(user.id, Ecto.UUID.generate())
    end

    test "create_collection/2 requires a title" do
      user = user_fixture()
      assert {:error, changeset} = Manga.create_collection(user.id, %{title: nil})
      assert %{title: ["can't be blank"]} = errors_on(changeset)
    end

    test "update_collection/2 updates the collection" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "Old"})

      assert {:ok, collection} = Manga.update_collection(collection, %{title: "New"})
      assert collection.title == "New"
    end

    test "delete_collection/1 removes the collection" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})

      assert {:ok, _} = Manga.delete_collection(collection)
      assert_raise Ecto.NoResultsError, fn -> Manga.get_collection!(collection.id) end
    end

    test "delete_collection/1 cascades volumes, pages, and translations" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})
      {:ok, page} = Manga.create_page(volume.id, %{image_path: "/img/1.png"})

      assert {:ok, _} =
               Manga.upsert_translation(page.id, "bg", %{
                 1 => %{"text" => "hello", "source" => "user"}
               })

      assert {:ok, _} = Manga.delete_collection(collection)

      assert Manga.list_volumes(collection.id) == []
      assert Manga.list_pages(volume.id) == []
      assert {:error, :not_found} = Manga.get_translation(page.id, "bg")
    end
  end

  describe "volumes" do
    test "list_volumes/1 returns volumes ordered by position" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})

      {:ok, v1} = Manga.create_volume(collection.id, %{title: "Second", position: 2})
      {:ok, v0} = Manga.create_volume(collection.id, %{title: "First", position: 1})

      assert Manga.list_volumes(collection.id) |> Enum.map(& &1.id) == [v0.id, v1.id]
    end

    test "get_user_volume/2 returns {:error, :not_found} for another user's volume" do
      user = user_fixture()
      other = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})

      assert {:ok, fetched} = Manga.get_user_volume(user.id, volume.id)
      assert fetched.id == volume.id
      assert {:error, :not_found} = Manga.get_user_volume(other.id, volume.id)
    end

    test "create_volume/2 requires a title" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})

      assert {:error, changeset} = Manga.create_volume(collection.id, %{title: nil})
      assert %{title: ["can't be blank"]} = errors_on(changeset)
    end

    test "update_volume/2 and delete_volume/1 work" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})

      assert {:ok, volume} = Manga.update_volume(volume, %{title: "Vol One"})
      assert volume.title == "Vol One"

      assert {:ok, _} = Manga.delete_volume(volume)
      assert Manga.list_volumes(collection.id) == []
    end

    test "delete_volume/1 cascades pages and translations" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})
      {:ok, page} = Manga.create_page(volume.id, %{image_path: "/img/1.png"})

      assert {:ok, _} =
               Manga.upsert_translation(page.id, "en", %{1 => %{"text" => "hi", "source" => "ai"}})

      assert {:ok, _} = Manga.delete_volume(volume)
      assert Manga.list_pages(volume.id) == []
      assert {:error, :not_found} = Manga.get_translation(page.id, "en")
    end
  end

  describe "pages" do
    test "list_pages/1 returns pages ordered by position" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})

      {:ok, p2} = Manga.create_page(volume.id, %{image_path: "/img/2.png", position: 2})
      {:ok, p1} = Manga.create_page(volume.id, %{image_path: "/img/1.png", position: 1})

      assert Manga.list_pages(volume.id) |> Enum.map(& &1.id) == [p1.id, p2.id]
    end

    test "create_page/2 sets defaults" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})

      {:ok, page} = Manga.create_page(volume.id, %{image_path: "/img/1.png"})

      assert page.position == 0
      assert page.ocr_text == %{"blocks" => []}
      assert page.rendered_translations == %{}
    end

    test "create_page/2 requires image_path" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})

      assert {:error, changeset} = Manga.create_page(volume.id, %{image_path: nil})
      assert %{image_path: ["can't be blank"]} = errors_on(changeset)
    end

    test "get_user_page/2 scopes to the owning user" do
      user = user_fixture()
      other = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})
      {:ok, page} = Manga.create_page(volume.id, %{image_path: "/img/1.png"})

      assert {:ok, fetched} = Manga.get_user_page(user.id, page.id)
      assert fetched.id == page.id
      assert {:error, :not_found} = Manga.get_user_page(other.id, page.id)
    end

    test "update_page/2 and delete_page/1 work" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})
      {:ok, page} = Manga.create_page(volume.id, %{image_path: "/img/1.png"})

      assert {:ok, page} = Manga.update_page(page, %{ocr_text: %{"blocks" => [%{"id" => 1}]}})
      assert page.ocr_text == %{"blocks" => [%{"id" => 1}]}

      assert {:ok, _} = Manga.delete_page(page)
      assert Manga.list_pages(volume.id) == []
    end

    test "delete_page/1 cascades translations" do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})
      {:ok, page} = Manga.create_page(volume.id, %{image_path: "/img/1.png"})

      assert {:ok, _} =
               Manga.upsert_translation(page.id, "en", %{1 => %{"text" => "hi", "source" => "ai"}})

      assert {:ok, _} = Manga.delete_page(page)
      assert {:error, :not_found} = Manga.get_translation(page.id, "en")
    end
  end

  describe "page translations" do
    setup do
      user = user_fixture()
      {:ok, collection} = Manga.create_collection(user.id, %{title: "My manga"})
      {:ok, volume} = Manga.create_volume(collection.id, %{title: "Vol 1"})
      {:ok, page} = Manga.create_page(volume.id, %{image_path: "/img/1.png"})

      %{user: user, page: page}
    end

    test "upsert_translation/3 inserts a new translation", %{page: page} do
      segments = %{
        1 => %{"text" => "hello", "source" => "user"},
        2 => %{"text" => "world", "source" => "ai"}
      }

      assert {:ok, translation} = Manga.upsert_translation(page.id, "bg", segments)
      assert translation.page_id == page.id
      assert translation.locale == "bg"
      assert translation.segments == segments

      assert {:ok, fetched} = Manga.get_translation(page.id, "bg")
      assert fetched.id == translation.id
    end

    test "upsert_translation/3 updates on the same (page_id, locale)", %{page: page} do
      assert {:ok, first} =
               Manga.upsert_translation(page.id, "bg", %{
                 1 => %{"text" => "a", "source" => "user"}
               })

      updated = %{1 => %{"text" => "b", "source" => "ai"}}
      assert {:ok, second} = Manga.upsert_translation(page.id, "bg", updated)
      assert second.id == first.id
      assert second.segments == updated

      assert {:ok, fetched} = Manga.get_translation(page.id, "bg")
      assert fetched.segments == %{"1" => %{"text" => "b", "source" => "ai"}}
    end

    test "get_translation/2 returns {:error, :not_found} for unknown locale", %{page: page} do
      assert {:error, :not_found} = Manga.get_translation(page.id, "ja")
    end

    test "delete_orphaned_segments/2 drops only stale keys", %{page: page} do
      segments = %{
        1 => %{"text" => "a", "source" => "user"},
        2 => %{"text" => "b", "source" => "user"},
        3 => %{"text" => "c", "source" => "ai"}
      }

      assert {:ok, _} = Manga.upsert_translation(page.id, "bg", segments)

      assert {:ok, translation} = Manga.delete_orphaned_segments(page.id, [1, 3])

      assert translation.segments == %{
               "1" => %{"text" => "a", "source" => "user"},
               "3" => %{"text" => "c", "source" => "ai"}
             }

      assert {:ok, fetched} = Manga.get_translation(page.id, "bg")
      assert fetched.segments == translation.segments
    end

    test "delete_orphaned_segments/2 no-ops when translation is missing", %{page: page} do
      assert {:error, :not_found} = Manga.delete_orphaned_segments(page.id, [1])
    end
  end
end
