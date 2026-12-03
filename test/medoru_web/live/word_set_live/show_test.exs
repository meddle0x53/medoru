defmodule MedoruWeb.WordSetLive.ShowTest do
  use MedoruWeb.ConnCase

  import Phoenix.LiveViewTest
  import Medoru.AccountsFixtures
  import Medoru.LearningFixtures

  test "shows a Flashcards section linking to the flashcards page", %{conn: conn} do
    user = user_fixture()
    word_set = word_set_fixture(%{user_id: user.id})
    conn = log_in_user(conn, user)

    {:ok, _view, html} = live(conn, ~p"/words/sets/#{word_set.id}")

    assert html =~ "Flashcards"
    assert html =~ "/words/sets/#{word_set.id}/flashcards"
  end
end
