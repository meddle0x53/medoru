defmodule MedoruWeb.MangaVolumeLive.Show do
  use MedoruWeb, :live_view

  alias Medoru.AI
  alias Medoru.Manga
  alias Medoru.Manga.{MangaVolume, Upload}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.get_user_volume(current_user.id, id) do
      {:ok, volume} ->
        pages = Manga.list_pages(volume.id)

        {:ok,
         socket
         |> assign(:page_title, volume.title)
         |> assign(:volume, volume)
         |> assign(:page_count, length(pages))
         |> assign(:editing, false)
         |> assign(:form, to_form(MangaVolume.changeset(%MangaVolume{}, %{})))
         |> assign(:ai_enabled, AI.Quota.gate_open?(current_user))
         |> stream(:pages, pages)}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Volume not found."))
         |> redirect(to: ~p"/manga")}
    end
  end

  @impl true
  def handle_event("validate", %{"manga_volume" => volume_params}, socket) do
    form =
      socket.assigns.volume
      |> MangaVolume.changeset(volume_params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, :form, form)}
  end

  @impl true
  def handle_event("save", %{"manga_volume" => volume_params}, socket) do
    volume = socket.assigns.volume

    case Manga.update_volume(volume, volume_params) do
      {:ok, volume} ->
        {:noreply,
         socket
         |> assign(:volume, volume)
         |> assign(:page_title, volume.title)
         |> assign(:editing, false)
         |> put_flash(:info, gettext("Volume updated."))}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  @impl true
  def handle_event("edit", _params, socket) do
    volume = socket.assigns.volume

    {:noreply,
     socket
     |> assign(:editing, true)
     |> assign(:form, to_form(MangaVolume.changeset(volume, %{})))}
  end

  @impl true
  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, :editing, false)}
  end

  @impl true
  def handle_event("upload_pages", %{"data_urls" => data_urls}, socket)
      when is_list(data_urls) do
    current_user = socket.assigns.current_scope.current_user
    volume = socket.assigns.volume
    position = socket.assigns.page_count

    results =
      data_urls
      |> Enum.with_index(1)
      |> Enum.map(fn {data_url, index} ->
        with {:ok, image_path} <- Upload.save_image(current_user.id, %{"data_url" => data_url}) do
          Manga.create_page(volume.id, %{
            image_path: image_path,
            position: position + index
          })
        end
      end)

    case Enum.find(results, &match?({:error, _}, &1)) do
      nil ->
        pages = Manga.list_pages(volume.id)

        {:noreply,
         socket
         |> assign(:page_count, length(pages))
         |> stream(:pages, pages, reset: true)
         |> put_flash(:info, gettext("%{count} page(s) uploaded.", count: length(pages)))}

      {:error, :too_large} ->
        {:noreply,
         put_flash(socket, :error, gettext("Image is too large. Maximum size is 15MB."))}

      {:error, _reason} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Invalid image format. Only JPEG, PNG, GIF, and WebP are supported.")
         )}
    end
  end

  def handle_event("upload_pages", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_event("move_page", %{"id" => id, "dir" => dir}, socket)
      when dir in ["up", "down"] do
    pages = Manga.list_pages(socket.assigns.volume.id)

    with idx when is_integer(idx) <- Enum.find_index(pages, &(to_string(&1.id) == id)),
         neighbor_idx when is_integer(neighbor_idx) <-
           if(dir == "up", do: idx - 1, else: idx + 1),
         true <- neighbor_idx >= 0 and neighbor_idx < length(pages),
         current <- Enum.at(pages, idx),
         neighbor <- Enum.at(pages, neighbor_idx),
         current_position <- current.position,
         {:ok, current} <- Manga.update_page(current, %{position: neighbor.position}),
         {:ok, neighbor} <- Manga.update_page(neighbor, %{position: current_position}) do
      {:noreply,
       socket
       |> stream_insert(:pages, current)
       |> stream_insert(:pages, neighbor)
       |> put_flash(:info, gettext("Page reordered."))}
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("delete_page", %{"id" => id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.get_user_page(current_user.id, id) do
      {:ok, page} ->
        {:ok, _} = Manga.delete_page(page)

        {:noreply,
         socket
         |> assign(:page_count, socket.assigns.page_count - 1)
         |> put_flash(:info, gettext("Page deleted."))
         |> stream_delete(:pages, page)}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, gettext("Page not found."))}
    end
  end

  @impl true
  def handle_event("extract_with_ai", %{"id" => id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case AI.Quota.check_and_consume(current_user) do
      :ok ->
        req_opts = Application.get_env(:medoru, :manga_extract_req_opts, [])

        run_extraction(socket, id, fn page ->
          AI.Manga.extract_blocks(disk_path(page), req_opts: req_opts)
        end)

      {:error, :ai_disabled} ->
        {:noreply,
         put_flash(socket, :error, gettext("AI features are not enabled for your account."))}

      {:error, :quota_exceeded} ->
        {:noreply, put_flash(socket, :error, gettext("Your AI quota is exhausted."))}
    end
  end

  defp run_extraction(socket, page_id, extract_fn) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.get_user_page(current_user.id, page_id) do
      {:ok, page} ->
        case extract_fn.(page) do
          {:ok, %{"blocks" => blocks}} when blocks == [] ->
            {:noreply,
             put_flash(socket, :error, gettext("No text found in this image."))}

          {:ok, %{"blocks" => blocks} = ocr_text} ->
            block_ids = Enum.map(blocks, &Map.get(&1, "id"))

            with {:ok, page} <- Manga.update_page(page, %{ocr_text: ocr_text}) do
              Manga.delete_orphaned_segments(page.id, block_ids)

              {:noreply,
               socket
               |> put_flash(:info, gettext("Text extracted."))
               |> stream_insert(:pages, page)}
            end

          {:ok, other} ->
            with {:ok, page} <- Manga.update_page(page, %{ocr_text: %{"blocks" => [other]}}) do
              {:noreply,
               socket
               |> put_flash(:info, gettext("Text extracted."))
               |> stream_insert(:pages, page)}
            end

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, gettext("Text extraction failed."))}
        end

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, gettext("Page not found."))}
    end
  end

  defp disk_path(page) do
    uploads_dir = Application.get_env(:medoru, :uploads_dir)
    page.image_path |> String.trim_leading("/uploads/") |> then(&Path.join(uploads_dir, &1))
  end
end
