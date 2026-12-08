# Copilot Instructions — Amplify

## Project Overview

Amplify is a Rails 8.1 transcript correction platform for collaborative editing of machine-generated audio transcripts. Built for the State Library of NSW.

This file is the index and the non-negotiables. The detail lives in the sixteen topic files under `.github/instructions/`, and each of those loads when a file matching its `applyTo` globs is opened or when the task is named by its `description`. Read the file the table below points at before working in that area. `grep -n '^applyTo' .github/instructions/*.instructions.md` re-derives which files are path-scoped and which are reached by intent alone.

## Tech Stack

- **Ruby** 3.4.13 (`.tool-versions`, `Gemfile`) and **Rails** 8.1.4 — `Gemfile` pins `'~> 8.1', '>= 8.1.4'` and `Gemfile.lock` resolves 8.1.4.
- `config.load_defaults 8.0` in `config/application.rb` lags the framework, so the application runs 8.1 code under 8.0 defaults. Raising it changes behaviour across the application and belongs in its own change with its own full-suite run, not in a drive-by edit; `instructions/security-vulnerabilities.instructions.md` states the same lag among the configuration-level findings, which is where its security framing lives.
- **PostgreSQL** with `pg_search` (trigram + full-text); the extensions in use are `pg_trgm` and `fuzzystrmatch`.
- **Sidekiq** 7.3.9 on Redis for background jobs.
- **Devise** 5.0.4 for authentication (Google/Facebook OAuth + email).
- **Pundit** 2.0.1 for authorization; **Draper** 4.0.2 for decorators; **PaperTrail** 17 for audit logging.
- **CarrierWave** 3.1.4 with fog-aws for file uploads.
- **Bootstrap** 4.3.1, with Sprockets compiling the stylesheets and a Gulp pipeline building the JavaScript bundles. `instructions/views-and-assets.instructions.md` says which pipeline owns which file, because editing the wrong one changes nothing that is served.
- **Azure Cognitive Services** for speech-to-text.
- **RSpec** — `rspec-rails` 6.0.2 on `rspec-core` 3.12.2 — with FactoryBot 5.0.2, Capybara 3.39.1 and Shoulda Matchers 7.0.1. SimpleCov 0.16.1 writes `coverage/index.html`.

## Non-negotiables

### This repository is public

Everything committed here — code, commit messages, branch names, PR titles and bodies, docs, code comments, test names — is world-readable, so:

- Never commit credentials, tokens, keys, customer or staff personal data, or real production and staging hostnames beyond the public site URLs.
- Never publish reproduction steps or an impact assessment for an **unfixed** vulnerability. Fixes may be described as fixes; they must not read as exploit instructions. `SECURITY.md` is the policy, and `instructions/security-vulnerabilities.instructions.md` is the procedure.
- `pull_requests/`, `.superpowers/` and `coverage/` are gitignored and hold internal plans, PR drafts and agent workspaces. Never `git add -A` or `git add .`; stage explicit paths in every commit.
- Plans go to the gitignored `pull_requests/<ticket>_PLAN_<SLUG>.md`, never to a tracked path. `instructions/zendesk-ticket-workflow.instructions.md` has the file names and the handling of the ticket that supplies the requirements.
- Do not add a failing or pending spec that demonstrates an unfixed security problem.

### The verification gate

- Run the focused spec, then `bundle exec rspec --tag smoke`, then the full `bundle exec rspec`, and report the counts you actually saw. `instructions/testing.instructions.md` says what each layer covers and what it cannot prove.
- RuboCop: compare against the base commit before claiming "no new offences". This repository carries pre-existing offences in `app/controllers`, `spec/spec_helper.rb` and a few support files, so a count means nothing without the base count beside it; `instructions/copilot-review-false-positives.instructions.md` has the `--stdin` recipe that reads a committed version without a worktree.
- The suite is only trustworthy if it fails when the feature is removed. If you add a spec, break the code once and watch it go red.
- The security scans are `bundle exec brakeman --no-pager` for this application's own code and `bundle exec bundler-audit check --update` for Ruby dependencies; `npm audit --omit=dev` covers the production JavaScript dependencies. `instructions/security-vulnerabilities.instructions.md` carries the flags, the ignore files and how to read a non-zero exit, which is not by itself a verdict on the dependency set.
- Documentation-only changes need no suite run.

## Where things live

| What | Where |
| --- | --- |
| Controllers | `app/controllers/` — `admin/` for the CMS and `api/` for JSON; conventions in `instructions/controllers.instructions.md` |
| Services | `app/services/` — business logic belongs here rather than in a fat model or controller |
| Policies | `app/policies/` — Pundit, with `authorize` before every mutation |
| Decorators | `app/decorators/` — Draper, called from views as `.decorate` |
| Jobs | `app/jobs/` — Sidekiq-backed, including the Azure speech-to-text pipeline under `azure/` |
| Uploaders | `app/uploaders/` — CarrierWave audio, image, CMS image and transcript uploaders |
| Models and concerns | `app/models/` and `app/models/concerns/` — `Publishable` and `UidValidation`; the core chain is `Institution` → `Collection` → `Transcript` → `TranscriptLine` → `TranscriptEdit` |
| Views | `app/views/` — ERB templates |
| JavaScript and CSS | `gulp/js` and `gulp/templates` compile into the committed bundles in `public/assets/js`; stylesheets are Sprockets under `app/assets/stylesheets` |
| Project content | `project/<project-id>/` — `project.json`, pages and templates, loaded by `bin/rake project:load['project-id']` |
| Docs | `docs/` — `architecture.md` and `testing.md` are the two a change usually needs; `README.md` covers setup |

## Common commands

```bash
foreman start                             # start the app and Sidekiq
bundle exec rspec                         # full suite, about 2-3 minutes
bundle exec rubocop                       # lint
bundle exec brakeman --no-pager           # static security analysis
bundle exec bundler-audit check --update  # Ruby dependency advisories
bin/rake project:load['project-id']       # load project content from project/<id>/project.json
bin/rake cache:clear                      # Rails.cache.clear
```

`bundle exec rspec --tag smoke` is the fast subset — five examples, under half a minute here — and `bin/staging-smoke` drives a deployed environment instead of the suite. There is no `bin/brakeman`: brakeman is a development-group gem and runs through bundler only, and `--no-pager` is required because paging is its default for terminal output.

## Instruction files

| File | Applies when |
| --- | --- |
| [ruby-rails-conventions](instructions/ruby-rails-conventions.instructions.md) | `app/**/*.rb` — conventions, Pundit and Draper, the RuboCop settings that matter, the ActiveRecord and SQL traps that have already cost time |
| [controllers](instructions/controllers.instructions.md) | `app/controllers/**/*.rb` — `authorize` before every mutation, the admin and api namespaces, the catch-all institution route, where caching belongs |
| [caching](instructions/caching.instructions.md) | `app/models/**/*.rb`, `app/controllers/**/*.rb` — the three caching mistakes that each broke production, and seeded pagination for a random order |
| [jobs](instructions/jobs.instructions.md) | `app/jobs/**/*.rb`, `spec/jobs/**/*.rb` — the Azure speech-to-text pipeline, rescue ordering, the `/tmp` realpath trap on macOS |
| [testing](instructions/testing.instructions.md) | `spec/**/*.rb` — the layers and tags, the Capybara and Chrome traps, the factories that are broken, the CI prerequisites. `docs/testing.md` is authoritative |
| [migrations](instructions/migrations.instructions.md) | `db/**/*` — schema migrations versus `db/data/`, what an applied migration can and cannot be, why a spec must not depend on auto-increment ids |
| [views-and-assets](instructions/views-and-assets.instructions.md) | `app/views/**/*`, `app/assets/**/*`, `gulp/**/*`, `app/helpers/**/*`, page objects and features — the two asset pipelines, the committed bundles, Summernote's AutoSync, never building a selector from user text |
| [bugsnag](instructions/bugsnag.instructions.md) | the Bugsnag initializer, `spec/initializers`, jobs and services — release-stage resolution, why bot traffic is discarded, querying the project from an agent session |
| [deploy-and-staging](instructions/deploy-and-staging.instructions.md) | `config/deploy.rb`, `Capfile`, `codebuild/**/*`, `bin/staging-smoke`, `spec/staging/**/*` — the two deploy paths, the `linked_files` trap, the read-only guard that reports a write after the fact rather than preventing one, the bucket staging shares with production |
| [writing-prose](instructions/writing-prose.instructions.md) | any `**/*.md` — one paragraph per line, and the same rule in commit bodies and PR descriptions |
| [copilot-review-threads](instructions/copilot-review-threads.instructions.md) | a review round on a pull request — fetch threads and review bodies, validate against the reviewed commit, fix, reply, resolve, sync the description |
| [copilot-review-false-positives](instructions/copilot-review-false-positives.instructions.md) | before acting on any review finding — the findings this repository has already settled, each with the spec that pins it |
| [security-vulnerabilities](instructions/security-vulnerabilities.instructions.md) | a security scan, a CVE or an end-of-life audit — the commands, the CodeQL escaping rule, the minimum-patch upgrade rule, the configuration-level findings that recur |
| [session-efficiency](instructions/session-efficiency.instructions.md) | when a session is getting expensive — keeping large output out of the transcript, batching probes, verifying proportionally |
| [post-deploy-verification](instructions/post-deploy-verification.instructions.md) | after a deploy — `bin/staging-smoke` for the deployed journeys, and Bugsnag `last_seen` compared against the deploy timestamp |
| [zendesk-ticket-workflow](instructions/zendesk-ticket-workflow.instructions.md) | a request from a Zendesk ticket — the ticket as the requirements document, the local file names, and the rule that nothing is posted to Zendesk without an explicit yes |
