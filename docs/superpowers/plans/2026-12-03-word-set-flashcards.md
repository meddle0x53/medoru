# Word Set Flashcards Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a flashcard ("memory cards") viewer to word sets: all words of a set rendered as word-book cards, shown one at a time in random order with a random starting side, navigable by click/Enter/→ (flip, then next) and ←/Backspace (flip back, then previous), exiting to the word set after the last card or before the first.

**Architecture:** A new thin LiveView (`WordSetLive.Flashcards`) reuses the existing `MedoruWeb.WordBookCard.card/1` component. The component gets one small backwards-compatible extension: an optional `flipped` attr so the parent LiveView controls the flip state server-side (needed because keyboard navigation must know the current side). Words are loaded live from the set (no snapshot), shuffled at mount.

**Tech Stack:** Phoenix LiveView, existing `WordBookCard` component, Tailwind.

**Spec:** User request in conversation (2026-12-03): cards generated from all words of a word set, front = word/reading/audio/picture, back = English + Bulgarian meanings, random side shown first, click/Enter/→ flips then advances, ←/Backspace flips back then goes to previous, past the last card or before the first card returns to the word set.

## Global Constraints

- Follow Phoenix v1.8 / LiveView conventions from `AGENTS.md` (Layouts.app wrapper, `<.icon>` component, gettext for all UI strings).
- All new UI strings wrapped in `gettext/1`; run `mix gettext.extract --merge` after adding them.
- Do not modify deployed migrations; no schema changes are needed for this feature.
- `WordBookCard` change must be backwards compatible: existing callers (word book viewer, designer, present, white board) pass no `flipped` attr and must render exactly as before.

## Review Focus

- **Enter on a focused element** (e.g. a button clicked earlier) fires both the click and `phx-window-keydown` → potential double advance. Acceptable for v1; note in the LiveView moduledoc.
- **Clicking the audio control** on a card bubbles to the card wrapper's `phx-click="advance"` → card advances when pressing play. Matches existing word-book behavior (audio click flips there too); accepted.
- **Single-word set**: deck of 1 — advance from the back exits to the set; ← on it exits. Covered by a test in Task 3.
- **Words missing image/audio/bg translation**: card must still render; bg meaning falls back to English via `WordBookCard.meaning_for/2`. Covered by a test in Task 3 (word without `image_path`/`pronunciation_path`/translations).
- **Direct URL access by a non-owner**: flashcards are read-only and allowed for any authenticated viewer (same as viewing the set page); a nonexistent set id raises `Ecto.NoResultsError` → 404. No owner gate.

---

### Task 1: `flipped` attr on `WordBookCard.card/1`

**Files:**
- Modify: `lib/medoru_web/components/word_book_card.ex:21-56`
- Test: `test/medoru_web/components/word_book_card_test.exs`

**Interfaces:**
- Produces: `WordBookCard.card/1` accepts a new attr `flipped` (`:any`, default `nil`).
  - `flipped: nil` (default) → current behavior: inner div has `phx-click={JS.toggle_class("word-book-card-flipped")}`, no flipped class.
  - `flipped: true/false` → inner div has NO `phx-click` toggle; the `word-book-card-flipped` class is present when `true`, absent when `false`. Click handling is the caller's responsibility.
- Consumed by: Task 3 (`WordSetLive.Flashcards`).

- [ ] **Step 1: Write the failing tests**

Add to `test/medoru_web/components/word_book_card_test.exs` (mirror the existing word map from the first test):

```elixir
test "flipped attr controls the flipped class and disables the JS toggle" do
  word = %Word{id: Ecto.UUID.generate(), text: "水", reading: "みず", meaning: "water"}

  controlled =
    render_component(&MedoruWeb.WordBookCard.card/1,
      id: "ctl-card",
      word: word,
      flipped: true
    )

  assert controlled =~ "word-book-card-flipped"
  refute controlled =~ ~s(phx-click="[[&quot;toggle&quot;)

  unflipped =
    render_component(&MedoruWeb.WordBookCard.card/1,
      id: "ctl-card",
      word: word,
      flipped: false
    )

  refute unflipped =~ "word-book-card-flipped"

  uncontrolled =
    render_component(&MedoruWeb.WordBookCard.card/1, id: "unctl-card", word: word)

  refute uncontrolled =~ "word-book-card-flipped"
  assert uncontrolled =~ "toggle"
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/medoru_web/components/word_book_card_test.exs`
Expected: FAIL — `flipped` is not a supported attr / class assertions fail.

- [ ] **Step 3: Implement the `flipped` attr in `lib/medoru_web/components/word_book_card.ex`**

Add after the `custom_text` attr (line ~41):

```elixir
attr :flipped, :any,
  default: nil,
  doc:
    "nil = uncontrolled CSS flip on click (default); true/false = caller controls the flip state and click handling"
```

In `card/1`, change the inner div (lines 52-56) to:

```heex
<div
  id={"#{@id}-inner"}
  class={[
    "word-book-card-inner",
    shape_class(@card_shape),
    @flipped == true && "word-book-card-flipped"
  ]}
  phx-click={@flipped == nil && JS.toggle_class("word-book-card-flipped")}
>
```

(`@flipped == nil && ...` yields `false`, which Phoenix.HTML renders as no attribute.)

- [ ] **Step 4: Run tests to verify they pass**

Run: `mix test test/medoru_web/components/word_book_card_test.exs test/medoru_web/live/word_book_live`
Expected: PASS, including all pre-existing word book tests (backwards compatibility).

- [ ] **Step 5: Commit**

```bash
git add lib/medoru_web/components/word_book_card.ex test/medoru_web/components/word_book_card_test.exs
git commit -m "feat: add controlled flipped attr to WordBookCard"
```

---

### Task 2: `WordSets.list_words_for_set/1`

**Files:**
- Modify: `lib/medoru/learning/word_sets.ex` (add after `get_word_set_with_words_paginated/2`, ~line 139)
- Test: `test/medoru/learning/word_sets_test.exs`

**Interfaces:**
- Produces: `WordSets.list_words_for_set(word_set_id :: Ecto.UUID.t()) :: [Medoru.Content.Word.t()]` — all words of the set, ordered the same way as `get_word_set_with_words_paginated/2` (match its `order_by`). Consumed by Task 3.

- [ ] **Step 1: Write the failing test**

Add to `test/medoru/learning/word_sets_test.exs` (use the `word_set_fixture`/`word_fixture`/`add_word_to_set` pattern from `test/medoru_web/live/word_set_live/card_game_test.exs:12-29`):

```elixir
test "list_words_for_set/1 returns all words of the set" do
  user = user_fixture()
  word_set = word_set_fixture(%{user_id: user.id})
  other_set = word_set_fixture(%{user_id: user.id})

  words =
    for i <- 1..3 do
      word = word_fixture(%{meaning: "meaning #{i}"})
      {:ok, _} = WordSets.add_word_to_set(word_set, word.id)
      word
    end

  other_word = word_fixture(%{meaning: "other"})
  {:ok, _} = WordSets.add_word_to_set(other_set, other_word.id)

  result = WordSets.list_words_for_set(word_set.id)

  assert Enum.map(result, & &1.id) |> Enum.sort() ==
           Enum.map(words, & &1.id) |> Enum.sort()
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/medoru/learning/word_sets_test.exs`
Expected: FAIL — `list_words_for_set/1 is undefined`.

- [ ] **Step 3: Implement `list_words_for_set/1`**

Query `Word` joined through `WordSetWord` on `word_set_id`, with the same `order_by` as `get_word_set_with_words_paginated/2` (read that function first and copy its ordering).

- [ ] **Step 4: Run test to verify it passes**

Run: `mix test test/medoru/learning/word_sets_test.exs`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/medoru/learning/word_sets.ex test/medoru/learning/word_sets_test.exs
git commit -m "feat: add WordSets.list_words_for_set/1"
```

---

### Task 3: `WordSetLive.Flashcards` LiveView + route

**Files:**
- Create: `lib/medoru_web/live/word_set_live/flashcards.ex`
- Modify: `lib/medoru_web/router.ex:53` (add route in the `:word_sets` live_session)
- Test: `test/medoru_web/live/word_set_live/flashcards_test.exs`

**Interfaces:**
- Consumes: `WordBookCard.card/1` with `flipped:` attr (Task 1); `WordSets.list_words_for_set/1` (Task 2).
- Produces: route `/words/sets/:id/flashcards` → `WordSetLive.Flashcards`. UI events `advance`, `go_back`, `handle_key` (keyboard). Task 4 links to the route.

Behavior contract (pinned decisions):
- Mount: load word set (`WordSets.get_word_set!/1`) and `WordSets.list_words_for_set/1`; if the list is empty, redirect to `/words/sets/:id` with flash error "Add words to the set first." (gettext). Otherwise assign `deck: Enum.shuffle(words)`, `index: 0`, `flipped: false`, `start_side: Enum.random([:front, :back])`.
- `showing` derived: `if flipped, do: toggle(start_side), else: start_side`; render `<WordBookCard.card id={"flashcard-#{index}"} word={current_word} flipped={showing == :back} card_shape="rectangle" front_config={...} back_config={...}/>` wrapped in a div with `phx-click="advance"`.
- `front_config`: `%{"show_word" => true, "show_reading" => true, "show_sound" => true, "show_image" => true}`
- `back_config`: `%{"show_word" => true, "show_reading" => true, "meanings" => ["en", "bg"]}`
- `advance` event: if `flipped == false` → set `flipped: true`. Else if `index == length(deck) - 1` → `push_navigate` to `/words/sets/:id`. Else → `index + 1`, `flipped: false`, new random `start_side`.
- `go_back` event: if `flipped == true` → set `flipped: false`. Else if `index == 0` → `push_navigate` to `/words/sets/:id`. Else → `index - 1`, `flipped: false`, new random `start_side`.
- Root template div has `phx-window-keydown="handle_key"`; `handle_key` maps `"Enter"`/`"ArrowRight"` → same logic as `advance`, `"ArrowLeft"`/`"Backspace"` → same as `go_back` (delegate to shared private functions), other keys ignored. Follow the `Layouts.app flash={@flash} current_scope={@current_scope}` wrapper convention.
- Page chrome: word set name, a `index + 1 / total` counter, and a small hint line (gettext) explaining the keys.

- [ ] **Step 1: Write the failing tests**

Create `test/medoru_web/live/word_set_live/flashcards_test.exs`, using the fixture pattern from `card_game_test.exs:12-29` (a `set_with_words(conn, n)` helper: user, word set, n words added via `WordSets.add_word_to_set`, `log_in_user`).

```elixir
test "shows a card and advances/flips with click", %{conn: conn} do
  # 3-word set; mount, assert word set name and "1 / 3" counter render.
  # Record whether the flipped class is present initially (start side is random),
  # render_click "advance" on the wrapper → flipped class state is inverted.
  # render_click "advance" again → counter shows "2 / 3".
end

test "exits to the word set after the last card's second side", %{conn: conn} do
  # 2-word set. Click "advance" twice per card (flip, then next).
  # After the 4th click: assert_redirect(view, ~p"/words/sets/#{word_set.id}").
end

test "go_back on the first card exits to the word set", %{conn: conn} do
  # mount, render_click "go_back" → assert_redirect to /words/sets/:id
end

test "keyboard events drive the same navigation", %{conn: conn} do
  # render_keydown(view, "handle_key", %{"key" => "ArrowRight"}) twice → counter "2 / 2"
  # render_keydown(view, "handle_key", %{"key" => "Backspace"}) → counter "1 / 2"
  # render_keydown(view, "handle_key", %{"key" => "Backspace"}) → assert_redirect to set
end

test "single-word set exits after its back side", %{conn: conn} do
  # 1-word set; advance, advance → assert_redirect to set
end

test "renders a word without image, audio, or translations", %{conn: conn} do
  # word_fixture with image_path: nil, pronunciation_path: nil, translations: %{}
  # mount renders the word text without crashing
end

test "empty set redirects back with flash", %{conn: conn} do
  # word set with no words → live(conn, ...) redirects to /words/sets/:id
end
```

Note for the implementer: because the start side is random, never assert a specific initial side — only assert that the flipped-class state *changes* on flip and that counters/redirects are correct.

- [ ] **Step 2: Run tests to verify they fail**

Run: `mix test test/medoru_web/live/word_set_live/flashcards_test.exs`
Expected: FAIL — route/module does not exist.

- [ ] **Step 3: Implement the LiveView and route**

- Add to `router.ex` in the `:word_sets` live_session after the `/:id/cards` line:
  `live "/:id/flashcards", WordSetLive.Flashcards`
- Create `lib/medoru_web/live/word_set_live/flashcards.ex` per the behavior contract above. Extract the advance/go_back logic into private functions returning updated assigns so `advance`/`go_back`/`handle_key` share them. Handle the exit case with `{:noreply, push_navigate(socket, to: ~p"/words/sets/#{word_set.id}")}`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `mix test test/medoru_web/live/word_set_live/flashcards_test.exs`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/medoru_web/live/word_set_live/flashcards.ex lib/medoru_web/router.ex test/medoru_web/live/word_set_live/flashcards_test.exs
git commit -m "feat: flashcard viewer for word sets"
```

---

### Task 4: Flashcards entry point on the word set page + gettext

**Files:**
- Modify: `lib/medoru_web/live/word_set_live/show.ex` (after the Memory Card Game section, ~line 678)
- Modify: `priv/gettext/*/LC_MESSAGES/default.po` via extraction

**Interfaces:**
- Consumes: route from Task 3.

- [ ] **Step 1: Write the failing test**

Add to a word set show LiveView test (create `test/medoru_web/live/word_set_live/show_test.exs` only if none exists; otherwise add to the existing one):

```elixir
test "shows a Flashcards section linking to the flashcards page", %{conn: conn} do
  user = user_fixture()
  word_set = word_set_fixture(%{user_id: user.id})
  conn = log_in_user(conn, user)

  {:ok, _view, html} = live(conn, ~p"/words/sets/#{word_set.id}")

  assert html =~ "Flashcards"
  assert html =~ "/words/sets/#{word_set.id}/flashcards"
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `mix test test/medoru_web/live/word_set_live`
Expected: FAIL — no Flashcards section.

- [ ] **Step 3: Add the Flashcards section to `show.ex`**

Insert a new card section after the Memory Card Game section (~line 678), NOT wrapped in `@is_owner` (flashcards are read-only, available to any viewer). Mirror the markup of the Memory Game section: heading `gettext("Flashcards")`, description `gettext("Flip through the words of this set as flashcards with word, reading, audio, picture and meanings.")`, and a `.link navigate={~p"/words/sets/#{@word_set.id}/flashcards"}` styled like the "Play" link with a `hero-square-3-stack-3d` icon (verify the icon name renders; fall back to `hero-rectangle-stack`) and label `gettext("Study")`.

Then run `mix gettext.extract --merge` and fill in the `bg` and `ja` translations for the new msgids in `priv/gettext/bg/LC_MESSAGES/default.po` and `priv/gettext/ja/LC_MESSAGES/default.po` (also any new msgids from Task 3: the empty-set flash, the key hint).

- [ ] **Step 4: Run tests to verify they pass**

Run: `mix test test/medoru_web/live/word_set_live`
Expected: PASS

- [ ] **Step 5: Run quality gates and full suite**

Run: `mix format --check-formatted && mix credo --strict && mix test`
Expected: PASS (note: the suite currently has 5 pre-existing failures in `daily_card_game_live_test.exs`, `word_enrichment_test.exs`, and `admin/word_live_test.exs` — unrelated to this feature; everything else must pass).

- [ ] **Step 6: Commit**

```bash
git add lib/medoru_web/live/word_set_live/show.ex priv/gettext test/medoru_web/live/word_set_live
git commit -m "feat: flashcards entry point on word set page"
```
