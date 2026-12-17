defmodule Medoru.Manga.MangaPageTranslation do
  @moduledoc """
  Translation for a manga page. Segments map integer block ids to
  translated text with a source ("user" or "ai").
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "manga_page_translations" do
    field :locale, :string
    field :segments, :map, default: %{}

    belongs_to :page, Medoru.Manga.MangaPage

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(translation, attrs) do
    translation
    |> cast(attrs, [:locale, :segments, :page_id])
    |> validate_required([:locale, :page_id])
    |> unique_constraint([:page_id, :locale])
  end
end
