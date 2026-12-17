defmodule MedoruWeb.MangaPageLive.Show do
  @moduledoc """
  Manga page reader with OCR block overlays and per-locale translations.

  Blocks are rendered as absolutely positioned transparent overlays over the
  page image. Selecting a block opens a menu with word lookup, manual
  translation, AI translation (when enabled), and a compare view. Rendered
  PNGs of translated pages are produced client-side by the `MangaReader`
  hook (canvas) and saved via the `"save_rendered"` event.
  """

  use MedoruWeb, :live_view

  alias Medoru.AI
  alias Medoru.AI.Manga, as: AIManga
  alias Medoru.Manga
  alias Medoru.Manga.Upload
  alias Medoru.Repo

  @locales ["en", "bg", "ja"]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Manga.get_user_page(current_user.id, id) do
      {:ok, page} ->
        page = Repo.preload(page, :volume)
        locale = site_locale(socket)

        {:ok,
         socket
         |> assign(:page_title, gettext("Manga page"))
         |> assign(:page, page)
         |> assign(:blocks, blocks(page))
         |> assign(:display_locale, locale)
         |> assign(:segments, segments_for(page.id, locale))
         |> assign(:selected_block_id, nil)
         |> assign(:show_text_panel, false)
         |> assign(:show_text_on_image, false)
         |> assign(:boxes_editable, false)
         |> assign(:compare, false)
         |> assign(:ai_enabled, AI.Quota.gate_open?(current_user))}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Page not found."))
         |> redirect(to: ~p"/manga")}
    end
  end

  @impl true
  def handle_event("set_block_font_scale", %{"block_id" => block_id, "scale" => scale}, socket) do
    with {:ok, block_id} <- parse_block_id(block_id),
         {scale, ""} <- Float.parse(to_string(scale)),
         true <- scale >= 0.4 and scale <= 3.0 do
      blocks =
        Enum.map(socket.assigns.blocks, fn block ->
          if block["id"] == block_id do
            Map.put(block, "font_scale", Float.round(scale, 2))
          else
            block
          end
        end)

      case Manga.update_page(socket.assigns.page, %{ocr_text: %{"blocks" => blocks}}) do
        {:ok, page} ->
          {:noreply,
           socket
           |> assign(:page, page)
           |> assign(:blocks, blocks)}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to save font size."))}
      end
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("toggle_box_editing", _params, socket) do
    {:noreply, assign(socket, :boxes_editable, !socket.assigns.boxes_editable)}
  end

  @impl true
  def handle_event("update_block_box", %{"block_id" => block_id} = params, socket) do
    with {:ok, block_id} <- parse_block_id(block_id),
         {:ok, box} <- parse_box(params) do
      blocks =
        Enum.map(socket.assigns.blocks, fn block ->
          if block["id"] == block_id, do: Map.put(block, "box", box), else: block
        end)

      case Manga.update_page(socket.assigns.page, %{ocr_text: %{"blocks" => blocks}}) do
        {:ok, page} ->
          socket =
            socket
            |> assign(:page, page)
            |> assign(:blocks, blocks)

          socket =
            if snapshot_exists?(page, socket.assigns.display_locale) do
              push_event(socket, "manga:render_and_save", %{
                "locale" => socket.assigns.display_locale
              })
            else
              socket
            end

          {:noreply, socket}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to save block position."))}
      end
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("toggle_text_on_image", _params, socket) do
    {:noreply, assign(socket, :show_text_on_image, !socket.assigns.show_text_on_image)}
  end

  @impl true
  def handle_event("toggle_text_panel", _params, socket) do
    {:noreply, assign(socket, :show_text_panel, !socket.assigns.show_text_panel)}
  end

  @impl true
  def handle_event("select_block", %{"block_id" => block_id}, socket) do
    block_id = String.to_integer(block_id)

    {:noreply,
     socket
     |> assign(:selected_block_id, block_id)
     |> assign(:compare, false)}
  end

  @impl true
  def handle_event("toggle_compare", _params, socket) do
    {:noreply, assign(socket, :compare, !socket.assigns.compare)}
  end

  @impl true
  def handle_event("set_locale", %{"locale" => locale}, socket)
      when locale in ["en", "bg", "ja"] do
    page = socket.assigns.page

    {:noreply,
     socket
     |> assign(:display_locale, locale)
     |> assign(:segments, segments_for(page.id, locale))
     |> assign(:selected_block_id, nil)
     |> assign(:compare, false)}
  end

  @impl true
  def handle_event("save_segment", %{"block_id" => block_id, "text" => text} = params, socket) do
    locale =
      case Map.get(params, "locale") do
        l when l in ["en", "bg", "ja"] -> l
        _ -> socket.assigns.display_locale
      end

    save_translation_segment(socket, block_id, text, "user", locale)
  end

  @impl true
  def handle_event("ai_translate_block", %{"block_id" => block_id}, socket) do
    current_user = socket.assigns.current_scope.current_user
    block_id = String.to_integer(block_id)

    cond do
      not AI.Quota.gate_open?(current_user) ->
        {:noreply,
         put_flash(socket, :error, gettext("AI features are not enabled for your account"))}

      true ->
        case AI.Quota.check(current_user) do
          :ok ->
            do_ai_translate(socket, block_id)

          {:error, :quota_exceeded} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("AI translation quota exceeded. Try again tomorrow.")
             )}

          {:error, :ai_disabled} ->
            {:noreply,
             put_flash(socket, :error, gettext("AI features are not enabled for your account"))}
        end
    end
  end

  @impl true
  def handle_event("save_rendered", %{"locale" => locale, "data_url" => data_url}, socket)
      when locale in ["en", "bg", "ja"] do
    current_user = socket.assigns.current_scope.current_user
    page = socket.assigns.page

    with {:ok, path} <- Upload.save_rendered(current_user.id, page.id, locale, data_url),
         rendered <- Map.put(page.rendered_translations || %{}, locale, path),
         {:ok, page} <- Manga.update_page(page, %{rendered_translations: rendered}) do
      {:noreply,
       socket
       |> assign(:page, page)
       |> put_flash(:info, gettext("Rendered translation saved."))}
    else
      {:error, :too_large} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Rendered image is too large to save. Try downloading it instead.")
         )}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to save rendered translation."))}
    end
  end

  defp do_ai_translate(socket, block_id) do
    current_user = socket.assigns.current_scope.current_user
    page = socket.assigns.page
    block = Enum.find(socket.assigns.blocks, &(&1["id"] == block_id))

    if block do
      context = %{
        volume_description: volume_description(page),
        page_description: page.description,
        neighbors: neighbor_texts(socket.assigns.blocks, block_id)
      }

      req_opts = Application.get_env(:medoru, :manga_translate_req_opts, [])

      require Logger

      Logger.info(
        "manga ai_translate block=#{block_id} target_locale=#{socket.assigns.display_locale}"
      )

      case AIManga.translate_block(block["text"], context,
             req_opts: req_opts,
             target_locale: socket.assigns.display_locale
           ) do
        {:ok, translated} ->
          AI.Quota.consume(current_user)
          save_translation_segment(socket, block_id, translated, "ai")

        {:error, _reason} ->
          {:noreply,
           put_flash(socket, :error, gettext("AI translation failed. Please try again."))}
      end
    else
      {:noreply, socket}
    end
  end

  defp save_translation_segment(socket, block_id, text, source, locale \\ nil) do
    page = socket.assigns.page
    locale = locale || socket.assigns.display_locale
    block_id = String.to_integer(to_string(block_id))
    text = String.trim(text)

    if text == "" do
      {:noreply, put_flash(socket, :error, gettext("Translation cannot be empty."))}
    else
      segments =
        socket.assigns.segments
        |> Map.put(block_id, %{"text" => text, "source" => source})

      case Manga.upsert_translation(page.id, locale, segments) do
        {:ok, _translation} ->
          socket =
            socket
            |> assign(:segments, segments)
            |> put_flash(:info, gettext("Translation saved."))

          socket =
            if snapshot_exists?(page, locale) do
              push_event(socket, "manga:render_and_save", %{"locale" => locale})
            else
              socket
            end

          {:noreply, socket}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to save translation."))}
      end
    end
  end

  defp snapshot_exists?(page, locale) do
    (page.rendered_translations || %{})[locale] != nil
  end

  defp blocks(page) do
    (page.ocr_text || %{"blocks" => []})
    |> Map.get("blocks", [])
    |> Enum.sort_by(& &1["id"])
  end

  defp segments_for(page_id, locale) do
    case Manga.get_translation(page_id, locale) do
      {:ok, translation} ->
        for {block_id, segment} <- translation.segments || %{}, into: %{} do
          {normalize_block_id(block_id), segment}
        end

      {:error, :not_found} ->
        %{}
    end
  end

  defp normalize_block_id(id) when is_integer(id), do: id
  defp normalize_block_id(id) when is_binary(id), do: String.to_integer(id)
  defp normalize_block_id(id) when is_float(id), do: trunc(id)

  defp parse_block_id(block_id) when is_integer(block_id), do: {:ok, block_id}

  defp parse_block_id(block_id) when is_binary(block_id) do
    {:ok, String.to_integer(block_id)}
  rescue
    ArgumentError -> :error
  end

  defp parse_block_id(_), do: :error

  defp parse_box(params) do
    with {:ok, x} <- parse_coord(params, "x"),
         {:ok, y} <- parse_coord(params, "y"),
         {:ok, w} <- parse_coord(params, "w"),
         {:ok, h} <- parse_coord(params, "h") do
      {:ok, %{"x" => x, "y" => y, "w" => max(w, 0.01), "h" => max(h, 0.01)}}
    end
  end

  defp parse_coord(params, key) do
    case Float.parse(to_string(params[key] || "")) do
      {value, ""} when value >= 0.0 and value <= 1.0 -> {:ok, value}
      _ -> :error
    end
  end

  defp overlay_text(block, segments) do
    case Map.get(segments, block["id"]) do
      %{"text" => text} when is_binary(text) and text != "" -> text
      _ -> block["text"]
    end
  end

  # Translations in a horizontal language (e.g. en/bg) render left-to-right
  # even inside a vertical block; only the original Japanese (or a ja segment)
  # keeps the vertical writing mode.
  defp block_vertical_display(block, segments, display_locale) do
    has_segment =
      case Map.get(segments, block["id"]) do
        %{"text" => text} when is_binary(text) and text != "" -> true
        _ -> false
      end

    block["vertical"] == true and (not has_segment or display_locale == "ja")
  end

  defp selected_font_scale(%{"font_scale" => scale}) when is_number(scale), do: scale
  defp selected_font_scale(_block), do: 1.0

  defp volume_description(%{volume: %{description: description}})
       when is_binary(description),
       do: description

  defp volume_description(_page), do: nil

  defp neighbor_texts(blocks, block_id) do
    blocks
    |> Enum.reject(&(&1["id"] == block_id))
    |> Enum.take(3)
    |> Enum.map(& &1["text"])
  end

  defp site_locale(socket) do
    locale = socket.assigns.current_scope[:locale]

    if locale in @locales, do: locale, else: "en"
  end

  defp selected_block(%{selected_block_id: nil}), do: nil

  defp selected_block(%{selected_block_id: id, blocks: blocks}) do
    Enum.find(blocks, &(&1["id"] == id))
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :selected_block, selected_block(assigns))
    assigns = assign(assigns, :selected_segment, selected_segment(assigns))
    assigns = assign(assigns, :rendered_path, rendered_path(assigns))

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} socket={@socket}>
      <div class="max-w-6xl mx-auto px-4 py-8">
        <div class="flex flex-wrap items-center justify-between gap-4 mb-6">
          <h1 class="text-3xl font-bold text-base-content">{gettext("Manga page")}</h1>

          <div class="flex items-center gap-3">
            <label class="text-sm text-base-content/70">{gettext("Display language")}</label>
            <form phx-change="set_locale" id="locale-form">
              <select
                name="locale"
                class="select select-bordered select-sm"
                aria-label={gettext("Display language")}
              >
                <option
                  :for={locale <- ["en", "bg", "ja"]}
                  value={locale}
                  selected={locale == @display_locale}
                >
                  {locale}
                </option>
              </select>
            </form>
          </div>
        </div>

        <div
          id="manga-reader"
          phx-hook="MangaReader"
          data-image-url={@page.image_path}
          data-locale={@display_locale}
          data-blocks={Jason.encode!(@blocks)}
          data-segments={json_encode(@segments)}
          data-boxes-editable={to_string(@boxes_editable)}
        >
          <div
            class="relative inline-block w-full select-none [container-type:inline-size]"
            id="manga-page-container"
          >
            <img
              src={@page.image_path}
              alt={gettext("Manga page")}
              class="w-full h-auto block rounded-lg shadow-xl"
              crossorigin="anonymous"
            />
            <div
              :for={block <- @blocks}
              id={"block-#{block["id"]}"}
              data-block-id={block["id"]}
              class={[
                "manga-block absolute cursor-pointer rounded-sm transition-colors hover:bg-primary/20 hover:outline hover:outline-1 hover:outline-primary",
                @selected_block_id == block["id"] && "bg-primary/20 outline outline-1 outline-primary",
                @boxes_editable && "cursor-move"
              ]}
              style={
                "left: #{block["box"]["x"] * 100}%; top: #{block["box"]["y"] * 100}%; " <>
                  "width: #{block["box"]["w"] * 100}%; height: #{block["box"]["h"] * 100}%;"
              }
              phx-click="select_block"
              phx-value-block_id={block["id"]}
              title={block["text"]}
            >
              <div
                :if={@boxes_editable}
                class="manga-block-resize absolute bottom-0 right-0 w-4 h-4 bg-primary cursor-nwse-resize rounded-tl opacity-80 hover:opacity-100"
              />
              <span class="sr-only">{block["text"]}</span>
              <div
                :if={@show_text_on_image}
                data-vertical={to_string(block_vertical_display(block, @segments, @display_locale))}
                data-font-scale={to_string(selected_font_scale(block))}
                class={[
                  "manga-block-text absolute inset-0 overflow-hidden pointer-events-none text-left bg-white/90 text-neutral-900 p-[0.4em]",
                  block_vertical_display(block, @segments, @display_locale) &&
                    "[writing-mode:vertical-rl]"
                ]}
                style="line-height: 1.2;"
              >
                {overlay_text(block, @segments)}
              </div>
            </div>
          </div>

          <div class="flex flex-wrap gap-3 mt-4">
            <button
              type="button"
              phx-click="toggle_box_editing"
              class={[
                "btn btn-sm",
                @boxes_editable && "btn-warning",
                !@boxes_editable && "btn-outline"
              ]}
            >
              {if(@boxes_editable,
                do: gettext("Lock boxes"),
                else: gettext("Edit boxes")
              )}
            </button>
            <button
              type="button"
              phx-click="toggle_text_on_image"
              class="btn btn-outline btn-sm"
            >
              {if(@show_text_on_image,
                do: gettext("Hide text on image"),
                else: gettext("Show text on image")
              )}
            </button>
            <button
              type="button"
              phx-click="toggle_text_panel"
              class="btn btn-outline btn-sm"
            >
              {if(@show_text_panel,
                do: gettext("Hide extracted text"),
                else: gettext("Show extracted text")
              )}
            </button>
            <button
              type="button"
              id="save-rendered-button"
              data-manga-action="save"
              class="btn btn-primary btn-sm"
            >
              {gettext("Save rendered")}
            </button>
            <button
              type="button"
              id="download-rendered-button"
              data-manga-action="download"
              class="btn btn-outline btn-sm"
            >
              {gettext("Download rendered")}
            </button>
            <span :if={@rendered_path} class="text-sm text-base-content/60 self-center">
              <a href={@rendered_path} target="_blank" rel="noopener">
                {gettext("View saved rendering")}
              </a>
            </span>
          </div>
        </div>

        <div :if={@show_text_panel} class="card bg-base-200/60 mt-4">
          <div class="card-body p-4">
            <p :if={@blocks == []} class="text-sm text-base-content/60">
              {gettext("No text extracted yet. Use \"Extract text\" on the volume page.")}
            </p>
            <ul :if={@blocks != []} class="space-y-1">
              <li :for={block <- @blocks}>
                <button
                  type="button"
                  phx-click="select_block"
                  phx-value-block_id={block["id"]}
                  class={"text-left w-full px-2 py-1 rounded text-sm hover:bg-primary/10 " <> if(@selected_block_id == block["id"], do: "bg-primary/20", else: "")}
                >
                  <span class="text-base-content/40 mr-2">#{block["id"]}</span>
                  <span :if={block["vertical"]} class="badge badge-xs badge-ghost mr-1">
                    {gettext("vertical")}
                  </span>
                  {block["text"]}
                </button>
              </li>
            </ul>
          </div>
        </div>

        <div :if={@selected_block} class="card bg-base-100 shadow-xl mt-6">
          <div class="card-body">
            <div class="flex flex-wrap items-start justify-between gap-4">
              <div>
                <h2 class="card-title">{gettext("Block")} #{@selected_block["id"]}</h2>
                <p class="mt-2 text-lg whitespace-pre-wrap">{@selected_block["text"]}</p>
              </div>
              <div class="flex flex-wrap gap-2">
                <a
                  href={~p"/words/#{@selected_block["text"]}"}
                  target="_blank"
                  rel="noopener"
                  class="btn btn-outline btn-sm"
                >
                  {gettext("Look up")}
                </a>
                <div
                  class="flex items-center gap-1 self-center"
                  title={gettext("Text size in this box")}
                >
                  <button
                    type="button"
                    phx-click="set_block_font_scale"
                    phx-value-block_id={@selected_block["id"]}
                    phx-value-scale={Float.round(selected_font_scale(@selected_block) - 0.1, 2)}
                    class="btn btn-xs btn-outline"
                  >
                    −
                  </button>
                  <span class="text-xs text-base-content/60 w-11 text-center">
                    {round(selected_font_scale(@selected_block) * 100)}%
                  </span>
                  <button
                    type="button"
                    phx-click="set_block_font_scale"
                    phx-value-block_id={@selected_block["id"]}
                    phx-value-scale={Float.round(selected_font_scale(@selected_block) + 0.1, 2)}
                    class="btn btn-xs btn-outline"
                  >
                    +
                  </button>
                </div>
                <button
                  :if={not @compare}
                  type="button"
                  phx-click="toggle_compare"
                  class="btn btn-outline btn-sm"
                >
                  {gettext("Compare")}
                </button>
                <button
                  :if={@ai_enabled}
                  type="button"
                  phx-click="ai_translate_block"
                  phx-value-block_id={@selected_block["id"]}
                  class="btn btn-secondary btn-sm"
                >
                  {gettext("AI translate")}
                </button>
                <span
                  :if={not @ai_enabled}
                  class="text-sm text-base-content/50 self-center"
                >
                  {gettext("AI translation is not enabled for your account.")}
                </span>
              </div>
            </div>

            <div :if={@compare} class="mt-4">
              <button type="button" phx-click="toggle_compare" class="btn btn-ghost btn-xs mb-2">
                {gettext("Close compare")}
              </button>
              <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
                <div class="bg-base-200 rounded-lg p-3">
                  <div class="text-xs uppercase text-base-content/50 mb-1">{gettext("Original")}</div>
                  <p class="whitespace-pre-wrap">{@selected_block["text"]}</p>
                </div>
                <div class="bg-base-200 rounded-lg p-3">
                  <div class="text-xs uppercase text-base-content/50 mb-1">
                    {gettext("Your translation")}
                  </div>
                  <p class="whitespace-pre-wrap">
                    {user_segment_text(@segments, @selected_block["id"])}
                  </p>
                </div>
                <div class="bg-base-200 rounded-lg p-3">
                  <div class="text-xs uppercase text-base-content/50 mb-1">
                    {gettext("AI translation")}
                  </div>
                  <p class="whitespace-pre-wrap">
                    {ai_segment_text(@segments, @selected_block["id"])}
                  </p>
                </div>
              </div>
            </div>

            <div :if={not @compare} class="mt-4">
              <div :if={@selected_segment} class="mb-3">
                <span class={["badge badge-sm", badge_class(@selected_segment)]}>
                  {segment_source_label(@selected_segment)}
                </span>
                <p class="inline ml-2 whitespace-pre-wrap">{@selected_segment["text"]}</p>
              </div>

              <form
                phx-submit="save_segment"
                id="segment-form"
                class="flex flex-wrap gap-2 items-center"
              >
                <input type="hidden" name="block_id" value={@selected_block["id"]} />
                <input
                  type="text"
                  name="text"
                  value={(@selected_segment && @selected_segment["text"]) || ""}
                  placeholder={gettext("Translate yourself")}
                  class="input input-bordered input-sm flex-1 min-w-64"
                  aria-label={gettext("Translation")}
                />
                <button type="submit" class="btn btn-primary btn-sm">
                  {gettext("Save")}
                </button>
              </form>
            </div>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp selected_segment(%{selected_block: nil}), do: nil

  defp selected_segment(%{selected_block: block, segments: segments}) do
    Map.get(segments, block["id"])
  end

  defp rendered_path(%{page: page, display_locale: locale}) do
    (page.rendered_translations || %{})[locale]
  end

  defp user_segment_text(segments, block_id) do
    case Map.get(segments, block_id) do
      %{"source" => "user", "text" => text} -> text
      _ -> gettext("No translation yet.")
    end
  end

  defp ai_segment_text(segments, block_id) do
    case Map.get(segments, block_id) do
      %{"source" => "ai", "text" => text} -> text
      _ -> gettext("No AI translation yet.")
    end
  end

  defp badge_class(%{"source" => "ai"}), do: "badge-secondary"
  defp badge_class(_segment), do: "badge-primary"

  defp segment_source_label(%{"source" => "ai"}), do: gettext("AI")
  defp segment_source_label(_segment), do: gettext("You")

  defp json_encode(data) do
    case Jason.encode(data) do
      {:ok, json} -> json
      {:error, _} -> "{}"
    end
  end
end
