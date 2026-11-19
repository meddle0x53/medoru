defmodule MedoruWeb.ThumbController do
  use MedoruWeb, :controller

  @thumb_geometry "192x192"

  def word_image(conn, %{"name" => name}) do
    if valid_name?(name) do
      serve_thumb(conn, name)
    else
      send_resp(conn, 400, "bad request")
    end
  end

  defp valid_name?(name) when is_binary(name) do
    name == Path.basename(name) and String.match?(name, ~r/^[A-Za-z0-9._-]+$/)
  end

  defp valid_name?(_), do: false

  defp serve_thumb(conn, name) do
    uploads_dir = Application.fetch_env!(:medoru, :uploads_dir)
    src = Path.join([uploads_dir, "word_images", name])
    thumb = Path.join([uploads_dir, "word_images", "thumbs", name])

    cond do
      File.exists?(thumb) ->
        send_thumb(conn, thumb)

      File.exists?(src) ->
        generate_thumb!(src, thumb)
        send_thumb(conn, thumb)

      true ->
        send_resp(conn, 404, "not found")
    end
  end

  defp generate_thumb!(src, thumb) do
    File.mkdir_p!(Path.dirname(thumb))
    tmp = "#{thumb}.tmp.#{System.unique_integer([:positive])}"
    {_, 0} = System.cmd(magick_bin(), [src, "-resize", @thumb_geometry, tmp])
    File.rename!(tmp, thumb)
  end

  defp magick_bin do
    cond do
      System.find_executable("magick") -> "magick"
      System.find_executable("convert") -> "convert"
      true -> raise "ImageMagick (magick or convert) not found in PATH"
    end
  end

  defp send_thumb(conn, path) do
    conn
    |> put_resp_header("content-type", MIME.from_path(path))
    |> put_resp_header("cache-control", "public, max-age=31536000, immutable")
    |> send_file(200, path)
  end
end
