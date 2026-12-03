---
applyTo: "app/jobs/**/*.rb,spec/jobs/**/*.rb"
description: "Sidekiq job conventions for Amplify — the Azure speech-to-text pipeline, rescue ordering, and the /tmp realpath trap on macOS."
---

# Jobs

## The Azure speech-to-text pipeline

`Azure::SpeechToTextJob` in `app/jobs/azure/` is where the pipeline lives. `Transcript#process_speech_to_text_for_audio_file` is an `after_save` that enqueues it with `perform_later(id)` when the audio changed and `transcript_type` is `azure`, and from there the job downloads the source audio with OpenURI into a `Tempfile`, marks the transcript `:started` with `update_columns`, runs `Azure::SpeechToTextService#recognize` (ffmpeg to wav, then `node speech-to-text.js`), writes the recognized lines into `transcript_lines` inside a transaction, and finishes with `:completed` or, on failure, `:failed` plus `process_message` and a Bugsnag notification.

Two guards decide whether anything in that sequence happens. `perform` returns immediately when `transcript.process_started?` is already true, and the line-writing transaction is wrapped in `if transcript.transcript_lines.count == 0`. Re-enqueuing the job to refresh the lines therefore does not refresh them: the audio is downloaded and uploaded again, the transcript finishes `:completed`, and the existing lines are left as they were.

The rest — `RecalculateTranscriptsJob`, `SitemapJob`, `DailyAnalyticsJob`, `DeleteInstitutionJob`, `VoiceBaseUploadJob` — are single-purpose and queue on `:default`.

## Rescue `ActiveRecord::RecordNotFound` before `StandardError`

Rescue `ActiveRecord::RecordNotFound` first and re-raise it. If the record is deleted before a retry, `find` raises and leaves `transcript` nil, so a bare `rescue StandardError` would then raise `NoMethodError` on `transcript.update_columns` — replacing the real reason with a confusing one and defeating the retry. `Azure::SpeechToTextJob#perform` has the two rescues in that order, the first one bare so the exception propagates unchanged.

## Raise `RuntimeError`, never bare `Exception`

`Azure::SpeechToTextService` raises `RuntimeError`, in practice by raising a string — `raise stderr.to_s` when ffmpeg fails, `raise error_message` when the node script fails. Jobs rescue `StandardError`, which catches that, and which is why they must not widen the rescue to `Exception`: `SignalException` and `NoMemoryError` inherit from `Exception` but not from `StandardError`, and swallowing either leaves the process unable to shut down or report.

## Validate temp paths with `realpath`

Validate any path you are about to open with `Pathname.new('/tmp').realpath`, not a literal `'/tmp/'` prefix test, because macOS symlinks `/tmp` to `/private/tmp`, so a literal prefix rejects every valid path there while passing on a Linux host. `Azure::SpeechToTextJob` resolves both sides: `Pathname.new(speech_to_text.wav_file_path).realpath` compared against `Pathname.new('/tmp').realpath.to_s`.

Stubbing `realpath` in a job spec has the same cause and its own trap: `allow_any_instance_of(Pathname).to receive(:realpath).and_return(…)` intercepts `Rails.root` and every other `Pathname` in the example. Use `and_wrap_original` and switch on `original.receiver.to_s` so only the paths under test are intercepted.

## Sidekiq in tests

`config.active_job.queue_adapter` is `:sidekiq`. Jobs run inline only for examples tagged `sidekiq: true`, which `spec/support/sidekiqs.rb` wraps in `Sidekiq::Testing.inline!`; an untagged example does not execute the job, so a spec asserting on a job's effects needs the tag.
