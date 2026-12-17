# Learn with Manga — Design Spec

**Date:** 2026-12-17
**Status:** Draft, pending user review
**Feature owner:** Medoru (Phoenix/LiveView Japanese learning platform)

## 1. Goal & Intent

Logged-in users upload images of Japanese manga pages. The site extracts the text (with bounding boxes) so it becomes selectable. Users can translate selected segments themselves, get AI translations, compare original/user/AI, and save per-language translated versions of each page — rendered onto the image — that can be viewed in the site or downloaded.

Primary driver: the owner wants to personally test this heavily in **dev mode**, so the dev experience must be frictionless (see §9).

## 2. User-Facing Structure

Navigation: a **"Manga"** tab in the main top navigation, placed **between the Games tab and the Users tab**.

Hierarchy:

```
Manga (index — lists my manga collections)
└── Collection (e.g. "Naruto")
    └── Volume (e.g. "Vol. 3")
        └── Page (uploaded manga page image)
            ├── Original (the raw Japanese image + extracted text)
            └── Translations — one per saved locale (bg, en, ja, ...)
                (each translation = user segments and/or AI segments + rendered overlay image)
```

Each **collection** has: title, optional description.
Each **volume** has: title, optional description.
Each **page** has: image, optional description.

The volume/page descriptions are not just display metadata — they are sent to the AI as context when translating (see §6).

## 3. Data Model

New context: `Medoru.Manga`.

| Schema | Fields |
|---|---|
| `MangaCollection` | `user_id` (FK), `title`, `description` (text, nullable), timestamps |
| `MangaVolume` | `collection_id` (FK), `title`, `description` (text, nullable), `position` (int, ordering), timestamps |
| `MangaPage` | `volume_id` (FK), `image_path` (string), `description` (text, nullable), `position` (int), `ocr_text` (JSONB — see §5), `rendered_translations` (JSONB — map of locale → image path), timestamps |

Indexes: FK indexes on `user_id`, `collection_id`, `volume_id`. All queries scoped to the owning user.

**`ocr_text` JSONB shape** (produced by either OCR implementation):

```json
{
  "blocks": [
    {"id": 0, "text": "………", "box": {"x": 0.12, "y": 0.34, "w": 0.40, "h": 0.08}, "vertical": true},
    ...
  ]
}
```

- `box` coordinates are **normalized 0–1** relative to the original image, so overlay rendering is resolution-independent.
- `vertical` flags vertical text blocks; it drives the reading layout of the original text and per-box fitting.

**Translations** are stored per page per locale in a separate table so multiple languages coexist cleanly:

| Schema | Fields |
|---|---|
| `MangaPageTranslation` | `page_id` (FK), `locale` (string), `segments` (JSONB — map of block_id → translated text), `source` info per segment (`user` or `ai`), timestamps. Unique index on `(page_id, locale)`. |

`rendered_translations` on `MangaPage` maps `locale → rendered image path` and is regenerated whenever that locale's segments change (or re-rendered on demand — see §7).

## 4. Text Extraction

**OpenAI Vision only (`ai_enabled` users, gated by quota):**
- Goes through the existing `Medoru.AI` context (same pattern as `Medoru.AI.ImageVocabulary`: base64 data URL → vision request, `detail: "high"`).
- The prompt includes the image's real pixel dimensions (read from the file header) and asks for **integer pixel** bounding boxes, which are normalized to 0–1 on validation. (Normalized-float coordinates were tried first and produced unreliable grounding across gpt-4o-mini/4o/4.1; pixels performed better but still imperfect — see the box-editing workflow in §7.)
- The model's text recognition is excellent; its box placement is a **draft**. Users correct positions by dragging boxes in the reader (§7).

## 5. Upload & Storage

Reuse the existing base64→filesystem pattern from chat uploads (`handle_event("send_image_message", ...)` in `MessagesLive.Show`):
- Client sends base64, server validates MIME (jpeg/png/webp), enforces size cap (raise to ~15MB for manga scans vs chat's 5MB), writes to `uploads_dir/manga/<user_id>/<page-uuid>.<ext>`, served as static `/uploads/...`.
- Rendered translation PNGs go to `uploads_dir/manga/<user_id>/rendered/<page-id>-<locale>.png`.
- Page creation supports **bulk upload** (a whole volume's pages at once), since adding pages one-by-one for testing would be painful.

## 6. AI Gating & Quota

- New boolean `ai_enabled` on `user_profiles` (default `false`, admin users default `true` — handled by admin user-creation path, not a DB default).
- Changeset: `ai_enabled_changeset/2`, editable **only by admins** (mirrors the `moderator_changeset` pattern on `User`).
- New admin LiveView: user edit page (currently `/admin` has only a user *list*; there is no per-user admin edit page — this is new but small).
- New `Medoru.AI.Quota`: per-user per-day call counter (DB-backed — survives restarts). Cap: **50 AI calls/day/user** for v1 (configurable). Counter checked before any AI call, incremented on call. The OpenAI-based extraction and AI translation both consume quota. Quota windows reset at **midnight in the user's timezone** (consistent with the existing streak rule).

## 7. Reading & Translation UX

**Page viewer** (`MangaPageLive.Show`):
1. Renders the original image with invisible overlays for each OCR block.
2. Selecting a block opens a context menu:
   - **Look up** — links to the word's page on the site in a **new browser tab** (`target="_blank"`).
   - **Translate myself** — text field; saved as a user segment for the currently selected display locale.
   - **AI translate** — OpenAI chat completion (via `Medoru.AI`), gated by `ai_enabled` + quota. Context sent: the **volume description and page description** (if the user entered them), plus the block text and its neighboring blocks for context. Result saved as an `ai` segment.
   - **Compare** — three-column view: original / user translation / AI translation.
3. Display locale selector on the viewer (the site locale, or an explicit per-page selector) determines which translation set is being edited/viewed.
4. **Save rendered translation** — client-side canvas compositing: draw the page image, draw each translated block's text over its normalized bounding box (adapting the existing `html-to-image`-style approach or direct Canvas 2D drawing), export PNG, upload to server. Server-side render path is a new dependency and is **out of scope for v1** (see Decision Log).
5. **Rendered snapshot lifecycle** — the stored PNG is the canonical per-(page, locale) snapshot: written at save time to `uploads/manga/<user>/rendered/<page-id>-<locale>.png`, and **re-rendered automatically** whenever a segment for that locale is edited. The live viewer always shows the current segments via the canvas overlay, so staleness is bounded to the moment between an edit and its auto re-render.
6. **Download** — the rendered PNG is downloadable from the viewer (the stored snapshot).

## 8. LiveViews

| Route | LiveView | Purpose |
|---|---|---|
| `/manga` | `MangaLive.Index` | My collections (list, create, edit, delete) |
| `/manga/collections/:id` | `MangaCollectionLive.Show` | Volumes in the collection (CRUD, reorder) |
| `/manga/volumes/:id` | `MangaVolumeLive.Show` | Pages in the volume (bulk upload, reorder, extract trigger) |
| `/manga/pages/:id` | `MangaPageLive.Show` | The reader/translation viewer (§7) |

All routes require auth (standard `:browser` pipeline), scoped to the current user.

## 9. Dev-Mode Testing Requirements

Hard requirement: the owner tests this heavily in dev. Therefore:

- **Dev bypass:** in `:dev` (and `:test`) env, AI calls are allowed regardless of `ai_enabled` (and quota is not enforced), OR a `config :medoru, :ai_dev_bypass, true` flag in `dev.exs`. Prod keeps strict gating. (Decision to confirm in plan; default = env-based bypass.)
- **Bulk page upload** (§5) — required for fast iteration.
- **Re-extract button** on a page — rerun AI extraction without re-uploading the image.
- A `seeds` entry or `priv/repo/seeds`-style script is *not* required; fixtures only in tests.

## 10. Testing

- **Context tests** (`test/medoru/manga_test.exs`): CRUD, scoping, translation uniqueness per (page, locale).
- **Extraction tests**: OpenAI calls are stubbed via `Req.Test` with canned JSON (pixel boxes normalized against a real fixture image).
- **LiveView tests** (`test/medoru_web/live/manga_live_test.exs`): index/collection/volume/page flows, viewer interactions (segment save, compare view), admin toggle.
- **Never hardcode kanji in tests** (project rule) — use fixtures.
- Standard gates: `mix format`, `mix credo --strict`, `mix test`.

## 11. Out of Scope (v1)

- Server-side image compositing library (vix/libvips/ImageMagick) — client-side canvas only.
- OCR of any language other than Japanese.
- Sharing/visibility of manga collections (private to owner only for v1).

## 12. Decision Log

| Decision | Choice | Why |
|---|---|---|
| OCR | OpenAI Vision only (tesseract removed 2026-12-17) | Real-world testing showed tesseract returns zero/garbage blocks on photographed manga pages; AI text recognition is excellent and boxes are user-correctable |
| AI API | Existing OpenAI integration in `Medoru.AI` | Zero new deps; vision pattern already proven |
| Overlay rendering | Client-side canvas → PNG upload | Matches existing word-book export pattern; avoids new image-processing dep |
| Translations storage | Separate table keyed (page, locale) | Multiple languages per page, clean uniqueness |
| AI coordinates | Request normalized boxes in the prompt | Needed for selection + overlay; flagged as iteration risk |
| Dev AI gate | Env-based bypass in dev/test | Owner must test freely in dev; prod stays gated |
| Quota reset | 50 calls/day/user; resets at user-local midnight | Consistent with existing streak timezone rule |
| "Look up" | Word page opened in a new browser tab | User decision |
| Rendered translations | Store PNG snapshot on save; auto re-render on segment edit; live viewer renders current segments via canvas | Persistent artifact + always-current live view |

## 13. Resolved Questions

1. Quota: 50 AI calls/day/user; resets at user-local midnight (§6).
2. "Look up": word page opened in a new browser tab (§7).
3. Rendered PNGs: stored snapshot per (page, locale), auto re-rendered on segment edit; live viewer renders current segments client-side (§7).
