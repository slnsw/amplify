---
applyTo: "spec/**/*.rb,.github/workflows/rspec.yml"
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

`page.driver.browser` launches the browser as a side effect, so it must not be used to ask whether one started. A skipped example never opened one, and reading the log through `driver.browser` turns the skip into a failure on a runner without a browser; `spec/support/features/javascript_errors.rb#browser_started?` checks `driver.instance_variable_get(:@browser).nil?` instead, and `spec/staging/read_only_guard.rb:124` does the same.

A page object must not wait for a row when "no rows" is a valid answer: `page.find(TRANSCRIPT_TITLES)` in `InstitutionPage#apply_filters` reported a correctly empty filter result as "the filtered page has not loaded", because `find` waits for a match that will never arrive. The method waits for the new document instead, and `spec/support/page_objects/institution_page.rb` carries the comment.

## Assertions

Assert by reloading, not by reading the database. A spec that queries `TranscriptEdit.last` proves the model works, not the journey — reload the record or the page and assert on that.

Controller specs do not render views by default, so add `render_views` inside the `describe` when you assert on response body HTML; `spec/controllers/home_controller_spec.rb` and `spec/controllers/admin/cms/collections_controller_spec.rb` are where it is used today.

Use `fixture_file_upload`, not `File.open`, for file params: an `IO` left open leaks a file descriptor for the rest of the process. `spec/controllers/admin/cms/transcripts_controller_spec.rb` still passes three `File.open` handles and is not precedent.

A persistence assertion is vacuous when the value it asserts is the one the record already holds. `user_roles.transcribing_role` defaults to `registered_user` (`db/schema.rb`), so a spec that saves `registered_user` and then reloads and asserts it passes whether or not the update ran. Read the starting value first, change it to the other member of the enum — `admin`, per `app/models/user_role.rb` — and assert that; the admin profile update in `app/controllers/admin/profiles_controller.rb` is where the trap sits.

## Factories and test data

Build test data through `build_content_world` (`spec/support/features/content_world.rb`), not ad hoc factories. It creates the pages and the reference data the views require, including the `TranscriptLineStatus` rows the editor dereferences by id, and it accepts keywords for publishing state, line and speaker counts, extra pages and extra transcripts. Unknown keywords raise.

The `:transcript_speaker` factory is broken: it declares `collection`, and `TranscriptSpeaker` has no `collection=` (only a `collection_id` column), so `create(:transcript_speaker)` and `create(:transcript_speaker, collection: …)` both raise `NoMethodError`. Pass `collection_id:` instead, as `build_content_world` and the existing model and service specs do.

`user_roles.name` carries a unique index, and `create(:user)` builds its own `user_role` with `name: 'user'`. Two `create(:user)` calls in one example therefore fail on the second, as does a second `create(:user, :admin)`. Reuse the row — `UserRole.find_by(name: 'user') || create(:user_role)` — or pass the role in explicitly.

Never assume a transcript has a status you did not set: `transcripts.transcript_status_id` defaults to `1`, so a new record resolves to whichever status row happens to hold id 1, and on a freshly created CI database that is the spec's own row. Give the record an explicit status.

## Stubbing and configuration

Stubbing `Pathname#realpath` needs `and_wrap_original` with a check on `original.receiver.to_s`, so only the paths under test are intercepted; `and_return(…)` catches `Rails.root` and every other `Pathname` and breaks unrelated code. `spec/jobs/azure/speech_to_text_job_spec.rb` is the working example.

Jobs run inline only for examples tagged `sidekiq: true`, which `spec/support/sidekiqs.rb` wraps in `Sidekiq::Testing.inline!`. An untagged example leaves the job in the test queue, so a spec asserting on a job's effects needs the tag; the rest of the job conventions are in `jobs.instructions.md`.

`.rspec` requires `rails_helper` for *every* spec file, so a staging run boots Rails like any other; `deploy-and-staging.instructions.md` carries the local `amplify_test` database that run needs, and `copilot-review-false-positives.instructions.md` carries why `.rspec` must not be special-cased.

`spec/spec_helper.rb` sets `DISABLE_BOOTSNAP_COMPILE_CACHE` because Ruby 3.4.13, SimpleCov and bootsnap's iseq cache raise `should not compile with coverage`. Do not "fix" that by disabling bootsnap entirely; on a branch cut before that line existed, export `DISABLE_BOOTSNAP=1` instead.

Devise's test helpers are included per type in `spec/support/devise.rb` — `Devise::Test::ControllerHelpers` for controller specs and `Devise::Test::IntegrationHelpers` for feature specs — so sign in through `sign_in` rather than stubbing `current_user`.

SimpleCov writes `coverage/index.html` (`SimpleCov.start 'rails'` in `spec/spec_helper.rb`), and `spec/examples.txt` is the status file `--only-failures` reads; `docs/testing.md` maps both (`grep -n 'Coverage' docs/testing.md`).

The suite never reaches Azure: `spec/support/azures.rb` stubs it, and the inventory of what the stand-in covers is in `docs/testing.md` (`grep -n 'Azure Speech-to-Text' docs/testing.md`).

## Probes, races and reproducing a failure

To prove a race is real, delay the thing it races rather than looping the spec. Add `sleep 1` to the controller action or endpoint under test and watch the old code fail; a race that passes without the delay has not been shown to exist. That `sleep` goes in the code under test and comes straight back out — the ban in **Browser and timing** is on sleeping inside an example.

A `git worktree` checkout of this repository needs its own copy of the untracked config — `config/database.yml`, `config/application.yml` and `.env` — and its own `.tool-versions`, or the suite dies in ExecJS with `No version is set for command node` before any example runs. `git ls-files config/database.yml config/application.yml .env` prints nothing, which is why the copy is needed; copy them rather than debugging the failure.

A passing re-run is not proof a flake is fixed. Reproduce the CI condition instead: `bundle exec rspec --seed <the seed CI printed>`, and where ids are involved reset the sequence (`ALTER SEQUENCE <table>_id_seq RESTART WITH 1`) so the test database looks freshly created. `session-efficiency.instructions.md` carries the seed rule and its reason; the sequence reset is the part that rule does not cover.

A new spec file reshuffles the random order, so a latent order dependency can appear in CI while the file passes locally. When exactly one unrelated example fails, suspect shared state — status rows, sequences, class-level caches — before dismissing it as a flake.

A synthetic example group registers itself with `RSpec.world`. `RSpec::Core::ExampleGroup.describe` inside an example adds a group that stays for the rest of the process, so the example set and the totals then depend on whether that spec ran. Delete it from `RSpec.world.example_groups` and from `filtered_examples`, and reset `@example_count`. The run's filters apply to it too, which leaves its example unrun with a `nil` status — reading as "the hook never fired" — so add it to `filtered_examples` before running it.

`after` hooks run in reverse registration order and `before` hooks run in registration order — `rspec-core` registers `after` with `:prepend` and `before` with `:append`. `spec/rails_helper.rb` requires `spec/support/**/*.rb` in sorted order, so registration order is alphabetical: a probe that must observe another `after` hook's effect has to be registered before it, and a probe in a later-sorting file runs *ahead* of an `after` hook registered earlier. Do not infer the order from where a line sits in a file: measure inside the example, or register the probe deliberately.

## Continuous integration

`.github/workflows/rspec.yml` provides PostgreSQL and Redis services, Ruby 3.4.13, ImageMagick, and generates the untracked `config/database.yml` and `config/application.yml` from their samples. ImageMagick is not optional even though the `:transcript` factory attaches no image: `build_content_world` attaches `spec/fixtures/4k_example_image.jpg` to every transcript it builds, `ImageUploader` has `process :validate_dimensions`, and without the `magick` binary those examples fail with `MiniMagick::Invalid`. A change that needs a new binary or a new config key has to be added there too, or CI fails on a machine you cannot see.
