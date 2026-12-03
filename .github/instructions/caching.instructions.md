---
applyTo: "app/models/**/*.rb,app/controllers/**/*.rb"
description: "Caching rules that each broke production once — clear from after_commit not after_save, never store a relation, invalidate with a version token rather than delete_matched, and seeded pagination for a random order."
---

# Caching

Three mistakes here each broke production, so treat them as rules.

## Clear from `after_commit`, never from `after_save`

Inside the save transaction the old rows are still the committed ones, so a concurrent reader repopulates the cache with pre-commit data that then survives its whole TTL.

Set a flag on the instance before the save and read it from an `after_commit` callback, so the case with no enclosing transaction — where the commit happens inside `update!` — still fires. `Transcript#publish!` and `Transcript#unpublish!` are the shape to copy: both set `@home_page_cache_stale = true` before calling `update!`, and `clear_cached_home_page` is registered with `after_commit` and returns early unless the flag is set.

## Never store a relation

A relation marshals as its SQL, so `Rails.cache.fetch { query }` re-runs the query on every hit; with `ORDER BY RANDOM()` that means a *different* result each time rather than the cached one. Call `.to_a` inside the block — `Transcript.get_for_home_page` does, and says why in a comment above the call.

Several older caches still return a relation rather than its rows, and this list is not exhaustive: `TranscriptLineStatus.allCached`, `FlagType.byCategory`, `TranscriptSpeaker.getByTranscriptId`, `TranscriptEdit.getStatsByDay`, `User.getStatsByDay`, `Collection.getForHomepage` and `Transcript.get_for_homepage` all cache the relation they build. Every one of them re-runs its query on each hit, which is the cost that has made none of them urgent: `Collection.getForHomepage` is at least ordered by title, and `Transcript.get_for_homepage` is a repeated query whose order is unspecified — `TranscriptsController#index` passes `order: 'id'`, but `sort_string` looks that hash up in its own `sort_options` table, finds nothing and returns nil, so the relation carries no `ORDER BY` at all. None of them is precedent, and none is a licence to add another: call `.to_a` inside the block, as `Transcript.get_for_home_page` does.

## Invalidate with a version token, not `delete_matched`

`Rails.cache` has no `delete_if`; calling it raises `NoMethodError`, and because `Publishable` reaches `publish!`/`unpublish!` from its `after_save` (`publish_if_needed`), that broke every save touching `publish` — the CMS bulk actions and a large slice of the suite.

`delete_matched(pattern)` is the API that takes a pattern rather than an exact key, and reaching for it is the mistake that looks like the fix. On `redis_cache_store` it is a `SCAN` across the whole keyspace, and the homepage invalidation ran once per record, so a bulk publish of a hundred transcripts issued a hundred scans.

Embed a version token in every key and move the token instead. `Transcript.home_page_cache_key` builds `"#{HOME_PAGE_CACHE_PREFIX}:#{home_page_cache_version}:#{digest}"`, and `clear_home_page_cache` mints a fresh token and writes it to `HOME_PAGE_CACHE_VERSION_KEY` — one write, no scan. The superseded entries are not deleted; they are unreachable and expire on `HOME_PAGE_CACHE_TTL`.

Mint the token rather than deriving it. Reading the token and writing back a successor is not atomic, and a writer that read before another invalidation landed puts the older token back afterwards. That is the one direction that matters: the entries cached under it are still live, so they become reachable again. A minted token was never in force before the call, so nothing can be cached under it.

Write the token with `Rails.cache.write`, `expires_in: nil`, and read it back with `Rails.cache.read`. A store-specific primitive is a trap here: `redis_cache_store` marshals what it stores, so a value written by `Rails.cache.increment` (`INCRBY`) is a bare integer that `read` cannot deserialise — the token then reads as the default, every invalidation is a silent no-op, and `MemoryStore` keeps the specs green because it round trips the value. The `expires_in: nil` is what stops the token inheriting a store-level default expiry, which would let it lapse back to a token whose entries are still cached. `spec/models/transcripts_spec.rb` pins both against a real `redis_cache_store`, which is the store production runs.

The consequence to keep in mind when writing a spec is that invalidation is observable through the key, not by the old entry disappearing — `Rails.cache.exist?(old_key)` stays `true` until the TTL. Assert that the key moved, or that the next read queries again, not that the entry was deleted.

## Build the key in one place

Build the key in one method so the pieces used to write cannot drift apart, and include every parameter that changes the result — filters, sort, page, and any ordering seed. `Transcript` hangs every homepage key off `HOME_PAGE_CACHE_PREFIX`, and `home_page_cache_key` is the only place that assembles it — prefix, `home_page_cache_version` and the parameter digest — while `clear_home_page_cache` moves that version and nothing else.

## Paginate a random order with a seed

Paginate a random order with a *seed* (`ORDER BY md5(transcripts.id::text || seed)`) carried in the query string, not `RANDOM()`: `RANDOM()` re-rolls per request, so page 2 repeats page 1 and skips the rest. `Transcript.randomize_list` takes `seed:`, `offset:` and `limit:`, and `Transcript.home_page_listing` asks for one row past the page to answer "is there another" without a second query.

The homepage and institution listings are paginated this way. The seed is not per visitor: `Transcript.home_page_seed` derives it from a window that matches `HOME_PAGE_CACHE_TTL`, so every visitor in a window shares one order and one cache entry, and `Transcript.issued_home_page_seed?` accepts only the windows the application issued — a continuation older than that restarts the listing rather than appending a different shuffle. The title order is the other kind of total order: `NATURAL_TITLE_KEY` encodes each digit run as a length prefix so it sorts by magnitude at any length.
