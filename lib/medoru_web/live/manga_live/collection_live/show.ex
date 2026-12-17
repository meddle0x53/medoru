defmodule MedoruWeb.MangaCollectionLive.Show do
  use MedoruWeb, :live_view

  alias Medoru.Manga
  alias Medoru.Manga.MangaVolume

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.get_user_collection(current_user.id, id) do
      {:ok, collection} ->
        volumes = Manga.list_volumes(collection.id)

        {:ok,
         socket
         |> assign(:page_title, collection.title)
         |> assign(:collection, collection)
         |> assign(:volume_count, length(volumes))
         |> assign(:form, to_form(MangaVolume.changeset(%MangaVolume{}, %{})))
         |> stream(:volumes, volumes)}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Collection not found."))
         |> redirect(to: ~p"/manga")}
    end
  end

  @impl true
  def handle_event("validate", %{"manga_volume" => volume_params}, socket) do
    form =
      %MangaVolume{}
      |> MangaVolume.changeset(volume_params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, :form, form)}
  end

  @impl true
  def handle_event("save", %{"manga_volume" => volume_params}, socket) do
    collection = socket.assigns.collection

    params =
      volume_params |> atomize_keys() |> Map.put(:position, socket.assigns.volume_count + 1)

    case Manga.create_volume(collection.id, params) do
      {:ok, volume} ->
        {:noreply,
         socket
         |> assign(:volume_count, socket.assigns.volume_count + 1)
         |> put_flash(:info, gettext("Volume created."))
         |> assign(:form, to_form(MangaVolume.changeset(%MangaVolume{}, %{})))
         |> stream_insert(:volumes, volume)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  @impl true
  def handle_event("move", %{"id" => id, "dir" => dir}, socket)
      when dir in ["up", "down"] do
    volumes = Manga.list_volumes(socket.assigns.collection.id)

    with idx when is_integer(idx) <- Enum.find_index(volumes, &(to_string(&1.id) == id)),
         neighbor_idx when is_integer(neighbor_idx) <-
           if(dir == "up", do: idx - 1, else: idx + 1),
         true <- neighbor_idx >= 0 and neighbor_idx < length(volumes),
         current <- Enum.at(volumes, idx),
         neighbor <- Enum.at(volumes, neighbor_idx),
         current_position <- current.position,
         {:ok, current} <- Manga.update_volume(current, %{position: neighbor.position}),
         {:ok, neighbor} <- Manga.update_volume(neighbor, %{position: current_position}) do
      {:noreply,
       socket
       |> stream_insert(:volumes, current)
       |> stream_insert(:volumes, neighbor)
       |> put_flash(:info, gettext("Volume reordered."))}
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.get_user_volume(current_user.id, id) do
      {:ok, volume} ->
        {:ok, _} = Manga.delete_volume(volume)

        {:noreply,
         socket
         |> assign(:volume_count, socket.assigns.volume_count - 1)
         |> put_flash(:info, gettext("Volume deleted."))
         |> stream_delete(:volumes, volume)}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, gettext("Volume not found."))}
    end
  end

  defp atomize_keys(params) do
    Map.new(params, fn {key, value} -> {String.to_existing_atom(key), value} end)
  end
end
