defmodule MedoruWeb.WordSetLive.Flashcards do
  @moduledoc """
  Flashcard viewer for a word set.

  Shows every word of the set as a word-book card (front: word, reading,
  audio, picture; back: English + Bulgarian meanings), in random order with
  a random starting side. Click / Enter / → flips the card and then advances;
  ← / Backspace flips back and then goes to the previous card. Advancing past
  the last card or going back before the first exits to the word set.

  Known quirk: Enter on a focused element fires both the click and the
  window keydown handler, which can advance twice; and clicking the audio
  control bubbles to the card wrapper and advances the card (same as the
  word-book viewer, where it flips the card).
  """
  use MedoruWeb, :live_view
  use Gettext, backend: MedoruWeb.Gettext

  alias Medoru.Learning.WordSets
  alias MedoruWeb.WordBookCard

  @front_config %{
    "show_word" => true,
    "show_reading" => true,
    "show_sound" => true,
    "show_image" => true
  }
  @back_config %{
    "show_word" => true,
    "show_reading" => true,
    "meanings" => ["en", "bg"]
  }

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    word_set = WordSets.get_word_set!(id)
    words = WordSets.list_words_for_set(id)

    if words == [] do
      {:ok,
       socket
       |> put_flash(:error, gettext("Add words to the set first."))
       |> push_navigate(to: ~p"/words/sets/#{word_set.id}")}
    else
      {:ok,
       socket
       |> assign(:page_title, gettext("Flashcards"))
       |> assign(:word_set, word_set)
       |> assign(:deck, Enum.shuffle(words))
       |> assign(:index, 0)
       |> assign(:flipped, false)
       |> assign(:start_side, random_side())
       |> assign(:front_config, @front_config)
       |> assign(:back_config, @back_config)}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="max-w-2xl mx-auto px-4 py-8" phx-window-keydown="handle_key">
        <div class="text-center mb-6">
          <h1 class="text-2xl font-bold text-base-content">{@word_set.name}</h1>
          <p class="text-secondary mt-1">
            {@index + 1} / {length(@deck)}
          </p>
          <p class="text-sm text-secondary mt-2">
            {gettext("Click, Enter or → to flip and continue · ← or Backspace to go back")}
          </p>
        </div>

        <div
          id="flashcard-stage"
          phx-click="advance"
          class="cursor-pointer select-none w-72 sm:w-80 mx-auto"
        >
          <WordBookCard.card
            id={"flashcard-#{@index}"}
            word={current_word(@deck, @index)}
            flipped={showing(@start_side, @flipped) == :back}
            card_shape="rectangle"
            front_config={@front_config}
            back_config={@back_config}
          />
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("advance", _params, socket) do
    {:noreply, do_advance(socket)}
  end

  def handle_event("go_back", _params, socket) do
    {:noreply, do_go_back(socket)}
  end

  def handle_event("handle_key", %{"key" => key}, socket) do
    case key do
      k when k in ["Enter", "ArrowRight"] -> {:noreply, do_advance(socket)}
      k when k in ["ArrowLeft", "Backspace"] -> {:noreply, do_go_back(socket)}
      _ -> {:noreply, socket}
    end
  end

  defp do_advance(socket) do
    %{deck: deck, index: index, flipped: flipped} = socket.assigns

    cond do
      not flipped ->
        assign(socket, :flipped, true)

      index >= length(deck) - 1 ->
        push_navigate(socket, to: ~p"/words/sets/#{socket.assigns.word_set.id}")

      true ->
        socket
        |> assign(:index, index + 1)
        |> assign(:flipped, false)
        |> assign(:start_side, random_side())
    end
  end

  defp do_go_back(socket) do
    %{index: index, flipped: flipped} = socket.assigns

    cond do
      flipped ->
        assign(socket, :flipped, false)

      index == 0 ->
        push_navigate(socket, to: ~p"/words/sets/#{socket.assigns.word_set.id}")

      true ->
        socket
        |> assign(:index, index - 1)
        |> assign(:flipped, false)
        |> assign(:start_side, random_side())
    end
  end

  defp current_word(deck, index), do: Enum.at(deck, index)

  defp random_side, do: Enum.random([:front, :back])

  defp showing(start_side, false), do: start_side
  defp showing(:front, true), do: :back
  defp showing(:back, true), do: :front
end
