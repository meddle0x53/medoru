defmodule Medoru.Repo.Migrations.MangaCollectionsVolumesPages do
  use Ecto.Migration

  def up do
    create table(:manga_collections, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :title, :string, null: false
      add :description, :text
      add :user_id, references(:users, on_delete: :delete_all, type: :binary_id), null: false

      timestamps(type: :utc_datetime)
    end

    create index(:manga_collections, [:user_id])

    create table(:manga_volumes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :title, :string, null: false
      add :description, :text
      add :position, :integer, default: 0

      add :collection_id,
          references(:manga_collections, on_delete: :delete_all, type: :binary_id), null: false

      timestamps(type: :utc_datetime)
    end

    create index(:manga_volumes, [:collection_id])

    create table(:manga_pages, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :image_path, :string, null: false
      add :description, :text
      add :position, :integer, default: 0
      add :ocr_text, :map, default: %{"blocks" => []}
      add :rendered_translations, :map, default: %{}

      add :volume_id, references(:manga_volumes, on_delete: :delete_all, type: :binary_id),
        null: false

      timestamps(type: :utc_datetime)
    end

    create index(:manga_pages, [:volume_id])

    create table(:manga_page_translations, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :locale, :string, null: false
      add :segments, :map, default: %{}

      add :page_id, references(:manga_pages, on_delete: :delete_all, type: :binary_id),
        null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:manga_page_translations, [:page_id, :locale])
  end

  def down do
    drop table(:manga_page_translations)
    drop table(:manga_pages)
    drop table(:manga_volumes)
    drop table(:manga_collections)
  end
end
