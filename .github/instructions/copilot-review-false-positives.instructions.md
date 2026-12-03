---
description: "Settled Copilot review findings in Amplify that are not defects, each with the reason and the spec that pins it. Read before acting on any review finding so a settled point is not re-argued."
---

# Copilot review false positives

An entry here is a record of a finding this repository has actually produced: the pattern as a review words it, why it is not a defect, and the guard — the file, schema line or spec — that settles it. Entries are added only after a round has proved the point against Amplify's current code. Nothing is copied from another repository, because an entry nobody has reproduced is worse than no entry: it closes a question that was never actually asked of this codebase.

Cite the guard in the reply rather than defending the code with prose. A spec that passes **before** any fix is the tell — check the red/green state first, and treat a red guard-rail spec as proof the entry is stale, not as an argument to re-open.

Where an entry gives a command, run it. The counts below drift as the code is cleaned up, and the command is the truth rather than this file.

## Settled

### "`bundle exec rubocop` reports offences in `app/controllers` and `spec/support`."

**Why it is not a defect:** this repository carries pre-existing offences in those paths and in `spec/spec_helper.rb`. They are on `develop` already, so a finding that reports them has found the baseline, not the change. Measured on this branch: 275 offences across 90 files for the three paths together, of which `app/controllers/admin/cms_controller.rb` alone holds 9.

**Guard:** run the same file at the base commit and compare. `rubocop --stdin` reads a committed version without a worktree, so this works for any path:

```bash
bundle exec rubocop app/controllers spec/support spec/spec_helper.rb --format simple | tail -1
git show origin/develop:app/controllers/admin/cms_controller.rb \
  | bundle exec rubocop --stdin app/controllers/admin/cms_controller.rb --format simple | tail -1
```

The second command reports 9 for that file, the number the working copy also produces, so the offences are the baseline. Only a count that rises is a new offence, and only then is it worth a code change; a change that adds none is correctly described as adding none, not as leaving the tree clean.

### "`spec/staging` boots Rails."

**Why it is not a defect:** `.rspec` requires `rails_helper` for every spec file, so a run that drives a remote host still boots the application and needs a local `amplify_test` database. The alternative — special-casing a directory inside `.rspec` — changes how every other spec loads, in exchange for saving one boot on a handful of examples.

**Guard:** `.rspec` itself, plus the note in `docs/testing.md` that the boot is deliberate. Re-derive with `grep -n rails_helper .rspec`; it prints the `--require rails_helper` line that applies to every file.

### "`transcripts.transcript_status_id` defaults to `1`."

**Why it is not a defect:** it is a schema default — `default: 1, null: false` — so the column is non-null with a sentinel rather than optional. The defect, when there is one, is a spec or a code path that *relies* on the default: on a freshly created CI database the row holding id `1` is whichever status row that run created first, which makes the example depend on ordering. Fix the caller by giving the record an explicit status; do not change the column.

**Guard:** `db/schema.rb`, the `transcripts` table. Re-derive with `grep -n transcript_status_id db/schema.rb`.

### "Jobs rescue `StandardError` broadly."

**Why it is not a defect:** the breadth is deliberate. `Azure::SpeechToTextService` fails through `raise <string>`, and Ruby turns a string argument into `RuntimeError` — check it with `ruby -e 'begin; raise "boom"; rescue => e; puts e.class; end'`, which prints `RuntimeError`. `Azure::SpeechToTextJob` rescues `ActiveRecord::RecordNotFound` first and re-raises it, then rescues `StandardError` to mark the transcript `:failed`, record `process_message` and notify Bugsnag. Rescuing `Exception` would swallow `SignalException` and `NoMemoryError`; narrowing to `RuntimeError` would let the download failures escape, because `download_via_open_uri` re-raises the `OpenURI` error after cleaning up, and that leaves the transcript `:started` with nothing recording why.

**Guard:** the rescue ordering in `app/jobs/azure/speech_to_text_job.rb`, the two `raise <string>` sites in `app/services/azure/speech_to_text_service.rb`, and `spec/jobs/azure/speech_to_text_job_spec.rb` — the "when there is error" example asserts the transcript ends `failed` with the service's message, and "when the transcript record has been deleted before the job runs" asserts `ActiveRecord::RecordNotFound` propagates instead of a `NoMethodError`.

```bash
grep -n "rescue\|raise" app/jobs/azure/speech_to_text_job.rb app/services/azure/speech_to_text_service.rb
```

### "`Pathname.new('/tmp')` instead of a `'/tmp/'` string prefix."

**Why it is not a defect:** macOS symlinks `/tmp` to `/private/tmp`, so `realpath` of a legitimate temp file begins with `/private/tmp/` and a check against the literal prefix `'/tmp/'` would reject every valid path. Resolving `Pathname.new('/tmp').realpath` and comparing against that compares like with like.

**Guard:** the wav-path check in `app/jobs/azure/speech_to_text_job.rb`, and the path-traversal example in `spec/jobs/azure/speech_to_text_job_spec.rb`, which stubs `realpath` by receiver so the safe base resolves normally while the wav path resolves to `/etc/passwd`, then asserts `File.open` is never called with it and the transcript is marked failed.

```bash
grep -n "realpath" app/jobs/azure/speech_to_text_job.rb spec/jobs/azure/speech_to_text_job_spec.rb
```

This register grows from real rounds, so an unexplained entry — or one whose guard no longer exists — should be verified against the current code and deleted if the code has moved, rather than trusted because it is written down here.
