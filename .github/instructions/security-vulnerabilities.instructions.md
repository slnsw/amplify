---
description: "Use when running the security scan, addressing a CVE, or auditing Ruby/Rails/PostgreSQL and major gems for end-of-life — the commands, the CodeQL escaping rule, the minimum-patch upgrade rule, and the configuration-level findings that recur."
---

# Security and dependency vulnerabilities

`SECURITY.md` is the policy and this file is the procedure. The policy is the part that constrains the work: a security change says what it fixed and never how to exploit it, reproduction detail stays in the private advisory, and no spec that demonstrates an unfixed vulnerability is added to a public branch. Nothing below needs a specific advisory quoted to be useful, so do not quote one.

## The scans

| Command | Covers | A clean result |
| --- | --- | --- |
| `bundle exec brakeman --no-pager` | this application's own code | `Security Warnings: 0`, with `Ignored Warnings:` beside it |
| `bundle exec bundler-audit check --update` | `Gemfile.lock` against ruby-advisory-db | `No vulnerabilities found` |
| `npm audit --omit=dev` | `package-lock.json`, production dependencies | `found 0 vulnerabilities` |

Those are the local scans, and they are not the whole set. CodeQL runs on this repository and reviews changed lines, but no workflow file here configures it (`ls .github/workflows/` lists only `rspec.yml`), so how it is enabled cannot be read from this checkout — default setup is a repository setting rather than a file, and this file does not assert that it is on. Where it does run, its findings surface on the pull request, as review comments and check runs, rather than in a terminal. `bundle audit check --update` is the same command as the `bundle exec` form above, reached through Bundler's subcommand lookup; either works, and this file names one so a reader does not have to decide.

The CodeQL rule that matters most here is `rb/incomplete-sanitization`, and it fails the check rather than warning: any `gsub`/`tr` that escapes for a format — markdown tables, HTML, CSV — must escape the escape character first, so the backslash pass runs before the pass for the delimiter it would otherwise introduce. No site in `app/` or `lib/` does format escaping today, so this is a rule for the next one rather than a description of existing code, and `grep -rnE 'gsub|\.tr\(' app/ lib/` is the list to read before adding to it.

`brakeman` is in the `development` group in the `Gemfile` and **there is no `bin/brakeman`**, so it only runs through bundler. `--no-pager` is not decoration: paging is Brakeman's default for terminal output, and a pager waits for input that an agent session never sends. It is skipped automatically when `CI` is set, which is the one case where leaving the flag off happens to work.

`bundler-audit` is in the same group, `require: false`. `check --update` refreshes the local clone of ruby-advisory-db (`~/.local/share/ruby-advisory-db` unless `-D` says otherwise) before scanning, so the result depends on that clone as well as on `Gemfile.lock`, and a machine that has never run it downloads the database first.

**A non-zero exit from `bundler-audit` is not by itself a verdict on the dependency set.** Read what it printed: do not conclude the tool is broken, and do not add an ignore entry to make the run quiet. Exit 1 is also what an operational failure returns — a missing directory, an unknown format, a missing `Gemfile.lock`, a failed database update — so the code alone does not say which happened. A run that found advisories ends with `Vulnerabilities found!` after a list of `Name: … Version: …` entries, and those entries are the advisories to read; a clean run ends with `No vulnerabilities found`; a failure is a single error line and neither of those.

`npm audit --omit=dev` scopes the audit to production dependencies. `--omit` is an npm option rather than a universal one: `.tool-versions` pins `nodejs 20.18.0`, whose npm (10.8.2 here) lists it in `npm audit --help`, so it runs. On an npm too old to know the option the command fails rather than auditing everything, so read the version before trusting a zero exit if the Node pin ever changes.

Two files record decisions instead of hiding them. `config/brakeman.ignore` holds the fingerprints of warnings that were reviewed and accepted, and every entry carries a `note` — an entry without one is indistinguishable from an accidental suppression a year later, so write the reason when you add one. `.bundler-audit.yml` holds one `ignore:` list with one entry, for an advisory withdrawn upstream; an ignore is for an advisory that does not apply or no longer exists, and it goes once the gem is upgraded or the advisory changes. Neither count is worth memorising: `ruby -rjson -e 'puts JSON.parse(File.read("config/brakeman.ignore"))["ignored_warnings"].size'` and `grep -c '^  - ' .bundler-audit.yml` re-derive them.

## End-of-life audit

A version past its support window is a finding with no advisory attached: patches stop arriving, so the next advisory against it never gets one. Brakeman covers part of this — `EOLRails` and `EOLRuby`, both built on `Brakeman::EOLCheck`, warn when the framework or the interpreter is past its support date, and warn again 60 and 30 days before it. Nothing else is covered, so the database and any major gem that publishes a release-support policy need a lookup; a gem without one is judged by its advisories instead. The three that matter here are Ruby, Rails and the database, and one request each answers it:

```bash
for p in ruby rails postgresql; do
  echo "== $p"
  curl -s "https://endoflife.date/api/$p.json" \
    | ruby -rjson -e 'JSON.parse(STDIN.read).first(2).each { |r| puts "#{r["cycle"]} latest=#{r["latest"]} eol=#{r["eol"]}" }'
done
```

All three slugs resolve — `/api/ruby.json`, `/api/rails.json`, `/api/postgresql.json`. Read the versions from the files rather than from this page: Ruby from `.tool-versions`, Rails from `grep -n '^    rails (' Gemfile.lock`, and PostgreSQL from the deployment, because the `pg` gem is only the client. CI provisions the server in `.github/workflows/rspec.yml` and `docker-compose.dev.yml` uses `postgres:latest`, so a development container can be a major version ahead of what CI and production run and is evidence of neither.

## Upgrading for an advisory

- **Move to the minimum version that carries the patch**, not to the newest release. The advisory names its patched versions; take the smallest in the line the application is already on, and say in the commit what the floor is for.
- `bundle update --conservative <gem>` moves that gem and only what it requires, while a plain `bundle update <gem>` can lift unrelated gems with it and turn a one-line security fix into a diff nobody can review. The flag exists in the Bundler resolved here: `bundle update --help | grep conservative`.
- **Never hand-edit `Gemfile.lock`.** Resolve through bundler so the lockfile stays consistent with the graph, then read the result back: `grep -n '^    <gem> (' Gemfile.lock` prints the resolved version.
- **A transitive dependency is pinned by adding an explicit `gem` line to the `Gemfile`**, with a `~>` constraint and a comment saying why the floor exists — the `erb` entry and the comment above it are the shape to copy. A floor carries both parts, for example `gem '<gem>', '~> 1.4', '>= 1.4.3'`: the `~>` keeps the line and the `>=` forces the patched minimum.
- An upgrade that changes what the JavaScript bundles compile to needs them rebuilt and the result committed, because the compiled files under `public/assets/` are committed output: a fixed vendored file that the Gulp build still copies is not fixed in production.

## Configuration-level findings that recur

Each of these is a standing review question, so what matters is Amplify's current state and how to re-derive it.

- **`Sidekiq::Web` is gated, and must stay gated.** `config/routes.rb` mounts it inside `authenticate :user, lambda { |u| u.admin? }`, so an unauthenticated request never reaches the queue UI, and `spec/features/routing/fallback_spec.rb` pins all four cases: anonymous redirects to sign-in, a signed-in non-admin gets the 404 page, and an admin gets the dashboard and the queue table. A change that moves the mount takes the block with it; `grep -n -B3 -A1 'Sidekiq::Web' config/routes.rb` shows what it sits in. Those examples read Sidekiq's queues, so they need Redis.
- **`config.load_defaults` lags the framework.** `config/application.rb` sets `config.load_defaults 8.0` while `Gemfile.lock` resolves Rails 8.1.4, so the application runs 8.1 code under 8.0 defaults. That gap is not a security finding and closing it is not a security fix: raising it switches framework behaviour across the whole application and belongs in its own change with its own full-suite run. Re-derive with `grep -n 'load_defaults' config/application.rb` and `grep -n '^    rails (' Gemfile.lock`.
- **Autoload paths carry no globs.** `config/application.rb` appends two literal directories, `app/lib` and `lib/voicebase`. A glob in that list — `app/*/concerns` — makes every directory it matches autoloadable and eager-loadable, which widens the set of names that resolve instead of naming them. `grep -n 'autoload_paths\|eager_load_paths' config/application.rb` is the whole list.
- **A stored URL rendered into an `href` needs a scheme check.** `app/views/home/_hero_content.html.erb:13` is the implementation to copy: `institution.url` is emitted only when it matches `/\A(https?:\/\/|\/[^\/])/i`, which allows absolute `http`/`https` and single-slash relative links and rejects `javascript:` and protocol-relative `//`. The guard is not on every render site: `app/views/page/collections.html.erb:31` writes `<a href="<%= collection.url %>">`, and `Collection#url` is a string column kept as typed, edited at `app/views/admin/cms/collections/_form.html.erb:33`, so that site is the next one to guard rather than evidence that the rule is already followed. `grep -rn 'href=' app/views` is the inventory of render sites.
- **Secrets never go in docs or instruction files, and never in code.** Name the variable only: `config/application.yml` (Figaro) on the Capistrano hosts, the container task definition in the deployed environments, `.env` locally, with names listed in `.env.example`.

## Verify the fix, not just the scan

A quiet scan proves the advisory no longer matches; it does not prove the application works. In order: re-run the scan that reported the finding and watch the line go; run the full suite, `bundle exec rspec`, with `bundle exec rspec --tag smoke` first for a fast signal (`docs/testing.md` says what each covers); boot the application, because a lockfile can resolve cleanly while an initializer fails or a method a dependency relied on has gone; and exercise the path the upgraded code serves, since the part of a gem Amplify uses is a fraction of what the suite touches. Put the evidence in the pull request — the scan result, the suite's counts, and the boot — rather than asserting that it works.

A public repository has one more constraint on all of this: an advisory that is not yet patched is not described in reproduction detail, in a title, a body, a commit message, a spec name or a comment. Say what was fixed. `SECURITY.md` has the private reporting path for anything that is not a dependency advisory.
