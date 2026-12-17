defmodule Medoru.Manga do
  @moduledoc """
  The Manga context: user-owned manga collections, volumes, pages,
  and per-page translation segments.
  """

  import Ecto.Query, warn: false

  alias Medoru.Repo
  alias Medoru.Manga.{MangaCollection, MangaPage, MangaPageTranslation, MangaVolume}

  # Collections

  @doc """
  Returns the user's collections.
  """
  def list_collections(user_id) do
    MangaCollection
    |> where([c], c.user_id == ^user_id)
    |> order_by([c], asc: c.inserted_at)
    |> Repo.all()
  end

  @doc """
  Gets a collection, raising `Ecto.NoResultsError` if it doesn't exist.
  """
  def get_collection!(id) do
    Repo.get!(MangaCollection, id)
  end

  @doc """
  Gets a collection owned by the user, or `{:error, :not_found}`.
  """
  def get_user_collection(user_id, id) do
    MangaCollection
    |> Repo.get_by(id: id, user_id: user_id)
    |> case do
      nil -> {:error, :not_found}
      collection -> {:ok, collection}
    end
  end

  @doc """
  Creates a collection for the user.
  """
  def create_collection(user_id, attrs) do
    %MangaCollection{}
    |> MangaCollection.changeset(Map.put(attrs, :user_id, user_id))
    |> Repo.insert()
  end

  @doc """
  Updates a collection.
  """
  def update_collection(%MangaCollection{} = collection, attrs) do
    collection
    |> MangaCollection.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a collection and cascades its volumes, pages, and translations.
  """
  def delete_collection(%MangaCollection{} = collection) do
    Repo.delete(collection)
  end

  # Volumes

  @doc """
  Returns the volumes of a collection ordered by position.
  """
  def list_volumes(collection_id) do
    MangaVolume
    |> where([v], v.collection_id == ^collection_id)
    |> order_by([v], asc: v.position, asc: v.inserted_at)
    |> Repo.all()
  end

  @doc """
  Gets a volume owned (transitively) by the user, or `{:error, :not_found}`.
  """
  def get_user_volume(user_id, id) do
    MangaVolume
    |> join(:inner, [v], c in assoc(v, :collection))
    |> where([v, c], v.id == ^id and c.user_id == ^user_id)
    |> Repo.one()
    |> case do
      nil -> {:error, :not_found}
      volume -> {:ok, volume}
    end
  end

  @doc """
  Creates a volume in a collection.
  """
  def create_volume(collection_id, attrs) do
    %MangaVolume{}
    |> MangaVolume.changeset(Map.put(attrs, :collection_id, collection_id))
    |> Repo.insert()
  end

  @doc """
  Updates a volume.
  """
  def update_volume(%MangaVolume{} = volume, attrs) do
    volume
    |> MangaVolume.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a volume and cascades its pages and translations.
  """
  def delete_volume(%MangaVolume{} = volume) do
    Repo.delete(volume)
  end

  # Pages

  @doc """
  Returns the pages of a volume ordered by position.
  """
  def list_pages(volume_id) do
    MangaPage
    |> where([p], p.volume_id == ^volume_id)
    |> order_by([p], asc: p.position, asc: p.inserted_at)
    |> Repo.all()
  end

  @doc """
  Gets a page owned (transitively) by the user, or `{:error, :not_found}`.
  """
  def get_user_page(user_id, id) do
    MangaPage
    |> join(:inner, [p], v in assoc(p, :volume))
    |> join(:inner, [p, v], c in assoc(v, :collection))
    |> where([p, v, c], p.id == ^id and c.user_id == ^user_id)
    |> Repo.one()
    |> case do
      nil -> {:error, :not_found}
      page -> {:ok, page}
    end
  end

  @doc """
  Creates a page in a volume.
  """
  def create_page(volume_id, attrs) do
    %MangaPage{}
    |> MangaPage.changeset(Map.put(attrs, :volume_id, volume_id))
    |> Repo.insert()
  end

  @doc """
  Updates a page.
  """
  def update_page(%MangaPage{} = page, attrs) do
    page
    |> MangaPage.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a page and cascades its translations.
  """
  def delete_page(%MangaPage{} = page) do
    Repo.delete(page)
  end

  # Page translations

  @doc """
  Gets the translation for a page and locale, or `{:error, :not_found}`.
  """
  def get_translation(page_id, locale) do
    MangaPageTranslation
    |> Repo.get_by(page_id: page_id, locale: locale)
    |> case do
      nil -> {:error, :not_found}
      translation -> {:ok, translation}
    end
  end

  @doc """
  Inserts or updates the translation segments for a page and locale.
  """
  def upsert_translation(page_id, locale, segments) do
    case get_translation(page_id, locale) do
      {:ok, translation} ->
        translation
        |> MangaPageTranslation.changeset(%{segments: segments})
        |> Repo.update()

      {:error, :not_found} ->
        %MangaPageTranslation{}
        |> MangaPageTranslation.changeset(%{page_id: page_id, locale: locale, segments: segments})
        |> Repo.insert()
    end
  end

  @doc """
  Removes segments whose block id is not in `valid_block_ids`.
  """
  def delete_orphaned_segments(page_id, valid_block_ids) do
    valid = Enum.map(valid_block_ids, &to_string/1)

    translations =
      MangaPageTranslation
      |> where([t], t.page_id == ^page_id)
      |> Repo.all()

    case translations do
      [] ->
        {:error, :not_found}

      translations ->
        updated =
          Enum.map(translations, fn translation ->
            segments =
              Map.filter(translation.segments, fn {block_id, _segment} ->
                to_string(block_id) in valid
              end)

            {:ok, updated} =
              translation
              |> MangaPageTranslation.changeset(%{segments: segments})
              |> Repo.update()

            updated
          end)

        {:ok, hd(updated)}
    end
  end
end
