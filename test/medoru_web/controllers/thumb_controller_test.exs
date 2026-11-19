defmodule MedoruWeb.ThumbControllerTest do
  use MedoruWeb.ConnCase

  alias MedoruWeb.ThumbController
  alias MedoruWeb.Uploads

  @png_base64 "iVBORw0KGgoAAAANSUhEUgAAASwAAAEsAQMAAABDsxw2AAAAIGNIUk0AAHomAACAhAAA+gAAAIDoAAB1MAAA6mAAADqYAAAXcJy6UTwAAAAGUExURf8AAP///0EdNBEAAAABYktHRAH/Ai3eAAAAB3RJTUUH6gsTESMSHoOUSgAAACJJREFUaN7twTEBAAAAwqD1T20KP6AAAAAAAAAAAAAAAHgZLbQAAf/pCWsAAAAldEVYdGRhdGU6Y3JlYXRlADIwMjYtMTEtMTlUMTc6MzU6MTgrMDA6MDD2x0ZjAAAAJXRFWHRkYXRlOm1vZGlmeQAyMDI2LTExLTE5VDE3OjM1OjE4KzAwOjAwh5r+3wAAACh0RVh0ZGF0ZTp0aW1lc3RhbXAAMjAyNi0xMS0xOVQxNzozNToxOCswMDowMNCP3wAAAAAASUVORK5CYII="

  setup do
    uploads_dir =
      Path.join(System.tmp_dir!(), "medoru_test_uploads_#{System.unique_integer([:positive])}")

    File.mkdir_p!(Path.join([uploads_dir, "word_images"]))
    previous = Application.get_env(:medoru, :uploads_dir)
    Application.put_env(:medoru, :uploads_dir, uploads_dir)

    on_exit(fn ->
      File.rm_rf!(uploads_dir)

      if previous do
        Application.put_env(:medoru, :uploads_dir, previous)
      end
    end)

    %{uploads_dir: uploads_dir}
  end

  defp write_source!(uploads_dir, name) do
    path = Path.join([uploads_dir, "word_images", name])
    File.write!(path, Base.decode64!(@png_base64))
    path
  end

  describe "word_image/2" do
    test "returns 404 when the source image does not exist", %{conn: conn} do
      conn = get(conn, ~p"/thumbs/word_images/missing.png")
      assert conn.status == 404
    end

    test "generates a thumbnail and serves it when the source exists", %{
      conn: conn,
      uploads_dir: uploads_dir
    } do
      write_source!(uploads_dir, "abc.png")

      conn = get(conn, ~p"/thumbs/word_images/abc.png")

      assert conn.status == 200
      assert conn.resp_body != ""
      assert [type] = get_resp_header(conn, "content-type")
      assert type =~ "image"

      thumb = Path.join([uploads_dir, "word_images", "thumbs", "abc.png"])
      assert File.exists?(thumb)

      {identify, 0} = System.cmd("identify", ["-format", "%w %h", thumb])
      assert identify == "192 192"
    end

    test "serves an already-cached thumbnail without regenerating", %{
      conn: conn,
      uploads_dir: uploads_dir
    } do
      write_source!(uploads_dir, "cached.png")
      thumb_dir = Path.join([uploads_dir, "word_images", "thumbs"])
      File.mkdir_p!(thumb_dir)
      cached = Path.join(thumb_dir, "cached.png")
      File.write!(cached, "cached-bytes")

      conn = get(conn, ~p"/thumbs/word_images/cached.png")

      assert conn.status == 200
      assert conn.resp_body == "cached-bytes"
    end

    test "rejects path traversal names" do
      conn = ThumbController.word_image(build_conn(), %{"name" => "../secret.png"})
      assert conn.status == 400
      refute File.exists?(Path.join(System.tmp_dir!(), "secret.png"))
    end
  end

  describe "thumb_url/1" do
    test "derives the thumb url from an uploads path" do
      assert Uploads.thumb_url("/uploads/word_images/abc.png") ==
               "/thumbs/word_images/abc.png"
    end

    test "returns nil for nil" do
      assert Uploads.thumb_url(nil) == nil
    end
  end
end
