defmodule Medoru.Manga.MangaPage do
  @moduledoc """
  Manga page schema. A page belongs to a volume and holds the page
  image plus OCR text blocks and rendered translations.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "manga_pages" do
    field :image_path, :string
    field :description, :string
    field :position, :integer, default: 0
    field :ocr_text, :map, default: %{"blocks" => []}
    field :rendered_translations, :map, default: %{}

    belongs_to :volume, Medoru.Manga.MangaVolume

    has_many :translations, Medoru.Manga.MangaPageTranslation, foreign_key: :page_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(page, attrs) do
    page
    |> cast(attrs, [
      :image_path,
      :description,
      :position,
      :ocr_text,
      :rendered_translations,
      :volume_id
    ])
    |> validate_required([:image_path, :volume_id])
  end
end
