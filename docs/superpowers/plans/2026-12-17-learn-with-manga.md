# Learn with Manga — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Users upload Japanese manga pages, get selectable OCR'd text, translate segments themselves or via OpenAI, compare, and save/download per-language translated page images.

**Architecture:** New `Medoru.Manga` context (collections → volumes → pages → per-locale translations) with a swappable `Medoru.Manga.Ocr` behaviour (Tesseract default, OpenAI vision optional). AI is gated by a new `user_profiles.ai_enabled` admin-controlled flag plus a per-user daily quota, with an env-based bypass for dev/test. Overlay rendering is client-side canvas; rendered PNGs are stored under the existing filesystem-upload pattern.

**Tech Stack:** Phoenix 1.8 LiveView, Ecto/PostgreSQL (JSONB), Req (OpenAI), tesseract binary (server dep), Canvas 2D JS.

**Spec:** `docs/superpowers/specs/2026-12-17-learn-with-manga-design.md`

## Global Constraints

- **Do NOT run `git add` or `git commit`** — the user explicitly forbids agents from touching git. Leave all changes uncommitted in the working tree.
- Never hardcode kanji in tests — use fixtures (project rule).
- `user_profiles.locale` valid values: `en`, `bg`, `ja`; manga translation locales reuse these.
- OCR block JSON shape (verbatim): `%{"blocks" => [%{"id" => 0, "text" => "...", "box" => %{"x" => 0.12, "y" => 0.34, "w" => 0.40, "h" => 0.08}, "vertical" => true}]}` — coordinates normalized 0–1 to the original image.
- Quota: 50 AI calls/day/user, resets at user-local midnight. Config key `:medoru, :ai_daily_quota`.
- Upload size cap for manga: 15 MB; MIME allowlist jpeg/png/webp; storage `Application.get_env(:medoru, :uploads_dir)` + `/manga/<user_id>/`.
- AI gate: `config :medoru, :ai_gate, :strict` (prod default) — bypassed when `:bypass` (set in `dev.exs`/`test.exs`).
- Code gates before claiming done: `mix format`, `mix credo --strict`, `mix test`.
- Multi-agent workspace: only create/modify the files listed in each task; never revert others' changes.

## Review Focus

1. **OCR bounding-box normalization** — tesseract TSV returns pixel coords on the *preprocessed* image; a page uploaded at 2x scale must produce boxes that still align with the displayed image (normalize against actual pixel width/height of the stored file).
2. **User scoping** — every collection/volume/page/translation query must be scoped to `current_user`; a guessed ID in the URL must 404, never leak another user's manga.
3. **AI quota double-charge** — a failed/timed-out OpenAI call must not consume quota; increment only after a successful response.
4. **Re-extract replaces segments** — re-running OCR on a page invalidates old block IDs; orphaned translation segments (block IDs no longer present) must be dropped, not rendered at stale coordinates.
5. **Concurrent bulk upload** — uploading N pages at once must create N pages with correct positions and not interleave files.

---

### Task 1: Manga schemas, migration, and context CRUD

**Files:**
- Create: `priv/repo/migrations/20261217_manga_collections_volumes_pages.exs` (timestamp prefix adjusted to run after latest existing migration)
- Create: `lib/medoru/manga/manga_collection.ex`
- Create: `lib/medoru/manga/manga_volume.ex`
- Create: `lib/medoru/manga/manga_page.ex`
- Create: `lib/medoru/manga/manga_page_translation.ex`
- Create: `lib/medoru/manga.ex`
- Test: `test/medoru/manga_test.exs`

**Interfaces:**
- Produces:
  - `Medoru.Manga.list_collections(user_id) :: [%MangaCollection{}]`
  - `get_collection!(id) :: %MangaCollection{}` (raises)
  - `get_user_collection(user_id, id) :: {:ok, col} | {:error, :not_found}` — all getters follow this scoping pattern
  - `create_collection(user_id, attrs)`, `update_collection/2`, `delete_collection/1`
  - Same pattern for volumes: `list_volumes(collection_id)`, `get_user_volume(user_id, id)`, `create_volume(collection_id, attrs)`, `update_volume/2`, `delete_volume/1`
  - Pages: `list_pages(volume_id)`, `get_user_page(user_id, id)`, `create_page(volume_id, attrs)`, `update_page/2`, `delete_page/1`
  - Translations: `get_translation(page_id, locale)`, `upsert_translation(page_id, locale, segments)`, where `segments` is `%{integer_block_id => %{"text" => string, "source" => "user" | "ai"}}`; unique constraint `(page_id, locale)`
  - `delete_orphaned_segments(page_id, valid_block_ids)` — removes segments whose block id ∉ valid_block_ids

**Schemas (fields per spec §3):**
- `manga_collections`: `user_id` FK (binary_id), `title` string required, `description` text null
- `manga_volumes`: `collection_id` FK, `title` required, `description` text null, `position` integer default 0
- `manga_pages`: `volume_id` FK, `image_path` string required, `description` text null, `position` integer default 0, `ocr_text` :map default `%{"blocks" => []}`, `rendered_translations` :map default `%{}`
- `manga_page_translations`: `page_id` FK, `locale` string required, `segments` :map default `%{}`, unique index `(page_id, locale)`

- [ ] **Step 1: Write failing context tests** — CRUD for all four levels; `get_user_page` returns `{:error, :not_found}` for another user's page; `upsert_translation` inserts then updates on same `(page_id, locale)`; `delete_orphaned_segments` drops only stale keys; `delete_collection` cascades volumes/pages/translations (set `on_delete: :delete_all` on associations and test it).
- [ ] **Step 2: Run** `mix test test/medoru/manga_test.exs` — expect compile errors / failing tests.
- [ ] **Step 3: Implement** migration (with `up`/`down`) + four schemas (follow `Medoru.Accounts.UserProfile` conventions: binary_id keys, `timestamps(type: :utc_datetime)`, changesets) + context functions. Preload associations the tests need.
- [ ] **Step 4: Run** `mix test test/medoru/manga_test.exs` — PASS.
- [ ] **Step 5: Run** `mix format` and `mix credo --strict` — clean.

### Task 2: Tesseract OCR implementation

**Files:**
- Create: `lib/medoru/manga/ocr.ex` (behaviour + dispatch)
- Create: `lib/medoru/manga/ocr/tesseract.ex`
- Test: `test/medoru/manga/ocr_tesseract_test.exs`

**Interfaces:**
- Produces: `Medoru.Manga.Ocr.extract(image_path :: String.t()) :: {:ok, map()} | {:error, term()}` — dispatch to implementation via `Application.get_env(:medoru, :manga_ocr, Medoru.Manga.Ocr.Tesseract)` (test env injects a fake).
- `Medoru.Manga.Ocr.Tesseract.extract/1` — shells out, parses TSV, returns the block map.

- [ ] **Step 1: Write failing tests** — unit-test the TSV parser against a fixture TSV string (parse function separated from the shell-out for testability): `parse_tsv(tsv, img_w, img_h)` returns normalized block maps with `vertical: false`. Assert coords are floats in 0.0–1.0 and text is joined per line. Test that a missing tesseract binary returns `{:error, :tesseract_not_available}`.
- [ ] **Step 2: Run tests** — fail (module missing).
- [ ] **Step 3: Implement** — `parse_tsv/3` groups TSV rows (level 5 = word) by `(block, par, line)`, joins words, boxes = min x/y + max x+w/y+h normalized by image dimensions (get dimensions via `:file.read_file_info`? No — shell out `tesseract ... tsv` gives pixel coords only; get w/h from `identify`? Not available. Instead run tesseract with the `tsv` config and also parse image dimensions in Elixir: use `:erl_img`? Not a dep. Simplest allowed approach: tesseract TSV includes `width`/`height` columns of the *page* as the first row (level 1) — use those.) Run two passes: `tesseract <file> stdout -l jpn --psm 1 tsv` and same with `jpn_vert`; merge, tag `vertical: true` for jpn_vert blocks; drop blocks with empty text.
- [ ] **Step 4: Run tests** — PASS.
- [ ] **Step 5: Format/credo** clean.

### Task 3: OpenAI manga extraction + translation module

**Files:**
- Create: `lib/medoru/ai/manga.ex`
- Test: `test/medoru/ai/manga_test.exs`

**Interfaces:**
- Consumes: OpenAI config pattern from `Medoru.AI.WordEnrichment` (`Req.post` to `https://api.openai.com/v1/chat/completions`, `Application.get_env(:medoru, :openai_api_key)`, model `Application.get_env(:medoru, :openai_model, "gpt-4o-mini")`, `req_opts` injectable for tests).
- Produces:
  - `Medoru.AI.Manga.extract_blocks(image_path :: String.t()) :: {:ok, block_map} | {:error, term()}` — sends image as base64 data URL (copy the data-URL pattern from `Medoru.AI.ImageVocabulary`), prompts for the exact block JSON shape from Global Constraints, parses JSON out of the response.
  - `Medoru.AI.Manga.translate_block(block_text :: String.t(), context :: %{volume_description: String.t() | nil, page_description: String.t() | nil, neighbors: [String.t()]}) :: {:ok, String.t()} | {:error, term()}` — plain chat completion; context fields omitted from the prompt when nil.

- [ ] **Step 1: Write failing tests** — use `req_opts: [plug: ...]` or a `Req.Test`-style stub to return canned JSON; assert `extract_blocks` returns blocks with float-normalized boxes (reject out-of-range coords by erroring), and `translate_block` includes volume/page descriptions in the request body when present and omits them when nil.
- [ ] **Step 2: Run** — fail.
- [ ] **Step 3: Implement** both functions following the `WordEnrichment` request structure exactly (auth header, json body, `decode_json_body` equivalent).
- [ ] **Step 4: Run tests** — PASS. **Step 5:** format/credo.

### Task 4: AI gate (`ai_enabled`) and quota

**Files:**
- Modify: `lib/medoru/accounts/user_profile.ex` (add `ai_enabled` boolean default false — NOT cast in public `changeset/2`)
- Create: migration adding `user_profiles.ai_enabled` boolean default false not null
- Create: `lib/medoru/ai/quota.ex` + migration `ai_usage_counters` (`user_id` FK, `day` date, `count` integer default 0, unique `(user_id, day)`)
- Modify: `lib/medoru/accounts.ex` — `update_ai_enabled(admin_user, target_user, bool)` (admin-only guard), `ai_enabled?(user)`
- Test: `test/medoru/ai/quota_test.exs`, extend accounts tests

**Interfaces:**
- Produces: `Medoru.AI.Quota.allow?(user_id) :: boolean()`, `Medoru.AI.Quota.consume(user_id) :: :ok | {:error, :quota_exceeded}`, `Medoru.AI.Quota.gate_open?(user) :: boolean()` — true when `Application.get_env(:medoru, :ai_gate, :strict) == :bypass` OR `ai_enabled?`; `Medoru.AI.Quota.check_and_consume(user) :: :ok | {:error, :quota_exceeded | :ai_disabled}` — consumes only on success path, `day` computed from the user's profile timezone (see how streak/daily code derives user-local day — reuse that helper).
- [ ] **Step 1: Failing tests** — `ai_enabled` not settable via public profile changeset; settable via admin function; quota allows 50 then refuses; new day resets; `gate_open?` true in `:bypass` regardless of flag; `check_and_consume` increments on `:ok` only.
- [ ] **Step 2–3:** implement (migrations with up/down; `ai_enabled_changeset` separate, used only by admin path; timezone day calculation reusing existing user-timezone helper if one exists, else `DateTime.now!(tz) |> DateTime.to_date()`).
- [ ] **Step 4:** tests pass. **Step 5:** format/credo. Also set `config :medoru, :ai_gate, :bypass` in `config/dev.exs` and `config/test.exs`, `:strict` default in `config/config.exs`.

### Task 5: Admin user edit page with AI toggle

**Files:**
- Create: `lib/medoru_web/live/admin/user_live/edit.ex` (+ `.html.heex` if not inline)
- Modify: `lib/medoru_web/router.ex` — add `/admin/users/:id/edit` inside the existing `/admin` scope
- Modify: `lib/medoru_web/live/admin/user_live/index.ex` — link each user row to the edit page
- Test: `test/medoru_web/live/admin/user_live/edit_test.exs`

- [ ] **Step 1: Failing LiveView tests** — admin can visit edit page, toggle flips `ai_enabled`; non-admin gets redirected/403 (follow the admin live_session auth pattern already in router); index lists an edit link.
- [ ] **Step 2–3:** implement minimal LiveView (checkbox + save), reuse `<.input>` and `to_form` conventions.
- [ ] **Step 4:** tests pass. **Step 5:** format/credo.

### Task 6: Manga tab in navigation

**Files:**
- Modify: `lib/medoru_web/components/layouts.ex` — add `<.nav_link path="/manga" label={gettext("Manga")}>` immediately after the `/games` nav_link, in BOTH the desktop header and both mobile drawers (authed drawer at ~line 269, anon drawer at ~line 786); anon visitors link to `/manga` (route will require auth and redirect to login like other authed tabs — verify how `/games` anon link behaves and match it).
- Modify: `lib/medoru_web/router.ex` — add `scope "/manga"` routes under the authed `:browser` pipeline/live_session used by e.g. word sets; four routes from spec §8.
- Test: extend an existing layout/router test if one exists (`test/medoru_web/` — grep for nav tests); otherwise a simple LiveViewTest asserting `/manga` renders for a logged-in user and redirects for anon.

- [ ] **Step 1:** failing test. **Step 2–3:** add links + stub `MangaLive.Index` route rendering `<Layouts.app>` with page heading. **Step 4:** pass. **Step 5:** format/credo.

### Task 7: Collection / volume / page management LiveViews + upload plumbing

**Files:**
- Create: `lib/medoru/manga/upload.ex` — `save_image(user_id, %{ "data_url" => ... }) :: {:ok, path} | {:error, atom}` — decode base64, validate MIME + 15MB, write `uploads_dir/manga/<user_id>/<uuid>.<ext>` (mirror validation logic in `MessagesLive.Show` `send_image_message`)
- Create: `lib/medoru_web/live/manga_live/index.ex`
- Create: `lib/medoru_web/live/manga_live/collection_live/show.ex`
- Create: `lib/medoru_web/live/manga_live/volume_live/show.ex`
- Test: `test/medoru_web/live/manga_live_test.exs`

**Interfaces:**
- Produces: `MangaLive.Index` (list collections, create form, delete), `CollectionLive.Show` (list volumes CRUD + description field), `VolumeLive.Show` (list pages, bulk base64 upload event `"upload_pages"` accepting a list of data URLs, positions auto-increment, per-page "Extract text" button firing `Ocr.extract/1` and storing result via `update_page`; for `ai_enabled?` users a second "Extract with AI" button gated by `Quota.check_and_consume/1`).
- [ ] **Step 1: Failing tests** — full CRUD flows via `PhoenixTest`; upload event with a small valid PNG data URL creates a page with `image_path` under `/uploads/manga/`; invalid MIME rejected with flash error; extraction with fake OCR (test env config) stores blocks; scoping: other user's collection ID → not found.
- [ ] **Step 2–3:** implement upload module + three LiveViews (streams per project convention).
- [ ] **Step 4:** pass. **Step 5:** format/credo.

### Task 8: Page reader/translation viewer

**Files:**
- Create: `lib/medoru_web/live/manga_live/page_live/show.ex` (+ colocated template)
- Create: `assets/js/hooks/manga_reader.js` — hook that: renders block overlays as absolutely-positioned divs over the image (percentage coords), dispatches `phx-manga-select` with block id on click, and exposes `renderOverlay(imageUrl, blocks, segments)` → canvas → data URL for save/download.
- Modify: `assets/js/app.js` — register the hook.
- Test: `test/medoru_web/live/manga_page_live_test.exs`

**Interfaces:**
- Consumes: `Manga.get_user_page/2`, `get_translation/2`, `upsert_translation/3`, `Quota.check_and_consume/1`, `AI.Manga.translate_block/2`, word-link route (grep codebase for the existing path helper used to link to a word page, e.g. `~p"/words/..."` — reuse exactly).
- Produces events: `"select_block"` (menu: Look up → `target="_blank"` link; Translate myself → inline form saving user segment; AI translate; Compare toggle), `"save_segment"` (`%{"block_id" =>, "text" =>, "locale" =>}`), `"ai_translate_block"` (`%{"block_id" =>}`), `"set_locale"` (display locale selector), `"save_rendered"` (`%{"locale" =>, "data_url" =>}` → decodes PNG, stores to `uploads/manga/<user>/rendered/<page_id>-<locale>.png`, updates `rendered_translations`), `"download"` is client-side only.
- [ ] **Step 1: Failing tests** — page renders blocks from `ocr_text`; selecting a block shows menu; saving a segment persists and re-renders; AI translate with fake `AI.Manga` and bypass gate persists an `ai`-source segment; quota exceeded shows flash; compare view shows original/user/AI columns; save_rendered writes file and updates `rendered_translations`; locale switch shows the other locale's segments.
- [ ] **Step 2–3:** implement LiveView + hook (overlay click via `phx-click` on absolutely positioned divs is enough — the hook is only needed for canvas render/save/download).
- [ ] **Step 4:** pass. **Step 5:** format/credo.

### Task 9: Re-extract handling + orphaned segments

**Files:**
- Modify: `lib/medoru_web/live/manga_live/volume_live/show.ex` and/or page show — after successful re-extraction, call `delete_orphaned_segments(page_id, new_block_ids)`.
- Test: extend manga tests — re-extract drops segments for removed block IDs and keeps matching ones.

- [ ] **Steps 1–5:** standard TDD cycle, format/credo.

### Task 10: Full gates + manual dev smoke checklist

- [ ] **Step 1:** `mix format --check-formatted` — clean.
- [ ] **Step 2:** `mix credo --strict` — clean.
- [ ] **Step 3:** `mix test` — full suite green.
- [ ] **Step 4:** Manual smoke (owner-run, documented in final message): create collection → volume → bulk upload real manga scans → tesseract extract → select blocks → self-translate to bg → AI translate → compare → save rendered → download PNG → verify re-extract clears stale segments.

## Self-Review Notes

- Spec §4 both OCR paths → Tasks 2, 3. §5 uploads → Tasks 7 (Upload) + 8 (rendered PNG). §6 gate/quota → Tasks 4, 5. §7 viewer → Task 8, re-extract → Task 9. §8 routes → Tasks 6–8. §9 dev bypass → Task 4 config; bulk upload + re-extract → Tasks 7, 9. §10 testing → per-task TDD + Task 10.
- Type consistency: block map shape fixed in Global Constraints; `segments` map key type (integer block ids) consistent between Tasks 1, 7, 8, 9.
- Review Focus items 1–2 pinned in Tasks 2, 1/7 tests; item 3 in Task 4; item 4 in Task 9; item 5 in Task 7 bulk-upload test.
