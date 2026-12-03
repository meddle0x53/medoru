defmodule MedoruWeb.WordSetLive.FlashcardsTest do
  use MedoruWeb.ConnCase

  import Phoenix.LiveViewTest
  import Medoru.AccountsFixtures
  import Medoru.ContentFixtures
  import Medoru.LearningFixtures

  alias Medoru.Learning.WordSets

  defp set_with_words(conn, n) do
    user = user_fixture()
    word_set = word_set_fixture(%{user_id: user.id})

    words =
      1..n
      |> Enum.map_reduce(word_set, fn i, set ->
        word = word_fixture(%{meaning: "meaning #{i}"})
        {:ok, updated_set} = WordSets.add_word_to_set(set, word.id)
        {word, updated_set}
      end)
      |> elem(0)

    %{conn: log_in_user(conn, user), user: user, word_set: word_set, words: words}
  end

  defp flipped?(view) do
    has_element?(view, ".word-book-card-inner.word-book-card-flipped")
  end

  describe "flashcards" do
    test "shows a card and advances/flips with click", %{conn: conn} do
      %{conn: conn, word_set: word_set} = set_with_words(conn, 3)

      {:ok, view, html} = live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      assert html =~ word_set.name
      assert html =~ "1 / 3"
      # the stage fixes the card size so all cards render identically
      assert has_element?(view, "#flashcard-stage.w-72")

      initial = flipped?(view)
      render_click(view, "advance")
      assert flipped?(view) != initial

      render_click(view, "advance")
      assert render(view) =~ "2 / 3"
    end

    test "exits to the word set after the last card's second side", %{conn: conn} do
      %{conn: conn, word_set: word_set} = set_with_words(conn, 2)

      {:ok, view, _html} = live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      render_click(view, "advance")
      render_click(view, "advance")
      assert render(view) =~ "2 / 2"
      render_click(view, "advance")
      render_click(view, "advance")

      assert_redirect(view, ~p"/words/sets/#{word_set.id}")
    end

    test "go_back on the first card exits to the word set", %{conn: conn} do
      %{conn: conn, word_set: word_set} = set_with_words(conn, 2)

      {:ok, view, _html} = live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      render_click(view, "go_back")

      assert_redirect(view, ~p"/words/sets/#{word_set.id}")
    end

    test "go_back flips back before going to the previous card", %{conn: conn} do
      %{conn: conn, word_set: word_set} = set_with_words(conn, 2)

      {:ok, view, _html} = live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      initial = flipped?(view)
      render_click(view, "advance")
      assert flipped?(view) != initial

      render_click(view, "go_back")
      assert flipped?(view) == initial
      assert render(view) =~ "1 / 2"
    end

    test "keyboard events drive the same navigation", %{conn: conn} do
      %{conn: conn, word_set: word_set} = set_with_words(conn, 2)

      {:ok, view, _html} = live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      render_keydown(view, "handle_key", %{"key" => "ArrowRight"})
      render_keydown(view, "handle_key", %{"key" => "Enter"})
      assert render(view) =~ "2 / 2"

      render_keydown(view, "handle_key", %{"key" => "Backspace"})
      assert render(view) =~ "1 / 2"

      render_keydown(view, "handle_key", %{"key" => "ArrowLeft"})
      assert_redirect(view, ~p"/words/sets/#{word_set.id}")
    end

    test "single-word set exits after its back side", %{conn: conn} do
      %{conn: conn, word_set: word_set} = set_with_words(conn, 1)

      {:ok, view, _html} = live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      render_click(view, "advance")
      render_click(view, "advance")

      assert_redirect(view, ~p"/words/sets/#{word_set.id}")
    end

    test "back face shows meanings only, not the word or reading", %{conn: conn} do
      user = user_fixture()
      word_set = word_set_fixture(%{user_id: user.id})
      word = word_fixture(%{meaning: "guessable meaning"})
      {:ok, _} = WordSets.add_word_to_set(word_set, word.id)
      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      back_html = view |> element("#flashcard-0-back") |> render()
      assert back_html =~ "guessable meaning"
      refute back_html =~ word.text
      refute back_html =~ word.reading
    end

    test "renders a word without image, audio, or translations", %{conn: conn} do
      user = user_fixture()
      word_set = word_set_fixture(%{user_id: user.id})

      word =
        word_fixture(%{
          meaning: "plain",
          image_path: nil,
          pronunciation_path: nil,
          translations: %{}
        })

      {:ok, _} = WordSets.add_word_to_set(word_set, word.id)
      conn = log_in_user(conn, user)

      {:ok, _view, html} = live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      assert html =~ word.text
    end

    test "empty set redirects back with flash", %{conn: conn} do
      user = user_fixture()
      word_set = word_set_fixture(%{user_id: user.id})
      conn = log_in_user(conn, user)

      assert {:error, {:live_redirect, %{to: to}}} =
               live(conn, ~p"/words/sets/#{word_set.id}/flashcards")

      assert to == ~p"/words/sets/#{word_set.id}"
    end
  end
end
