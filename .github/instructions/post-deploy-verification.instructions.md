---
description: "Use after a deploy to prove the release is healthy and find regressions a green suite cannot see — bin/staging-smoke for the deployed journeys, and Bugsnag last_seen compared against the deploy timestamp."
---

# Post-deploy verification

A green suite proves the code parses and that the specs' model of the application still holds. It does not prove the release is healthy, and the faults this file exists for are the ones that produce no failing example and no exception: a Gulp bundle that was never rebuilt, a project config that failed to load, a cache still answering with the previous release's rows, an asset that compiles on demand and makes the first request slow rather than wrong. Do this before telling the client a deploy is good.

The order below narrows: know what is live, expect the transition, drive the deployment, then compare what the error tracker recorded against the timestamp you recorded in step 1.

## 1. Record what is live, and when

Every later comparison is against this timestamp, so write it down before looking at anything else.

On the Capistrano path, each release is a directory under `releases/` named with the deploy time to the second — Capistrano's `set_release_path` builds it from `now`, which is `%Y%m%d%H%M%S` — and `current` is a symlink to the release that is serving. `current/REVISION` holds the SHA that was deployed. In the app directory on the host:

```bash
readlink current            # .../releases/20261203121500 — the deploy timestamp
cat current/REVISION        # the deployed commit
ls -1t releases | head -5   # this release and the ones before it
```

Check `current/REVISION` against the commit you meant to deploy rather than assuming: `git log -1 --format='%H %cI'` on the branch that stage deploys. `config/deploy/staging.rb:4` defaults to `develop` and `config/deploy/production.rb:4` to `master`, and `BRANCH` overrides both, so a deploy from a feature branch is invisible from the repository alone. `set :keep_releases, 5` (`config/deploy.rb:11`) bounds how far back the directory listing — and a rollback — can go.

On the CodeBuild path the SHA is the image tag: `codebuild/buildspec.yml` tags the image with `$CODEBUILD_RESOLVED_SOURCE_VERSION` as well as `latest`, so read the SHA from the image URI in the running task definition and never from `latest`, which names whichever image was pushed last. The deploy timestamp is when the pipeline's ECS deploy action replaced the task definition, or the service's own deployment-completed event; nothing in this repository records it, so take it from the pipeline run.

## 2. Expect a mixed-version window, and do not read it as a regression

The release does not become live all at once, and the order is knowable from the hooks. `deploy:migrate` runs in the `deploy:updated` phase — `Capfile` requires `capistrano/rails/migrations`, which hooks it after `deploy:updated` — which is before `deploy:publishing` swaps the `current` symlink, so for part of the deploy the new schema is in place while the old code is still serving. Sidekiq is quieted at `deploy:starting`, stopped after `deploy:updated` and started after `deploy:published`, so jobs queued during the deploy are picked up by the new release and jobs already in flight finish under the old one. `puma:smart_restart` is hooked to `deploy:published`, and with `puma_phased_restart` unset — nothing in `config/` sets it, so the hook runs `puma:restart` (`capistrano3-puma`'s `lib/capistrano/tasks/systemd.rake:90-103`) — it is a `systemctl --user restart` of the Puma unit rather than a reload, so a request during it is refused rather than served by the new code, and only once it returns can one be assumed to have hit the new release.

Both stages declare a single server with `roles: %w{web app db}` (`config/deploy/staging.rb:1`, `config/deploy/production.rb:1`), so the window is the length of a deploy rather than minutes of hosts on different revisions — but it is not zero: `config/deploy.rb:26` sets `puma_workers, 0`, so there is no second worker process serving while the first restarts, and a request that lands mid-restart gets a connection error rather than an application response. An error logged a few seconds either side of the timestamp is not evidence of anything; one that keeps occurring after it is.

## 3. Drive the deployment

`bin/staging-smoke` is the way to produce evidence instead of describing a page. It reads the origin from `STAGING_URL`, and a first argument overrides it:

```bash
STAGING_URL=https://<staging origin> bin/staging-smoke
bin/staging-smoke https://<staging origin>   # the same, by argument
```

With neither, the script prints `STAGING_URL is not set, so nothing was verified. Exiting 0.` and exits 0 before any report is written, so that terminal message is the evidence — there is no report to read. A run that did produce a report has a `Target:` line, and that line is worth reading before the verdict.

It writes `tmp/staging_report/report.md` — a table of journey, result, duration and screenshot, plus failures, browser console entries and the external links it did not visit — with one PNG per journey under `tmp/staging_report/screenshots/`. A failed journey exits it non-zero, and the exit code and the report agree about that — but not about anything earlier: the report directory is deleted before `rspec` starts, so a run that dies booting Rails — a local test database that is not there, a bundle that will not load — exits non-zero with an absent or header-only report, and the terminal output is then the only evidence of why. `STAGING_EMAIL`/`STAGING_PASSWORD` add the staff journeys and `STAGING_ADMIN_EMAIL`/`STAGING_ADMIN_PASSWORD` the admin ones; both pairs are skipped, not failed, when unset, so a report with fewer rows than usual is a configuration fact and not a pass.

A green report is evidence about the journeys it drove and nothing else. They are the examples in `spec/staging/smoke_spec.rb` and `spec/staging/authenticated_spec.rb`; `bundle exec rspec spec/staging --tag staging --dry-run --format doc` lists them without driving anything. Read the console appendix as carefully as the table: the `:js` hook fails an example only on a SEVERE entry, so the report prints every console level, and it names each journey whose console log could not be read rather than leaving an empty section that would read as a clean one.

Point the runner at staging only, and only at an environment whose credentials you own. The read-only guard, the S3 bucket staging shares with production, and the local test database the run needs are in `deploy-and-staging.instructions.md`; that file is the authority on all three. The journeys never cover the flow the ticket actually asked for unless the plan said to add one, which is what step 5's last paragraph is for.

## 4. Compare Bugsnag against the deploy timestamp

`bugsnag.instructions.md` carries the Data Access API sequence (`/user/organizations`, then `/organizations/{id}/projects`, then `/projects/{id}/events`), the `app.release_stage` filter encoding and the rate limit; use it rather than re-deriving the calls here. The token is an environment variable — name it in a command, never print it.

The comparison is the whole point. A grouped error whose `last_seen` — or an individual event whose `received_at` — is before the deploy timestamp means that class has not been seen since the deploy; it keeps the finding open only while nothing newer arrives. An occurrence after the timestamp, or a class that was never reported before it, is a finding: open it and check the stack against `current/REVISION`. Query the stage you deployed to — `BUGSNAG_RELEASE_STAGE` decides it, and it defaults to `Rails.env`, which is the same string on every host whose `RAILS_ENV` is `production`.

Two ways this comparison lies to you, both recorded in `bugsnag.instructions.md`. A stage that has never reported looks exactly like a healthy stage: a host without a valid key logs one line at boot and discards every event, and a stage missing from the project's release-stage list shows nothing. Confirm the stage was reporting before the deploy — or settle it with one deliberate error — before reading silence as health. And the `ActiveRecord::RecordNotFound` events that most bot traffic produces are discarded in the application, so they reach neither the project nor you, and their absence says nothing about the release.

## 5. Check what the suite cannot see

- **Assets.** `config.assets.compile` is `true` in `config/environments/production.rb:31` and `config/environments/staging.rb:37`, so a missing precompiled asset is compiled on demand instead of returning a 404 — it shows up as a slow first request and in the served bytes, not in the status code. The Gulp bundles are committed build output that no deploy step regenerates, because `assets:precompile` covers Sprockets and not Gulp; `views-and-assets.instructions.md` has the rebuild command and the reason a source-only change ships nothing. Load a page and confirm the CSS and JS requests return the content you expect, not merely 200.
- **The post-deploy rake chain ran, or did not.** `config/deploy.rb:44-55` hangs four tasks on `deploy:updated`, scoped `on roles(:web)` (`:45`): `project:load['nsw-state-library-amplify']`, `assets:precompile`, `cache:clear` and `sitemap:generate`. `grep -n 'execute :rake' config/deploy.rb` re-derives that list rather than trusting this bullet to be complete — `deploy-and-staging.instructions.md` records that a task added there changes what every deploy does, which is the authority on the chain. On the CodeBuild/ECS path nothing runs them — `codebuild/buildspec.yml` only builds, tags and pushes the image, and the pipeline swaps the task definition — and nothing in this repository runs `db:migrate` there either, so check what the task definition or pipeline does before assuming the schema matches the code. On that path run the same tasks once against the new revision, from the new release on the host or in a container of the new image rather than in your checkout, and say in the report which you ran and which you did not: `bin/rake "project:load['nsw-state-library-amplify']"`, `bin/rake assets:precompile`, `bin/rake cache:clear`, plus `bin/rake sitemap:generate` if pages changed.
- **Cache.** `cache:clear` is `Rails.cache.clear` (`lib/tasks/cache.rake`), and in a Capistrano deploy it runs against the new release before `current` swaps — so the old release briefly reads a cache written by the new code. After a rollback, or on any path that did not run the chain, clear it yourself; the store is shared, not per-release.
- **Background work.** A job that ran under the old release can fail once the schema has moved, and a Sidekiq unit that restarted into an error looks like silence rather than a failure. The unit names are the plugins' defaults — `#{application}_puma_#{stage}` and `#{application}_sidekiq_#{stage}` — so `systemctl --user list-units 'nsw-state-library-amplify*'` re-derives them, and `journalctl --user -u <unit> -rn 100` reads the tail. If the units are not there, ask the system manager instead of the user one. `/sidekiq` is mounted behind an admin check (`config/routes.rb:73-75`), so reading the queue needs an admin session: use a dedicated admin account you own on that environment and load the page only, never a shared or personal account that can administer content, and never widen access to see it — the constraint `deploy-and-staging.instructions.md` puts on the runner, which an admin account breaks even while the guard is watching.
- **The flow the ticket named.** The staging journeys are the same for every deploy. If the change altered something a user does, drive that specific journey on the deployment by hand, or add the journey to `spec/staging` as part of the change, so this and later deploys check it.

## 6. If it is not healthy

`cap <stage> deploy:rollback` points `current` at the previous release and restarts Puma and Sidekiq, and `ROLLBACK_RELEASE=<release directory>` names a specific one. It requires at least two release directories, which `keep_releases 5` usually leaves in place. What a rollback does not do is re-run the `deploy:updated` chain: it walks `deploy:reverting`/`deploy:reverted`/`deploy:publishing`/`deploy:published` instead, so migrations are not reversed, the four rake tasks do not fire, and the cache still holds what the failed release wrote. Clear the cache, and re-run `bin/staging-smoke` after the rollback rather than assuming the previous release still works.

## 7. Report it, with numbers

Record the deployed SHA, the release timestamp or pipeline deploy time, the journey counts from `tmp/staging_report/report.md`, the Bugsnag classes whose last occurrence predates the deploy, and which post-deploy tasks you ran by hand. Put that under a `## Post-deploy verification` heading in the PR description. "`/` renders in 210ms and the bundle hash matches the committed one" is reviewable; "looks good" is not.

A reply to the client waits for an explicit yes — `zendesk-ticket-workflow.instructions.md` is where that rule lives, along with the formatting it asks for. Do all of this before telling the client a deploy is good.
