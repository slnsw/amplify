---
applyTo: "app/models/**/*.rb,app/controllers/**/*.rb"
description: "Caching rules that each broke production once — clear from after_commit not after_save, never store a relation, delete_matched is the only store purge, and seeded pagination for a random order."
---

# Caching

Three mistakes here each broke production, so treat them as rules.

## Clear from `after_commit`, never from `after_save`

Inside the save transaction the old rows are still the committed ones, so a concurrent reader repopulates the cache with pre-commit data that then survives its whole TTL.

Set a flag on the instance before the save and read it from an `after_commit` callback, so the case with no enclosing transaction — where the commit happens inside `update!` — still fires. `Transcript#publish!` and `Transcript#unpublish!` are the shape to copy: both set `@home_page_cache_stale = true` before calling `update!`, and `clear_cached_home_page` is registered with `after_commit` and returns early unless the flag is set.

## Never store a relation

A relation marshals as its SQL, so `Rails.cache.fetch { query }` re-runs the query on every hit; with `ORDER BY RANDOM()` that means a *different* result each time rather than the cached one. Call `.to_a` inside the block — `Transcript.get_for_home_page` does, and says why in a comment above the call.

Several older caches still return a relation rather than its rows, and this list is not exhaustive: `TranscriptLineStatus.allCached`, `FlagType.byCategory`, `TranscriptSpeaker.getByTranscriptId`, `TranscriptEdit.getStatsByDay`, `User.getStatsByDay`, `Collection.getForHomepage` and `Transcript.get_for_homepage` all cache the relation they build. Every one of them re-runs its query on each hit, which is the cost that has made none of them urgent: `Collection.getForHomepage` is at least ordered by title, and `Transcript.get_for_homepage` is a repeated query whose order is unspecified — `TranscriptsController#index` passes `order: 'id'`, but `sort_string` looks that hash up in its own `sort_options` table, finds nothing and returns nil, so the relation carries no `ORDER BY` at all. None of them is precedent, and none is a licence to add another: call `.to_a` inside the block, as `Transcript.get_for_home_page` does.

## `delete_matched(pattern)` is the only store-level purge

`Rails.cache` has no `delete_if`; calling it raises `NoMethodError`, and because `Publishable` reaches `publish!`/`unpublish!` from its `after_save` (`publish_if_needed`), that broke every save touching `publish` — the CMS bulk actions and a large slice of the suite. Use `delete_matched(pattern)`, the store-level API that takes a pattern; `Transcript.clear_home_page_cache` is the call site that does.

## Build the key in one place

Build the key in one method so the prefix used to write and the pattern used to clear cannot drift, and include every parameter that changes the result — filters, sort, page, and any ordering seed. `Transcript` hangs both off `HOME_PAGE_CACHE_PREFIX`: `home_page_cache_key` builds every homepage key from it and `clear_home_page_cache` deletes `"#{HOME_PAGE_CACHE_PREFIX}:*"`, so the write and the clear cannot disagree.

## Paginate a random order with a seed

Paginate a random order with a *seed* (`ORDER BY md5(transcripts.id::text || seed)`) carried in the query string, not `RANDOM()`: `RANDOM()` re-rolls per request, so page 2 repeats page 1 and skips the rest. `Transcript.randomize_list` takes `seed:`, `offset:` and `limit:`, and `Transcript.home_page_listing` asks for one row past the page to answer "is there another" without a second query.

The homepage and institution listings are paginated this way. The seed is not per visitor: `Transcript.home_page_seed` derives it from a window that matches `HOME_PAGE_CACHE_TTL`, so every visitor in a window shares one order and one cache entry, and `Transcript.issued_home_page_seed?` accepts only the windows the application issued — a continuation older than that restarts the listing rather than appending a different shuffle. The title order is the other kind of total order: `NATURAL_TITLE_KEY` encodes each digit run as a length prefix so it sorts by magnitude at any length.
