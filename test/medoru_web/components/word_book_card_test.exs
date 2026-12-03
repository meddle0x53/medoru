defmodule MedoruWeb.WordBookCardTest do
  use MedoruWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Medoru.Content.Word

  test "renders both faces with configured content" do
    word = %Word{
      id: Ecto.UUID.generate(),
      text: "食べる",
      reading: "たべる",
      meaning: "to eat",
      difficulty: 5,
      usage_frequency: 42,
      image_path: "/images/words/eat.png",
      pronunciation_path: "/audio/eat.mp3",
      example_sentence: "私はりんごを食べる。 / 彼はパンを食べる。",
      example_meaning: "I eat an apple. / He eats bread.",
      translations: %{
        "bg" => %{"meaning" => "ям", "example" => "Аз ям ябълка. / Той яде хляб."}
      }
    }

    front = %{
      "show_image" => true,
      "show_sound" => true,
      "show_reading" => true,
      "show_level" => true,
      "show_frequency" => true,
      "meanings" => ["en", "bg"],
      "examples" => ["en", "bg", "ja"],
      "example_count" => 2
    }

    html =
      render_component(&MedoruWeb.WordBookCard.card/1,
        id: "smoke-card",
        word: word,
        front_config: front,
        back_config: %{},
        card_shape: "rectangle",
        front_background: "sakura",
        back_background: "word_image",
        download: true
      )

    assert html =~ ~s(id="smoke-card-front")
    assert html =~ ~s(id="smoke-card-back")
    assert html =~ ~s(data-share-front="smoke-card-front")
    assert html =~ ~s(data-share-back="smoke-card-back")
    assert html =~ ~s(data-filename="medoru-smoke-card")
    assert html =~ "medoru.net"
    assert html =~ "食べる"
    assert html =~ "たべる (taberu)"
    assert html =~ "to eat"
    assert html =~ "ям"
    assert html =~ "私はりんごを食べる。"
    assert html =~ "彼はパンを食べる。"
    assert html =~ "I eat an apple."
    assert html =~ "Той яде хляб."
    assert html =~ "N5"
    assert html =~ "Common word"
    assert html =~ "background-image"
    assert html =~ "/images/word_book/backgrounds/sakura.svg"
    # "word_image" resolves to the word's own image as the back background
    assert html =~ "url(&#39;/images/words/eat.png&#39;)"
    assert html =~ "/audio/eat.mp3"
    assert html =~ "event.stopPropagation()"
  end

  test "flipped attr controls the flipped class and disables the JS toggle" do
    word = %Word{id: Ecto.UUID.generate(), text: "水", reading: "みず", meaning: "water"}

    controlled =
      render_component(&MedoruWeb.WordBookCard.card/1,
        id: "ctl-card",
        word: word,
        flipped: true
      )

    assert controlled =~ ~r/word-book-card-inner[^"]*word-book-card-flipped/
    refute controlled =~ ~s(phx-click="[[&quot;toggle&quot;)

    unflipped =
      render_component(&MedoruWeb.WordBookCard.card/1,
        id: "ctl-card",
        word: word,
        flipped: false
      )

    refute unflipped =~ ~r/word-book-card-inner[^"]*word-book-card-flipped/

    uncontrolled =
      render_component(&MedoruWeb.WordBookCard.card/1, id: "unctl-card", word: word)

    refute uncontrolled =~ ~r/word-book-card-inner[^"]*word-book-card-flipped/
    assert uncontrolled =~ "toggle"
  end

  test "reading-only face does not leak example sentences" do
    word = %Word{
      id: Ecto.UUID.generate(),
      text: "食べる",
      reading: "たべる",
      meaning: "to eat",
      example_sentence: "私はりんごを食べる。",
      example_meaning: "I eat an apple."
    }

    html =
      render_component(&MedoruWeb.WordBookCard.card/1,
        id: "reading-only-card",
        word: word,
        front_config: %{"show_reading" => true},
        back_config: %{"show_reading" => true, "example_count" => 1},
        card_shape: "rectangle"
      )

    assert html =~ "たべる (taberu)"
    refute html =~ "私はりんごを食べる。"
  end

  test "english-only examples render no Japanese sentence" do
    word = %Word{
      id: Ecto.UUID.generate(),
      text: "食べる",
      reading: "たべる",
      meaning: "to eat",
      example_sentence: "私はりんごを食べる。",
      example_meaning: "I eat an apple."
    }

    html =
      render_component(&MedoruWeb.WordBookCard.card/1,
        id: "en-example-card",
        word: word,
        front_config: %{"examples" => ["en"]},
        back_config: %{},
        card_shape: "rectangle"
      )

    assert html =~ "I eat an apple."
    refute html =~ "私はりんごを食べる。"
  end

  test "face can hide the word text while keeping other content" do
    word = %Word{
      id: Ecto.UUID.generate(),
      text: "食べる",
      reading: "たべる",
      meaning: "to eat"
    }

    html =
      render_component(&MedoruWeb.WordBookCard.card/1,
        id: "no-word-card",
        word: word,
        front_config: %{"show_word" => false, "show_reading" => true},
        back_config: %{"show_word" => false, "meanings" => ["en"]},
        card_shape: "rectangle"
      )

    refute html =~ "食べる"
    assert html =~ "たべる (taberu)"
    assert html =~ "to eat"
  end

  test "custom text renders above the word on both faces" do
    word = %Word{
      id: Ecto.UUID.generate(),
      text: "食べる",
      reading: "たべる",
      meaning: "to eat"
    }

    html =
      render_component(&MedoruWeb.WordBookCard.card/1,
        id: "custom-text-card",
        word: word,
        front_config: %{},
        back_config: %{},
        card_shape: "rectangle",
        custom_text: "Word Of The Day"
      )

    # Both faces show the header, and it sits above the Japanese word
    assert html |> String.split("Word Of The Day") |> length() == 3

    {header_pos, _} = :binary.match(html, "Word Of The Day")
    {word_pos, _} = :binary.match(html, "食べる")
    assert header_pos < word_pos
  end

  test "no custom text header when not set" do
    word = %Word{id: Ecto.UUID.generate(), text: "食べる", meaning: "to eat"}

    html =
      render_component(&MedoruWeb.WordBookCard.card/1,
        id: "no-custom-text-card",
        word: word,
        front_config: %{},
        back_config: %{},
        card_shape: "rectangle"
      )

    refute html =~ "uppercase tracking-widest"
  end

  test "board_card renders a word_book post from its snapshot" do
    book_id = Ecto.UUID.generate()

    post = %Medoru.WhiteBoard.BoardPost{
      id: Ecto.UUID.generate(),
      post_type: "word_book",
      card_data: %{
        "book_id" => book_id,
        "title" => "Board Book",
        "author_name" => "Board Author",
        "word_count" => 5,
        "theme" => "sakura",
        "cover_image" => nil
      }
    }

    html = render_component(&MedoruWeb.WordBookCard.board_card/1, post: post)

    assert html =~ "Board Book"
    assert html =~ "Board Author"
    assert html =~ "5 words"
    assert html =~ ~s(href="/word-books/#{book_id}")
    assert html =~ "Open book"
  end

  test "board_card renders nothing for a word_book post without a book_id" do
    post = %Medoru.WhiteBoard.BoardPost{
      id: Ecto.UUID.generate(),
      post_type: "word_book",
      card_data: %{"title" => "Broken"}
    }

    html = render_component(&MedoruWeb.WordBookCard.board_card/1, post: post)

    assert html =~ ""
    refute html =~ "Broken"
    refute html =~ ~s(href="/word-books/)
  end
end
