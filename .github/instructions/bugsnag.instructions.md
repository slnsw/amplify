---
applyTo: ["config/initializers/bugsnag.rb", "spec/initializers/**/*", "app/jobs/**/*.rb", "app/services/**/*.rb"]
description: "How Bugsnag is configured in Amplify, how the release stage is resolved, why unknown paths are discarded as bot traffic, and how to query the project from an agent session."
---

# Error reporting (Bugsnag)

`config/initializers/bugsnag.rb` is the whole configuration, and the `bugsnag` gem reads it at boot. Events come from `Bugsnag.notify` in `app/jobs/azure/speech_to_text_job.rb`, inside the `rescue StandardError` branch after the job marks the transcript failed, and from five calls in `app/services/voice_base/voicebase_api_service.rb`. Those two are the call sites this file knows about, so grep `Bugsnag.notify` across `app/` rather than trusting the list to be complete.

## The API key and the release stage

The key is read as `ENV['BUGSNAG_API_KEY']`, falling back to the historical misspelling `ENV['BUGSNUG_API_KEY']` so a host that already defines the old name keeps reporting while the conventional one is rolled out. Both are read with `.presence`, so an empty string leaves the key unset rather than configuring a blank one. `BUGSNAG_RELEASE_STAGE` overrides the stage, which otherwise defaults to `Rails.env` — and that default is the same on every host when `RAILS_ENV` is `production`, so set the stage per environment.

The key is never committed. It belongs in Figaro's `config/application.yml` on the Capistrano hosts, or in the container task definition, and the Sidekiq service needs it as well as Puma, because the job that notifies is not in the web process. The stage must also exist in the project's release-stage list in Bugsnag, or its events will not appear in the project's default view.

A host without a valid key logs `No valid API key has been set, notifications will not be sent` once and discards every event without raising. So an empty project means the key, not the code. Check the stage before believing a silent environment too: production reported while DEV and STG had no events at all, which looks exactly like "nothing has errored". Query each stage with the filter below rather than assuming, and a deliberate error on the host settles it in one request.

## `config/initializers/bugsnag.rb` was inert for years

The file sat in `config/deploy.rb`'s `linked_files` list, so what ran on the hosts came from `shared/` and every repository change to it deployed nothing. It is out of that list now, but the trap is general — `deploy-and-staging.instructions.md` carries it.

## Most "errors" are bot traffic and must be discarded

The catch-all route resolves any unknown path as an institution slug, so `/_phpmyadmin`, `/.well-known`, `/webui` and similar arrive as `ActiveRecord::RecordNotFound`. In the first twenty hours after production started reporting, that was 714 of 721 events, which buried everything worth reading. `config.discard_classes << 'ActiveRecord::RecordNotFound'` drops them; visitors get the app's 404 page either way.

Do not remove that line without replacing it with another filter. `spec/initializers/bugsnag_spec.rb` runs Bugsnag's own `DiscardErrorClass` middleware — `Bugsnag::Middleware::DiscardErrorClass.new(->(_report) {}).call(report)` then `report.ignore?` — so the examples fail if the class name stops matching the configured one, and it asserts that a `StandardError` is not discarded, so a discard rule that swallows everything fails too. The same spec covers the key fallback, the empty-string case and the stage resolution, restoring `api_key` and `release_stage` around each example.

## Querying the project from an agent session

Use the Data Access API with the configured token. The path sequence is `/user/organizations` (note that `/organizations` returns 404), then `/organizations/{id}/projects`, then `/projects/{id}/events`.

Event JSON names the stage `app.releaseStage`. Filters are encoded as query parameters of this form: `filters[app.release_stage][][type]=eq&filters[app.release_stage][][value]=staging`. The rate limit is 10 per window, so space the calls out rather than looping over stages.
