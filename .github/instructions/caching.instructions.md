---
applyTo: ["app/models/**/*.rb", "app/controllers/**/*.rb"]
description: "Caching rules that each broke production once — clear from after_commit not after_save, never store a relation, delete_matched is the only store purge, and seeded pagination for a random order."
---

# Caching

Three mistakes here each broke production, so treat them as rules.

## Clear from `after_commit`, never from `after_save`

Inside the save transaction the old rows are still the committed ones, so a concurrent reader repopulates the cache with pre-commit data that then survives its whole TTL.

Set a flag on the instance before the save and read it from an `after_commit` callback, so the case with no enclosing transaction — where the commit happens inside `update!` — still fires. `Transcript#publish!` and `Transcript#unpublish!` are the shape to copy: both set `@home_page_cache_stale = true` before calling `update!`, and `clear_cached_home_page` is registered with `after_commit` and returns early unless the flag is set.

## Never store a relation

A relation marshals as its SQL, so `Rails.cache.fetch { query }` re-runs the query on every hit; with `ORDER BY RANDOM()` that means a *different* result each time rather than the cached one. Call `.to_a` inside the block — `Transcript.get_for_home_page` does, and says why in a comment above the call.

Two call sites do not follow this, and they are exceptions rather than precedent: `Transcript.get_for_homepage` caches the relation it builds with `.paginate`, and `Collection.getForHomepage` caches `Collection.where(project_uid: …).order('title')`. `Collection.getForHomepage` is ordered by title and `TranscriptsController#index` passes `order: 'id'` to `Transcript.get_for_homepage`, so the cost at both is a repeated query rather than a visibly reshuffled page — which is why neither has been treated as urgent. Neither is a licence to add a third.

## `delete_matched(pattern)` is the only store-level purge

`Rails.cache` has no `delete_if`; calling it raises `NoMethodError`, and because `Publishable` reaches `publish!`/`unpublish!` from its `after_save` (`publish_if_needed`), that broke every save touching `publish` — the CMS bulk actions and a large slice of the suite. Use `delete_matched(pattern)`, the store-level API that takes a pattern; `Transcript.clear_home_page_cache` is the call site that does.

## Build the key in one place

Build the key in one method so the prefix used to write and the pattern used to clear cannot drift, and include every parameter that changes the result — filters, sort, page, and any ordering seed. `Transcript` hangs both off `HOME_PAGE_CACHE_PREFIX`: `home_page_cache_key` builds every homepage key from it and `clear_home_page_cache` deletes `"#{HOME_PAGE_CACHE_PREFIX}:*"`, so the write and the clear cannot disagree.

## Paginate a random order with a seed

Paginate a random order with a *seed* (`ORDER BY md5(id::text || seed)`) carried in the query string, not `RANDOM()`: `RANDOM()` re-rolls per request, so page 2 repeats page 1 and skips the rest.

The homepage's random order is not paginated today — `Transcript.randomize_list` is `order(Arel.sql('RANDOM()')).limit(home_page_size)`, a single page of at most `home_page_size` items — so this rule binds the moment that list gains a page parameter, or a second random list appears.
