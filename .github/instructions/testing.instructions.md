---
applyTo: "spec/**/*.rb"
description: "How Amplify's suite actually behaves — the layers and tags, the Capybara and Chrome traps, the factories that are broken, and the CI prerequisites. docs/testing.md is authoritative; this file is the short version and the rules."
---

# Testing

`docs/testing.md` is the map of the suite: every tag, every route-to-spec mapping, what the suite cannot prove, and the known defects it deliberately does not assert. Read it before writing or changing a spec. When this file and the specs disagree, the specs are the truth and this file is the bug.

## Layers

| Layer | Command | Cost |
| --- | --- | --- |
| Smoke subset | `bundle exec rspec --tag smoke` | ~15s. CI runs it first so a broken core journey fails fast; it is not a substitute for the full run. |
| Full suite | `bundle exec rspec` | ~2–3 min, and the only gate that counts. |
| One file or example | `bundle exec rspec spec/features/public/search_spec.rb` or `path/to_spec.rb:42` | seconds — use it while iterating. |

Do not expect the `:smoke` tag to cover what you changed: it is five journeys chosen because they break most often. Run the full suite before claiming a change is done.

## Browser and timing

Anything client-rendered needs `js: true`. The transcript editor is Backbone served from committed Gulp bundles, so a page that renders proves nothing about it. The global `after(:each, :js)` hook in `spec/support/features/javascript_errors.rb` fails an example when Chrome logged any `SEVERE` entry — never weaken it, and treat its failure as a real broken bundle rather than a flaky driver. `spec/features/routing/javascript_health_spec.rb` proves the hook still fires.

Never `sleep`, and never wrap Selenium calls in `Timeout.timeout` — it can abort an HTTP call to chromedriver half-way through and leave the session unusable. Use the `synchronize`-based helpers in `spec/support/features/waits.rb` (`wait_for_ajax_settle`, `wait_for_editor_boot`, `wait_for_scroll_to_finish`), which are included for `:js` examples.

Do not resize the browser inside a spec. The window size is a driver argument (`LocalChrome::WINDOW_SIZE`, 1400×900) because the suite runs in random order and a resize leaks into the next example.

`fill_in` into a `type="date"` — or any field whose handler fires per keystroke — types character by character, so it emits one AJAX request per character and whichever response lands last wins. `spec/features/admin/summary_spec.rb#set_date_field` sets the value in one `execute_script` and dispatches a single `change` event; copy that shape.

`spec/support/capybara_chrome_reset_workaround.rb` exists because Capybara 3.39.1 resets each session with `Storage.clearDataForOrigin, origin: '*'`, which Chrome 158 rejects, so every `:js` example fails *after* passing. Do not delete the file or its `require_relative` without re-running the whole suite; `docs/testing.md` names the removal test.

After a Chrome update the first `:js` run can crash inside the old chromedriver while Selenium Manager fetches the matching one. Re-run once before investigating.

## Assertions

Assert by reloading, not by reading the database. A spec that queries `TranscriptEdit.last` proves the model works, not the journey — reload the record or the page and assert on that.

Controller specs do not render views by default, so add `render_views` inside the `describe` when you assert on response body HTML; `spec/controllers/home_controller_spec.rb` and `spec/controllers/admin/cms/collections_controller_spec.rb` are where it is used today.

Use `fixture_file_upload`, not `File.open`, for file params: an `IO` left open leaks a file descriptor for the rest of the process. `spec/controllers/admin/cms/transcripts_controller_spec.rb` still passes three `File.open` handles and is not precedent.

## Factories and test data

Build test data through `build_content_world` (`spec/support/features/content_world.rb`), not ad hoc factories. It creates the pages and the reference data the views require, including the `TranscriptLineStatus` rows the editor dereferences by id, and it accepts keywords for publishing state, line and speaker counts, extra pages and extra transcripts. Unknown keywords raise.

The `:transcript_speaker` factory is broken: it declares `collection`, and `TranscriptSpeaker` has no `collection=` (only a `collection_id` column), so `create(:transcript_speaker)` and `create(:transcript_speaker, collection: …)` both raise `NoMethodError`. Pass `collection_id:` instead, as `build_content_world` and the existing model and service specs do.

`user_roles.name` carries a unique index, and `create(:user)` builds its own `user_role` with `name: 'user'`. Two `create(:user)` calls in one example therefore fail on the second, as does a second `create(:user, :admin)`. Reuse the row — `UserRole.find_by(name: 'user') || create(:user_role)` — or pass the role in explicitly.

Never assume a transcript has a status you did not set: `transcripts.transcript_status_id` defaults to `1`, so a new record resolves to whichever status row happens to hold id 1, and on a freshly created CI database that is the spec's own row. Give the record an explicit status.

## Stubbing and configuration

Stubbing `Pathname#realpath` needs `and_wrap_original` with a check on `original.receiver.to_s`, so only the paths under test are intercepted; `and_return(…)` catches `Rails.root` and every other `Pathname` and breaks unrelated code. `spec/jobs/azure/speech_to_text_job_spec.rb` is the working example.

Jobs run inline only for examples tagged `sidekiq: true`, which `spec/support/sidekiqs.rb` wraps in `Sidekiq::Testing.inline!`. An untagged example leaves the job in the test queue, so a spec asserting on a job's effects needs the tag; the rest of the job conventions are in `jobs.instructions.md`.

`.rspec` requires `rails_helper` for *every* spec file, including `spec/staging`, so those runs boot Rails and need a local `amplify_test` database even though they drive a remote host. Do not restructure `.rspec` to avoid that boot.

`spec/spec_helper.rb` sets `DISABLE_BOOTSNAP_COMPILE_CACHE` because Ruby 3.4.13, SimpleCov and bootsnap's iseq cache raise `should not compile with coverage`. Do not "fix" that by disabling bootsnap entirely; on a branch cut before that line existed, export `DISABLE_BOOTSNAP=1` instead.

## Continuous integration

`.github/workflows/rspec.yml` provides PostgreSQL and Redis services, Ruby 3.4.13, ImageMagick, and generates the untracked `config/database.yml` and `config/application.yml` from their samples. ImageMagick is not optional even though the `:transcript` factory attaches no image: `build_content_world` attaches `spec/fixtures/4k_example_image.jpg` to every transcript it builds, `ImageUploader` has `process :validate_dimensions`, and without the `magick` binary those examples fail with `MiniMagick::Invalid`. A change that needs a new binary or a new config key has to be added there too, or CI fails on a machine you cannot see.
