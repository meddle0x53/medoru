# Read-Only MCP Endpoint Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Expose Medoru's curated word, kanji, and grammar lookups as a public, read-only Model Context Protocol (MCP) endpoint (`POST /mcp`) so ChatGPT (and other MCP clients) can query Medoru content and link users back to the site.

**Architecture:** Implement the MCP Streamable HTTP transport directly in Phoenix (no Node sidecar and no new dependencies). A dedicated `MedoruWeb.MCPController` handles the JSON-RPC 2.0 envelope and dual-era protocol headers, delegating tool listing and execution to a pure domain module (`Medoru.MCP`) that reuses existing `Medoru.Content` read queries and returns text summaries plus absolute Medoru URLs.

**Tech Stack:** Elixir 1.17+, Phoenix 1.8, Ecto/PostgreSQL, Jason (already bundled with Phoenix).

**Spec:** In-chat design approved 2026-12-10 (see **Agreed Scope & Tool Contracts** below; user requested the plan only, with execution deferred).

## Agreed Scope & Tool Contracts

**In scope (v1):**
- Single public, unauthenticated endpoint: `POST /mcp`.
- Three read-only tools: `lookup_word`, `lookup_kanji`, `search_grammar`.
- Each tool result returns MCP `content` (a concise human/LLM-readable text summary) and `structuredContent` (structured fields plus an absolute `url` back to Medoru).

**Out of scope (v1):**
- OAuth 2.1, per-user SRS/review tools, XP awards, interactive HTML widgets, and public App Directory submission.

**Tool contracts:**

1. `lookup_word`
   - Arguments: `{"query": string}` (required, trimmed length 1..100).
   - Behavior: calls `Medoru.Content.get_word_by_text_or_meaning_or_conjugation/1`; if found, also calls `Medoru.Content.list_word_conjugations/1`.
   - `structuredContent`: `%{text, reading, meaning, word_type, difficulty, example_sentence, example_reading, example_meaning, pronunciation_url, conjugations: [%{form, reading}], url}` (omit `conjugations` or return `[]` when none; exclude mature-only content when `word.mature == true` unless no viewer check exists — v1 excludes `mature == true` words).
   - URL: `MedoruWeb.Endpoint.url() <> MedoruWeb.NavigationHelpers.word_path(word)`.

2. `lookup_kanji`
   - Arguments: `{"character": string}` (required, single CJK character, max 8 bytes / 1 grapheme).
   - Behavior: calls `Medoru.Content.get_kanji_by_character/1` (preloads `:kanji_readings`).
   - `structuredContent`: `%{character, meanings, stroke_count, jlpt_level, readings: [%{type, reading, romaji}], url}`.
   - URL: `MedoruWeb.Endpoint.url() <> MedoruWeb.NavigationHelpers.kanji_path(kanji)`.

3. `search_grammar`
   - Arguments: `{"query": string}` (required, trimmed length 1..100).
   - Behavior: first tries `Medoru.Content.get_grammar_definition_by_title/1`; if `nil`, falls back to `Medoru.Content.search_grammar_definitions/2` with `limit: 3` and summarizes the top matches (title, JLPT level, description).
   - `structuredContent`: `%{title, slug, entry_type, jlpt_level, description, explanation_sections, examples, url}` for an exact/best match, or `%{matches: [%{title, slug, jlpt_level, description}]}` for multiple matches.
   - URL: `MedoruWeb.Endpoint.url() <> "/grammars/#{grammar.slug}"`.

## Global Constraints

- **No new dependencies** (do not add an MCP or OAuth hex package; JSON-RPC is plain maps + Jason).
- **Routing:** `/mcp` must use the existing `:api` pipeline (`plug :accepts, ["json"]`), **not** `:browser` (which enforces CSRF and would reject external ChatGPT POSTs).
- **Protocol:** Support **dual-era** MCP: modern stateless `2026-07-28` (required `server/discover`; `tools/list` results include `ttlMs: 0` and `cacheScope: "public"`; validate `Mcp-Method` and `Mcp-Name` headers) AND legacy `2025-11-25` (`initialize` handshake + `notifications/initialized` returning HTTP 202; `ping`). Never issue or persist `Mcp-Session-Id`.
- **Errors:** Modern header/version failures return HTTP 400 with JSON-RPC `-32020` (`HeaderMismatch`) or `-32022` (`UnsupportedProtocolVersionError`, including `data.supported` and `data.requested`). Domain-level "not found" or blank queries return JSON-RPC `-32602` (invalid arguments) or a successful tool result with `isError: true` and a helpful message — never a 500 crash.
- **Security:** Reject query strings longer than 100 characters before hitting `ILIKE` queries; never expose `mature` words in v1.
- **Testing:** Follow TDD (RED → GREEN). Never hardcode kanji in tests — use `Medoru.ContentFixtures` (`kanji_with_readings_fixture/2`, `word_fixture/1`, `grammar_definition_fixture/1`) and assert on the generated values.

## Review Focus

1. **Modern header mismatch/missing headers:** A `2026-07-28` `tools/call` request with a missing or mismatched `Mcp-Method` or `Mcp-Name` header must return HTTP 400 and JSON-RPC `-32020` (Task 2).
2. **Legacy client handshake:** A client sending `initialize` with no `MCP-Protocol-Version` header must receive a valid `2025-11-25` `initialize` response (and HTTP 202 for `notifications/initialized`), without requiring modern headers (Task 2).
3. **Blank or oversized arguments:** Empty/whitespace queries and queries > 100 characters must be rejected with `-32602` before running any `ILIKE` database query (Task 1).
4. **Missing content & mature words:** Unknown words/kanji/grammar return a graceful `isError: true` tool result, and `mature: true` words are never returned (Task 1).
5. **Malformed JSON-RPC:** Non-2.0 JSON-RPC payloads or batch arrays return `-32600` cleanly; unknown methods return `-32601` (Task 2).

---

### Task 1: Read-Only Lookup Tools in `Medoru.MCP`

**Files:**
- Create: `lib/medoru/mcp.ex`
- Test: `test/medoru/mcp_test.exs`

**Interfaces:**
- Consumes:
  - `Medoru.Content.get_word_by_text_or_meaning_or_conjugation(String.t()) :: %Medoru.Content.Word{} | nil`
  - `Medoru.Content.list_word_conjugations(Ecto.UUID.t()) :: [%Medoru.Content.WordConjugation{}]`
  - `Medoru.Content.get_kanji_by_character(String.t()) :: %Medoru.Content.Kanji{} | nil`
  - `Medoru.Content.get_grammar_definition_by_title(String.t()) :: %Medoru.Content.GrammarDefinition{} | nil`
  - `Medoru.Content.search_grammar_definitions(String.t(), limit: integer) :: [%Medoru.Content.GrammarDefinition{}]`
  - `MedoruWeb.NavigationHelpers.word_path/1`, `kanji_path/1`, and `MedoruWeb.Endpoint.url/0`
- Produces:
  - `Medoru.MCP.tools() :: [map()]` — MCP tool descriptors for `lookup_word`, `lookup_kanji`, `search_grammar` (each with `name`, `description`, `inputSchema` JSON Schema object).
  - `Medoru.MCP.call_tool(name :: String.t(), args :: map()) :: {:ok, %{content: [%{type: "text", text: String.t()}], structuredContent: map()}} | {:error, :invalid_arguments | :unknown_tool | {:not_found, String.t()}}`

- [ ] **Step 1: Write failing unit tests for `Medoru.MCP.tools/0` and `lookup_word`**

In `test/medoru/mcp_test.exs` (`use Medoru.DataCase, async: true`, `import Medoru.ContentFixtures`):
- Test `tools/0` returns the three tool names with valid `inputSchema` maps (`type: "object"`, `required` keys).
- Test `call_tool("lookup_word", %{"query" => word.text})` returns `{:ok, %{structuredContent: %{text: word.text, reading: word.reading, url: url}}}` where `url` ends with `"/words/" <> word.text`.
- Test `call_tool("lookup_word", %{"query" => "   "})` returns `{:error, :invalid_arguments}`.
- Test a >100-character query returns `{:error, :invalid_arguments}`.
- Test `call_tool("lookup_word", %{"query" => word.text})` when `word.mature == true` returns `{:error, {:not_found, _}}`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `mix test test/medoru/mcp_test.exs`
Expected: FAIL — `Medoru.MCP` module is undefined.

- [ ] **Step 3: Implement `tools/0` and `lookup_word` in `lib/medoru/mcp.ex`**

Implement `tools/0` and `call_tool/2` dispatching to private `do_lookup_word/1`. Trim and validate the query (1..100 chars). Reject `word.mature == true` as not found. Build the text summary from the word fields, conjugations from `Content.list_word_conjugations(word.id)` (using `wc.grammar_form.display_name` and `wc.conjugated_form` / `wc.reading`), and the absolute URL via `MedoruWeb.Endpoint.url() <> MedoruWeb.NavigationHelpers.word_path(word)`.

- [ ] **Step 4: Run tests to verify word lookup passes**

Run: `mix test test/medoru/mcp_test.exs`
Expected: PASS for `tools/0` and `lookup_word` cases.

- [ ] **Step 5: Add failing tests for `lookup_kanji`, `search_grammar`, and unknown tools**

- `call_tool("lookup_kanji", %{"character" => kanji.character})` returns meanings, `stroke_count`, `jlpt_level`, the fixture's on/kun readings (`"テスト"`, `"てすと"`), and a URL ending in `"/kanji/" <> kanji.character`.
- Multi-grapheme input (`"ab"`) returns `{:error, :invalid_arguments}`.
- `call_tool("search_grammar", %{"query" => grammar.title})` returns the grammar's `title`, `slug`, `description`, and URL ending in `"/grammars/#{grammar.slug}"`.
- `call_tool("unknown_tool", %{})` returns `{:error, :unknown_tool}`.

- [ ] **Step 6: Run tests to verify they fail**

Run: `mix test test/medoru/mcp_test.exs`
Expected: FAIL — `lookup_kanji` and `search_grammar` return `{:error, :unknown_tool}`.

- [ ] **Step 7: Implement `lookup_kanji` and `search_grammar`**

Validate that `character` is a single grapheme (`String.length(String.trim(character)) == 1`) and contains a CJK ideograph (`~r/[\u3400-\u4DBF\u4E00-\u9FFF]/u`). Call `Content.get_kanji_by_character/1`. For grammar, call `Content.get_grammar_definition_by_title/1`, falling back to `Content.search_grammar_definitions(query, limit: 3)` when `nil`. Return structured fields + text summary for both.

- [ ] **Step 8: Run all `Medoru.MCP` unit tests and format**

Run: `mix format lib/medoru/mcp.ex test/medoru/mcp_test.exs && mix test test/medoru/mcp_test.exs`
Expected: PASS (all tests in `mcp_test.exs`).

- [ ] **Step 9: Commit**

```bash
git add lib/medoru/mcp.ex test/medoru/mcp_test.exs
git commit -m "feat: add read-only MCP lookup tools for words, kanji, and grammar"
```

---

### Task 2: Dual-Era Streamable HTTP Controller and `/mcp` Route

**Files:**
- Create: `lib/medoru_web/controllers/mcp_controller.ex`
- Modify: `lib/medoru_web/router.ex` (add the public `/mcp` scope near the other API scopes around line 452)
- Test: `test/medoru_web/controllers/mcp_controller_test.exs`

**Interfaces:**
- Consumes: `Medoru.MCP.tools/0` and `Medoru.MCP.call_tool/2` from Task 1.
- Produces:
  - `POST /mcp` (`MedoruWeb.MCPController.create/2`), accepting JSON-RPC 2.0 single requests for `initialize`, `notifications/initialized`, `server/discover`, `tools/list`, `tools/call`, and `ping` (legacy only).

**Protocol details to implement:**
- **Modern (`MCP-Protocol-Version: 2026-07-28`):**
  - Require `Mcp-Method` header matching `body["method"]`, and for `tools/call` require `Mcp-Name` matching `body["params"]["name"]`. On missing/mismatch: HTTP 400 + JSON-RPC error `-32020`.
  - If the header names an unsupported version: HTTP 400 + JSON-RPC error `-32022` with `data: %{supported: ["2026-07-28", "2025-11-25"], requested: requested}`.
  - `server/discover` result: `%{protocolVersion: "2026-07-28", capabilities: %{tools: %{}}, serverInfo: %{name: "medoru", version: "1.0.0"}}`.
  - `tools/list` result: `%{tools: Medoru.MCP.tools(), ttlMs: 0, cacheScope: "public"}`.
  - Do not emit `Mcp-Session-Id`.
- **Legacy (`initialize` request or `MCP-Protocol-Version: 2025-11-25`):**
  - `initialize` result: `%{protocolVersion: "2025-11-25", capabilities: %{tools: %{}}, serverInfo: %{name: "medoru", version: "1.0.0"}}`.
  - `notifications/initialized`: HTTP 202 with empty body.
  - `ping`: empty result `%{}`.
  - `tools/list` result: `%{tools: Medoru.MCP.tools()}` (no cache fields needed, or harmless if included).
- **Tool call result mapping:**
  - `{:ok, result}` → JSON-RPC `result: Map.put(result, :isError, false)`.
  - `{:error, {:not_found, message}}` → JSON-RPC `result: %{content: [%{type: "text", text: message}], isError: true}`.
  - `{:error, :invalid_arguments}` → JSON-RPC error `-32602` with message `"Invalid or missing tool arguments"`.
  - `{:error, :unknown_tool}` → JSON-RPC error `-32602` with message `"Unknown tool"`.

- [ ] **Step 1: Write failing conn tests for the protocol lifecycle**

In `test/medoru_web/controllers/mcp_controller_test.exs` (`use MedoruWeb.ConnCase, async: true`, `import Medoru.ContentFixtures`):
- Modern `server/discover` with headers `MCP-Protocol-Version: 2026-07-28` and `Mcp-Method: server/discover` returns 200, `serverInfo.name == "medoru"`, and no `mcp-session-id` response header.
- Modern `tools/list` returns the 3 tools plus `ttlMs` and `cacheScope`.
- Legacy `initialize` (no version header) returns `protocolVersion == "2025-11-25"`, and `notifications/initialized` returns HTTP 202 with empty body.
- Legacy `ping` returns `%{}`.
- Unknown method (`"foo/bar"`) returns JSON-RPC `-32601`; batch array payload or missing `"jsonrpc": "2.0"` returns `-32600`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `mix test test/medoru_web/controllers/mcp_controller_test.exs`
Expected: FAIL — route `POST /mcp` does not exist (404 / no route).

- [ ] **Step 3: Implement `MCPController` and register `POST /mcp`**

Add to `lib/medoru_web/router.ex`:

```elixir
  # Public Model Context Protocol (MCP) endpoint (read-only, no session/CSRF)
  scope "/mcp", MedoruWeb do
    pipe_through :api

    post "/", MCPController, :create
  end
```

Implement `MedoruWeb.MCPController.create/2` validating the JSON-RPC envelope (`"2.0"`, method string, non-list params), negotiating modern vs legacy era, validating modern headers, and dispatching lifecycle methods. Return tool-call responses as HTTP 200 JSON-RPC envelopes.

- [ ] **Step 4: Run protocol lifecycle tests**

Run: `mix test test/medoru_web/controllers/mcp_controller_test.exs`
Expected: PASS for all protocol lifecycle cases.

- [ ] **Step 5: Add failing tests for header validation and end-to-end `tools/call`**

- Modern `tools/call` for `lookup_word` with mismatched `Mcp-Name: lookup_kanji` returns HTTP 400 and error code `-32020`.
- Modern `tools/list` missing `Mcp-Method` returns HTTP 400 and `-32020`.
- Modern `tools/call` with `MCP-Protocol-Version: 2099-01-01` returns HTTP 400 and `-32022` with `data.supported`.
- Modern `tools/call` for `lookup_word` (with matching `Mcp-Method: tools/call` and `Mcp-Name: lookup_word`) returns `isError: false` and the fixture word's reading in `structuredContent`.
- Legacy `tools/call` for `lookup_kanji` returns the fixture kanji's readings without requiring `Mcp-Method`.
- Calling `lookup_word` with `%{"query" => "nonexistent-xyz-123"}` returns HTTP 200 with `isError: true` (not a crash).

- [ ] **Step 6: Run tests to verify the new cases fail**

Run: `mix test test/medoru_web/controllers/mcp_controller_test.exs`
Expected: FAIL on the header-mismatch / version-negotiation cases not yet handled.

- [ ] **Step 7: Implement header validation, version negotiation, and `tools/call` dispatch**

Complete `MCPController` (or extract header checks into a private helper module `MedoruWeb.MCPController.Headers` if the controller exceeds ~200 lines) to pass all lifecycle, validation, and tool-call tests.

- [ ] **Step 8: Run tests, format, and full suite check**

Run: `mix format lib/medoru_web/controllers/mcp_controller.ex lib/medoru_web/router.ex test/medoru_web/controllers/mcp_controller_test.exs && mix test test/medoru_web/controllers/mcp_controller_test.exs test/medoru/mcp_test.exs && mix test`
Expected: New tests PASS; full suite shows no new failures (4 pre-existing unrelated failures: `Admin.WordLiveTest` selection toggle and 3 `DailyCardGameLiveTest` English-mode tests).

- [ ] **Step 9: Manual smoke test with MCP Inspector / ChatGPT Developer Mode**

Run locally against `bin/qa server` (or `mix phx.server` on port 4000) and POST a `tools/list` request:

```bash
curl -s http://localhost:4000/mcp \
  -H "content-type: application/json" \
  -H "accept: application/json, text/event-stream" \
  -H "MCP-Protocol-Version: 2026-07-28" \
  -H "Mcp-Method: tools/list" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'
```

Expected: JSON response listing `lookup_word`, `lookup_kanji`, and `search_grammar`. Then test connecting `https://<public-tunnel-or-staging-host>/mcp` in ChatGPT → Settings → Developer Mode → Create App (no OAuth for v1).

- [ ] **Step 10: Commit**

```bash
git add lib/medoru_web/controllers/mcp_controller.ex lib/medoru_web/router.ex test/medoru_web/controllers/mcp_controller_test.exs
git commit -m "feat: expose public read-only MCP endpoint at POST /mcp"
```
