defmodule Medoru.Manga.MangaVolume do
  @moduledoc """
  Manga volume schema. A volume belongs to a collection and groups
  manga pages.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "manga_volumes" do
    field :title, :string
    field :description, :string
    field :position, :integer, default: 0

    belongs_to :collection, Medoru.Manga.MangaCollection

    has_many :pages, Medoru.Manga.MangaPage, foreign_key: :volume_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(volume, attrs) do
    volume
    |> cast(attrs, [:title, :description, :position, :collection_id])
    |> validate_required([:title, :collection_id])
  end
end
