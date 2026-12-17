defmodule Medoru.Manga.MangaCollection do
  @moduledoc """
  Manga collection schema. A collection belongs to a user and groups
  manga volumes.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "manga_collections" do
    field :title, :string
    field :description, :string

    belongs_to :user, Medoru.Accounts.User

    has_many :volumes, Medoru.Manga.MangaVolume, foreign_key: :collection_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(collection, attrs) do
    collection
    |> cast(attrs, [:title, :description, :user_id])
    |> validate_required([:title, :user_id])
  end
end
