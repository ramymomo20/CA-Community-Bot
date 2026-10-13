# American Soccer League — Design Spec

Date: 2026-10-13
Status: Approved (design) — pending implementation plan

## 1. Purpose

Port the IOSCA Community Bot's community-league model (teams, matchmaking/tournament
scheduling, challenges, lineups, substitutions, ratings, stat viewing) to a new game,
**Strikers Club**, whose integration surface is a rate-limited public REST API rather
than SFTP exports and RCON access to community-hosted dedicated servers.

This is a standalone showcase project — the author is not an admin or developer of the
Strikers Club Discord/game, and is building this to demonstrate a scalable integration
they could hand off or propose. No API key exists yet (staging key is pending from the
Strikers Club team); the project must be buildable and testable without one.

## 2. Non-goals

- No RCON, no SFTP, no dedicated-server administration of any kind — Strikers Club has
  no community-hosted servers to administer today (per Strikers Club dev confirmation,
  community-hosted servers are "a long time out").
- No web frontend / Hub sync. The old bot's `hub_sync_signal` + `core_catchup` +
  `analytics/duckdb` snapshot pipeline has no equivalent here.
- No Redis. (Note: the old bot doesn't actually use Redis anywhere in code — it's an
  unused line in `requirements.txt`. The existing `QueryCache` is a plain in-process
  dict cache and is kept as-is; this is a non-issue, not a removal.)
- No lobby-creation / automated-matchmaking-queue feature yet, even though the Strikers
  Club dev confirmed a future "create lobby with custom hostname/region/password" API
  is coming. Out of scope for v1; the API client design must not preclude adding it.
- No credential encryption (`credential_crypto.py` only existed to protect RCON/server
  passwords; nothing analogous is stored here).

## 3. Project location & infra

- New standalone git repository, sibling to `OfficialCABot`:
  `CA-Community-Bot/American Soccer League/`
- No shared/imported code from OfficialCABot — same stack and patterns (Python,
  discord.py, asyncpg), reimplemented fresh.
- New, separate Supabase Postgres project (own URL/credentials in its own `.env`).

## 4. Command & subsystem inventory

### Kept, adapted to the new data source and narrower stat set
- Teams: registration, rosters, edit, position-setting, team view
  (`team_registration`, `team_players`, `team_management`, `edit_team`, `team_view`,
  `set_position`)
- League/matchmaking flow: `tournaments`, `challenge`, `unchallenge`, `sign`, `unsign`,
  `lineup`, `ready`, `sub`, `request_sub`, `here`, `clear`
- Viewing: `view_match`, `view_player`, `help`
- Admin/maintenance: `recalculate_all`, `reevaluate_all_games`, `populate_team_stats`,
  `rebuild_match_data` (re-pointed at stored API-ingested match data instead of
  SFTP-parsed JSON), `check_players`, `stats_moderation` (exclude a match from stats)
- Ratings engine (`ratings/` incl. `Rating_Generator`): kept, but stat-weighting reads
  whatever stat keys are present in the data instead of hardcoded old-game field names
- Generic infra: `announcements`, `signup_manager`, `challenge_manager`,
  `settings`/`config`, `error_logger`, `semaphores`, `translate_english`/
  `translate_spanish`, the `QueryCache` pattern, `batch_register`, `register_me`
  (adapted: links Discord ID to Striker ID via the Steam-ID lookup endpoint instead of
  whatever the old identity flow used)

### Removed entirely
- `server_management`, `server_status`, `server_assets` (commands + db) — RCON/
  dedicated-server administration
- `sync_sftp_matches`, `parser_match.py`, SFTP-based `MatchImporter` /
  `import_match_json` — replaced by API polling (see §6)
- `credential_crypto.py`
- `hub_sync_signal.py`, `core_catchup.py`, `analytics/duckdb` snapshot job

### Replaced
- Ingestion mechanism: SFTP-exported JSON → Strikers Club REST API polling
- Stat set: narrowed to whatever fields the API actually emits. Observed so far:
  `goals`, `assists`, `passes`, `poke_tackles_performed`, `poke_tackles_won`,
  `slide_tackles_performed`, `slide_tackles_won`, `hat_tricks`, `wins`, `losses`,
  `draws`, `catches`, `penalties_scored`, `penalties_taken`. This list is not assumed
  exhaustive or stable — see §5.

## 5. Data model (new Supabase Postgres project)

```
players
  discord_id        bigint primary key
  striker_id        bigint unique not null
  steam_id          text
  username          text
  level             int
  jersey_number     int
  active_title      jsonb        -- {name, foreground_color, background_color}
  linked_at         timestamptz
  last_polled_at    timestamptz  -- drives poller rotation order

matches
  match_id       uuid primary key
  match_type     text   -- 'matchmaking' | 'custom'
  gamemode       text
  region         text
  stadium        text
  match_length   int
  started_at     timestamptz
  stopped_at     timestamptz
  score_home     int
  score_away     int
  winner         text   -- 'home' | 'away' | null

match_players
  match_id    uuid references matches(match_id)
  striker_id  bigint
  team        text        -- 'home' | 'away'
  username    text
  stats       jsonb        -- dynamic key/value, only non-zero stats present
  backfilled  boolean
  primary key (match_id, striker_id, team)
```

`match_players` uses a composite key including `team` because the API's own example
payload shows the same `player_id` appearing twice for one `match_id` with different
teams (mid-match team switch) — this is observed, not hypothetical.

**Dynamic-schema principle:** `stats` is JSONB, not fixed columns, and nothing in the
bot (leaderboards, ratings input, `/stats` display) hardcodes the set of stat keys.
Code introspects whatever keys exist. This is deliberate: Strikers Club is pre-launch
and the final stat list is not committed (confirmed TBD in the Discord dev Q&A). A new
stat key appearing in a future API response must require zero migrations and zero code
changes to show up in `/stats`; it only needs code changes to get special-cased
handling (e.g. weighted into ratings).

Community-league constructs (teams, rosters, tournament matches) are a layer on top of
this raw per-player match data, exactly as in the old bot — Strikers Club's API has no
concept of a persistent team, only `home`/`away` per match.

## 6. Ingestion: polling now, webhook-ready later

No webhook/push exists today. Per the Strikers Club developer (Discord, 2026-08-26):
webhooks are "possible", but match-finish notification will "most likely just give a
signal and you can call the API based on that" — i.e., even a future webhook is
expected to be a trigger, not a payload push. Design accordingly:

- A single function, `ingest_match(match_id)`, fetches `/api/v1/matches/{match_id}`,
  upserts into `matches` + `match_players` (idempotent — safe to call twice for the
  same match_id), and is the only write path for match data.
- **Poller** (discord.py `tasks.loop`): round-robins linked players ordered by
  `last_polled_at` ascending, calls `/api/v1/strikers/{striker_id}/matches` for a batch
  each tick, diffs returned match IDs against what's stored, calls `ingest_match()` for
  any new ID. Batch size leaves headroom under the 20 req/min limit for concurrent
  interactive command lookups (shared token-bucket limiter; see §7).
- When a webhook/signal lands in the real API, add a thin receiver endpoint that calls
  `ingest_match(match_id)` directly — no change to ingestion logic, schema, or
  downstream commands.
- Lobby-creation API (confirmed coming, not yet released) is intentionally not
  scaffolded; the API client is one class with one typed method per endpoint, so adding
  a `create_lobby()` method later is additive.

## 7. API client & rate limiting

- One client class wrapping `staging.strikersclub.gg` / `api.strikersclub.gg`, sending
  `x-api-key` from env.
- Shared token-bucket limiter enforcing 20 req/min across poller + interactive commands;
  background poll batches leave explicit headroom (e.g. budget ~15/min to the poller,
  rest to on-demand calls).
- On HTTP 429: back off, requeue that player to the end of the poll rotation instead of
  immediate retry.
- `base_url` / `api_key` are env-configured so switching staging → production is a config
  change, not a code change.

## 8. Development without an API key

Until a staging key is issued, build and test against recorded fixture responses taken
from the example payloads in the Strikers Club API docs (Steam lookup, matches list,
stats, match detail). The client's `base_url` can point at a local fixture server so
command logic, the poller's diff/upsert logic, and rating calculations are exercised
end-to-end before any real key exists.

## 9. Testing

- Rate limiter: self-check that it never exceeds the configured budget under concurrent
  callers.
- `ingest_match`: idempotency check (ingesting the same match_id twice produces no
  duplicate rows, no changed data).
- Stat aggregation / leaderboard queries: run against fixture data with a known expected
  aggregate.
- Existing league-flow commands (teams, challenges, lineups, ready checks): carry over
  the old bot's test coverage patterns where applicable, adapted to the new schema.

## 10. Open risks / unresolved upstream

- Final stat field list is not committed by Strikers Club — mitigated by the dynamic
  JSONB schema (§5).
- Match-finish notification mechanism is "to be determined" upstream — mitigated by the
  `ingest_match()` indirection (§6).
- API key (staging) not yet issued — mitigated by fixture-driven development (§8).
- Production API key will require a follow-up request once staging validation is done.
