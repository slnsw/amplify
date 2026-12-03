---
applyTo: ["config/deploy.rb", "Capfile", "codebuild/**/*", "bin/staging-smoke", "spec/staging/**/*"]
description: "Deploying and verifying Amplify — Capistrano and CodeBuild, the linked_files trap that made repository changes inert, the read-only staging guard, and the bucket staging shares with production."
---

# Deploying and verifying a deployed environment

Two deploy paths exist — Capistrano onto a Linux host, and CodeBuild into ECS — and a change that works on one is not evidence for the other. Capistrano deploys a checkout and runs Puma and Sidekiq as systemd units: `Capfile` installs `Capistrano::Puma::Systemd` and `capistrano/sidekiq`, and `config/deploy.rb` sets `init_system` to `:systemd` with `sidekiq_processes` at 5. `codebuild/buildspec.yml` is the container path: it builds the image, pushes it to ECR under both `latest` and `$CODEBUILD_RESOLVED_SOURCE_VERSION`, and writes `imagedefinitions-web.json` and `imagedefinitions-sidekiq.json` for the pipeline's ECS Deploy actions. A change that works on one path is not evidence for the other.

## The post-deploy rake chain

`config/deploy.rb` hangs `after :updated, :update_config` on the deploy, and inside one release directory it runs, in this order: `project:load['nsw-state-library-amplify']`, `assets:precompile`, `cache:clear`, `sitemap:generate`. The first loads the project content from `project/<id>/project.json`, the third is `Rails.cache.clear`, and the last regenerates the sitemap — all three exist in `lib/tasks/` (`project.rake`, `cache.rake`, `sitemap.rake`) beside Rails' own `assets:precompile`. `grep -n 'execute :rake' config/deploy.rb` re-derives the list, which is worth doing because a new task added there changes what every deploy does.

## `linked_files` makes repository changes inert

`set :linked_files, %w{config/database.yml config/application.yml config/frontend.yml}` means those three paths on the host are symlinks into `shared/`, so the file that runs is the one on the server and a commit to the repository version deploys nothing. Two of the three are untracked and expected to be supplied per environment; `config/frontend.yml` is the sharp case, because it *is* tracked and a developer editing it changes what they see in the checkout while the host keeps reading `shared/config/frontend.yml`. The committed templates are `config/database.sample.yml`, `config/application.sample.yml` and `config/frontend.sample.yml`. To change behaviour on a deployed host you must either remove the entry from `linked_files` so the checked-out file is used, or change the file in `shared/` on the host — the latter is invisible to the repository, so record it somewhere a reviewer will find it.

The same trap is why `config/initializers/bugsnag.rb` was inert for years: it sat in that list, so the initializer that ran came from `shared/` and every repository change to it was a no-op. It is not in the list now — the list is the three config files above — but that is history worth knowing, because the failure mode looks exactly like "the change had no effect" rather than "the deploy ignored it". `linked_dirs` is the same idea for directories (`log`, `tmp/pids`, `tmp/cache`, `tmp/sockets`, `vendor/bundle`, `node_modules`, `config/certificates`, `app/files/uploads`), so anything written under those on the host survives a deploy.

## Staging shares a bucket with production

Staging and production share one S3 bucket, so any upload from a staging run is a production write. This is a recorded operational fact from the monolith's history, restated in the header comment of `spec/staging/read_only_guard.rb`; nothing in this repository proves it, and nothing in this repository can enforce it. Treat it as true and design every remote check around it.

`GET` is not automatically read-only here, for the same reason. `GET /admin/cms/transcripts/:id/sync` enqueues a billable Azure speech-to-text job that rewrites the transcript's lines, and `GET /users/sign_out` ends the session because Devise is configured with `sign_out_via = :get`. That is also why an authenticated journey must never walk links: a crawler that follows an admin page's actions is one click from a billable job and an upload.

## `bin/staging-smoke` is the way to produce evidence

`bin/staging-smoke <url>` drives the environment named by `STAGING_URL` through headless Chrome and writes `tmp/staging_report/report.md` — a table of journey, result, duration and screenshot, plus failures and console entries — with one PNG per journey under `tmp/staging_report/screenshots/`. It exits 0 when the run is green or when no URL was given, and non-zero on any failed journey. Use it instead of describing what a page looks like.

The runner is meant to be read-only, and the guard reports a write after the fact rather than preventing it. Every request the browser makes is checked by `spec/staging/read_only_guard.rb`, which fails on any non-GET except a short tolerated set: the `/users/sign_in` POST that establishes the session, two same-origin POSTs that only read (`/authenticate` and `/collections/list`), the report-only CSP endpoint, and browser-generated analytics beacons. It also fails on a GET to a path known to have side effects — the CMS sync above and `/users/sign_out` — which is the check that keeps a link walk from enqueuing work. Because the guard raises only after the request has been sent, what actually keeps a run off the shared bucket is that the journeys drive read-only page objects; the guard is the tripwire that reports when one does not. Those lists are constants in that file, so `grep -n 'POST_PATHS\|SIDE_EFFECT_GET_PATHS\|ANALYTICS_HOSTS' spec/staging/read_only_guard.rb` re-derives the tolerated list rather than trusting this paragraph to be complete.

Never point the runner at an environment whose credentials you do not own. The authenticated journeys take accounts from the environment (`STAGING_EMAIL`/`STAGING_PASSWORD` for a staff account, `STAGING_ADMIN_EMAIL`/`STAGING_ADMIN_PASSWORD` for an admin), and an admin account can change content even when the guard is watching.

## A staging run needs a local test database

`.rspec` carries `--require rails_helper`, so every spec file — `spec/staging` included — boots Rails through `config/environment` before an example is considered. A staging run therefore needs a local `amplify_test` database and the untracked `config/database.yml` that names it, even though the journeys drive a remote deployment rather than the local app and the anonymous ones are written to touch no database. The run fails early with a database connection error that has nothing to do with the environment being verified, so set up the local database first rather than debugging the failure as a staging problem.
