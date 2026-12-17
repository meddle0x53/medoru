defmodule Medoru.Manga.Upload do
  @moduledoc """
  Validates and persists base64-encoded manga page images.

  Images are decoded from data URLs, validated (MIME type and size), and
  written under `uploads_dir/manga/<user_id>/<uuid>.<ext>` so they are
  served from `/uploads/manga/...`.
  """

  @max_size 15_000_000
  # Rendered pages are server-generated full-resolution PNGs of large scans,
  # so they get a much higher cap than uploaded page images.
  @max_rendered_size 60_000_000

  @doc """
  Saves a base64-encoded image for a user.

  `attrs` must contain a `"data_url"` of the form `data:<mime>;base64,<data>`.

  Returns `{:ok, image_path}` where `image_path` is the web-servable path
  (e.g. `/uploads/manga/<user_id>/<uuid>.png`), or `{:error, reason}`.
  """
  def save_image(user_id, %{"data_url" => data_url}) when is_binary(data_url) do
    with {:ok, mime_type, base64} <- parse_data_url(data_url),
         :ok <- validate_mime(mime_type),
         {:ok, binary} <- decode_base64(base64),
         :ok <- validate_size(binary) do
      ext = extension_for(mime_type)
      dest_dir = Path.join([uploads_dir(), "manga", to_string(user_id)])
      File.mkdir_p!(dest_dir)

      filename = "#{Ecto.UUID.generate()}#{ext}"
      dest_path = Path.join(dest_dir, filename)

      case File.write(dest_path, binary) do
        :ok -> {:ok, "/uploads/manga/#{user_id}/#{filename}"}
        {:error, _} -> {:error, :write_failed}
      end
    end
  end

  def save_image(_user_id, _attrs), do: {:error, :invalid_data_url}

  @doc """
  Saves a rendered translated page (PNG data URL) for a user.

  The file is written to `uploads_dir/manga/<user_id>/rendered/<page_id>-<locale>.png`
  and returns `{:ok, image_path}` with the web-servable path.
  """
  def save_rendered(user_id, page_id, locale, data_url) when is_binary(data_url) do
    with {:ok, mime_type, base64} <- parse_data_url(data_url),
         :ok <- validate_mime(mime_type),
         {:ok, binary} <- decode_base64(base64),
         :ok <- validate_size(binary, @max_rendered_size) do
      dest_dir = Path.join([uploads_dir(), "manga", to_string(user_id), "rendered"])
      File.mkdir_p!(dest_dir)

      filename = "#{page_id}-#{locale}.png"
      dest_path = Path.join(dest_dir, filename)

      case File.write(dest_path, binary) do
        :ok -> {:ok, "/uploads/manga/#{user_id}/rendered/#{filename}"}
        {:error, _} -> {:error, :write_failed}
      end
    end
  end

  def save_rendered(_user_id, _page_id, _locale, _data_url), do: {:error, :invalid_data_url}

  @doc """
  Returns `{width, height}` of a PNG or JPEG image, or `nil` when the
  file is missing or its format can't be parsed.
  """
  @spec image_dimensions(String.t()) :: {pos_integer(), pos_integer()} | nil
  def image_dimensions(path) do
    with {:ok, binary} <- File.read(path),
         {:ok, width, height} <- parse_dimensions(binary) do
      {width, height}
    else
      _ -> nil
    end
  end

  defp parse_dimensions(<<"\x89PNG\r\n\x1a\n", _::binary-8, width::32, height::32, _::binary>>),
    do: {:ok, width, height}

  defp parse_dimensions(<<0xFF, 0xD8, rest::binary>>), do: jpeg_dimensions(rest)

  defp parse_dimensions(_), do: :error

  defp jpeg_dimensions(<<>>), do: :error

  defp jpeg_dimensions(<<0xFF, marker, rest::binary>>)
       when marker in [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7] do
    case rest do
      <<_len::16, _precision, height::16, width::16, _::binary>> -> {:ok, width, height}
      _ -> :error
    end
  end

  defp jpeg_dimensions(<<0xFF, _marker, len::16, rest::binary>>) when len >= 2 do
    skip = len - 2

    if byte_size(rest) >= skip do
      <<_skipped::binary-size(skip), next::binary>> = rest
      jpeg_dimensions(next)
    else
      :error
    end
  end

  defp jpeg_dimensions(<<_byte, rest::binary>>), do: jpeg_dimensions(rest)

  defp parse_data_url(data_url) do
    case String.split(data_url, ",", parts: 2) do
      ["data:" <> header, base64] ->
        case String.split(header, ";") do
          [mime_type | _rest] -> {:ok, mime_type, base64}
          _ -> {:error, :invalid_data_url}
        end

      _ ->
        {:error, :invalid_data_url}
    end
  end

  defp validate_mime(mime_type) do
    if mime_type in ["image/jpeg", "image/png", "image/gif", "image/webp"] do
      :ok
    else
      {:error, :invalid_mime_type}
    end
  end

  defp decode_base64(base64) do
    case Base.decode64(base64) do
      {:ok, binary} -> {:ok, binary}
      :error -> {:error, :invalid_base64}
    end
  end

  defp validate_size(binary), do: validate_size(binary, @max_size)

  defp validate_size(binary, max) when byte_size(binary) > max, do: {:error, :too_large}
  defp validate_size(_binary, _max), do: :ok

  defp extension_for("image/png"), do: ".png"
  defp extension_for("image/gif"), do: ".gif"
  defp extension_for("image/webp"), do: ".webp"
  defp extension_for(_mime), do: ".jpg"

  defp uploads_dir do
    Application.get_env(:medoru, :uploads_dir)
  end
end
