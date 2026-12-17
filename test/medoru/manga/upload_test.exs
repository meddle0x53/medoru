defmodule Medoru.Manga.UploadTest do
  use Medoru.DataCase, async: true

  alias Medoru.Manga.Upload

  @png_base64 "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

  test "image_dimensions reads PNG headers" do
    path = Path.join(System.tmp_dir!(), "dims_test_#{System.unique_integer([:positive])}.png")
    File.write!(path, Base.decode64!(@png_base64))

    assert Upload.image_dimensions(path) == {1, 1}
  after
    :ok
  end

  test "image_dimensions returns nil for missing or invalid files" do
    assert Upload.image_dimensions("/nonexistent/file.png") == nil

    path = Path.join(System.tmp_dir!(), "dims_bad_#{System.unique_integer([:positive])}.bin")
    File.write!(path, "not an image")
    assert Upload.image_dimensions(path) == nil
  end
end
