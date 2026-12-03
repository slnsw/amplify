---
applyTo: "app/**/*.rb"
description: "Ruby and Rails conventions for Amplify — service objects, Pundit policies, Draper decorators, PaperTrail, the RuboCop settings that matter, and the ActiveRecord/SQL traps that have already cost this repository time."
---

# Ruby and Rails conventions

## Conventions

- Start every Ruby file with `# frozen_string_literal: true`.
- Put business logic in service objects under `app/services/` rather than in fat models or controllers.
- Authorize with Pundit. Policies live in `app/policies/`, and controllers must call `authorize` before a mutation — `controllers.instructions.md` carries the controller half of that rule in full, including the actions that currently do not comply.
- Use Draper decorators in `app/decorators/` for view and presentation logic.
- Auditable models declare `has_paper_trail`.
- CarrierWave uploaders live in `app/uploaders/` — `AudioUploader`, `ImageUploader`, `CmsImageUploader` and `TranscriptUploader`.
- Tests build data with FactoryBot from `spec/factories/` and run under RSpec with `rails_helper`; `testing.instructions.md` covers the suite itself.
- Shared model behaviour lives in `app/models/concerns/`. `Publishable` and `UidValidation` are the ones you will meet most; `Publishable` drives `publish!`/`unpublish!` from `after_save`, and `caching.instructions.md` explains why that matters to the cache.

## Lint

`bundle exec rubocop` is the linter. `.rubocop.yml` sets `TargetRubyVersion: 3.4` and `NewCops: enable`, with the `rubocop-rails` and `rubocop-rspec` plugins loaded, so new cops arrive with a gem update rather than being opted into one at a time.

The settings that decide most arguments: `Layout/LineLength` is 120, `Metrics/MethodLength` is 15, `Metrics/ClassLength` is 150, and `Style/Documentation` is disabled — a class comment is for the reader, never something to add to satisfy the linter.

`bin/`, `config/` and `db/` are excluded, as are `node_modules/`, `vendor/`, `tmp/` and `log/`, so RuboCop never scans them and an offence will not be reported from there.

## ActiveRecord traps

Two conventions here cost this repository time before they were written down:

- **`exec_query` uses positional `$1, $2` placeholders** with `ActiveRecord::Relation::QueryAttribute` typed binds — named `:symbol` placeholders are not supported
- **Integer ID params from user input**: validate with `/\A\d+\z/` before binding — `.to_i` silently coerces `"abc"` to `0` and `"1 OR 1=1"` to `1`, producing wrong filters; use `param.to_s.match?(/\A\d+\z/)` as the guard and skip the condition on invalid input

## Prose and comments

Prose written in a comment, a doc, a commit body or a pull request description follows `writing-prose.instructions.md` — one paragraph per line, never a sentence wrapped across two.
