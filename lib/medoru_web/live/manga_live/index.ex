defmodule MedoruWeb.MangaLive.Index do
  use MedoruWeb, :live_view

  alias Medoru.Manga
  alias Medoru.Manga.MangaCollection

  @impl true
  def mount(_params, _session, socket) do
    current_user = socket.assigns.current_scope.current_user
    collections = Manga.list_collections(current_user.id)

    {:ok,
     socket
     |> assign(:page_title, gettext("Manga"))
     |> assign(:collection_count, length(collections))
     |> assign(:form, to_form(MangaCollection.changeset(%MangaCollection{}, %{})))
     |> assign(:editing_collection, nil)
     |> assign(:edit_form, nil)
     |> stream(:collections, collections)}
  end

  @impl true
  def handle_event("validate", %{"manga_collection" => collection_params}, socket) do
    form =
      %MangaCollection{}
      |> MangaCollection.changeset(collection_params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, :form, form)}
  end

  @impl true
  def handle_event("save", %{"manga_collection" => collection_params}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.create_collection(current_user.id, atomize_keys(collection_params)) do
      {:ok, collection} ->
        {:noreply,
         socket
         |> assign(:collection_count, socket.assigns.collection_count + 1)
         |> put_flash(:info, gettext("Collection created."))
         |> assign(:form, to_form(MangaCollection.changeset(%MangaCollection{}, %{})))
         |> stream_insert(:collections, collection)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  @impl true
  def handle_event("edit", %{"id" => id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.get_user_collection(current_user.id, id) do
      {:ok, collection} ->
        {:noreply,
         socket
         |> assign(:editing_collection, collection)
         |> assign(:edit_form, to_form(MangaCollection.changeset(collection, %{})))}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, gettext("Collection not found."))}
    end
  end

  @impl true
  def handle_event("validate_edit", %{"manga_collection" => collection_params}, socket) do
    form =
      socket.assigns.editing_collection
      |> MangaCollection.changeset(collection_params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, :edit_form, form)}
  end

  @impl true
  def handle_event("update", %{"manga_collection" => collection_params}, socket) do
    collection = socket.assigns.editing_collection

    case Manga.update_collection(collection, atomize_keys(collection_params)) do
      {:ok, collection} ->
        {:noreply,
         socket
         |> assign(:editing_collection, nil)
         |> assign(:edit_form, nil)
         |> put_flash(:info, gettext("Collection updated."))
         |> stream_insert(:collections, collection)}

      {:error, changeset} ->
        {:noreply, assign(socket, :edit_form, to_form(changeset))}
    end
  end

  @impl true
  def handle_event("cancel_edit", _params, socket) do
    {:noreply, socket |> assign(:editing_collection, nil) |> assign(:edit_form, nil)}
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.get_user_collection(current_user.id, id) do
      {:ok, collection} ->
        {:ok, _} = Manga.delete_collection(collection)

        {:noreply,
         socket
         |> assign(:collection_count, socket.assigns.collection_count - 1)
         |> put_flash(:info, gettext("Collection deleted."))
         |> stream_delete(:collections, collection)}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, gettext("Collection not found."))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} socket={@socket}>
      <div class="max-w-6xl mx-auto px-4 py-8">
        <h1 class="text-3xl font-bold text-base-content mb-8">{gettext("Manga")}</h1>

        <div :if={is_nil(@editing_collection)} class="card bg-base-100 shadow-xl mb-8">
          <div class="card-body">
            <h2 class="card-title">{gettext("New collection")}</h2>
            <.form for={@form} id="collection-form" phx-change="validate" phx-submit="save">
              <.input
                field={@form[:title]}
                label={gettext("Title")}
                placeholder={gettext("Series title")}
              />
              <.input
                field={@form[:description]}
                type="textarea"
                label={gettext("Description")}
                placeholder={gettext("Optional description")}
              />
              <button type="submit" class="btn btn-primary mt-4">
                {gettext("Create collection")}
              </button>
            </.form>
          </div>
        </div>

        <div :if={@editing_collection} class="card bg-base-100 shadow-xl mb-8">
          <div class="card-body">
            <h2 class="card-title">{gettext("Edit collection")}</h2>
            <.form
              for={@edit_form}
              id="collection-edit-form"
              phx-change="validate_edit"
              phx-submit="update"
            >
              <.input
                field={@edit_form[:title]}
                label={gettext("Title")}
                placeholder={gettext("Series title")}
              />
              <.input
                field={@edit_form[:description]}
                type="textarea"
                label={gettext("Description")}
                placeholder={gettext("Optional description")}
              />
              <div class="flex gap-2 mt-4">
                <button type="submit" class="btn btn-primary">
                  {gettext("Save changes")}
                </button>
                <button type="button" class="btn btn-ghost" phx-click="cancel_edit">
                  {gettext("Cancel")}
                </button>
              </div>
            </.form>
          </div>
        </div>

        <h2 class="text-xl font-semibold text-base-content mb-4">{gettext("Your collections")}</h2>

        <div
          id="collections"
          phx-update="stream"
          class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4"
        >
          <div
            :for={{dom_id, collection} <- @streams.collections}
            id={dom_id}
            class="card bg-base-100 shadow-xl"
          >
            <div class="card-body">
              <h3 class="card-title">
                <.link navigate={~p"/manga/collections/#{collection.id}"} class="link link-primary">
                  {collection.title}
                </.link>
              </h3>
              <p :if={collection.description} class="text-sm text-base-content/70">
                {collection.description}
              </p>
              <div class="card-actions justify-end mt-2">
                <button
                  type="button"
                  class="btn btn-sm btn-outline"
                  phx-click="edit"
                  phx-value-id={collection.id}
                >
                  {gettext("Edit")}
                </button>
                <button
                  type="button"
                  class="btn btn-sm btn-error btn-outline"
                  phx-click="delete"
                  phx-value-id={collection.id}
                  data-confirm={gettext("Delete this collection and all its volumes and pages?")}
                >
                  {gettext("Delete")}
                </button>
              </div>
            </div>
          </div>
        </div>

        <p :if={@collection_count == 0} class="text-base-content/60">
          {gettext("No collections yet. Create your first one above.")}
        </p>
      </div>
    </Layouts.app>
    """
  end

  defp atomize_keys(params) do
    Map.new(params, fn {key, value} -> {String.to_existing_atom(key), value} end)
  end
end
