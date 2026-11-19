defmodule MedoruWeb.Uploads do
  @moduledoc false

  @doc """
  Derives the on-the-fly thumbnail URL for an uploaded file path.

  Uploads are served by `Plug.Static` at `/uploads`, which runs in the
  endpoint before the router, so thumbnails are served from a separate
  `/thumbs` prefix handled by `MedoruWeb.ThumbController`.
  """
  def thumb_url(nil), do: nil
  def thumb_url("/uploads/" <> rest), do: "/thumbs/" <> rest
  def thumb_url(other), do: other
end
