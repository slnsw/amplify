---
description: "Use to keep an agent session cheap without weakening verification — keeping large output out of the transcript, batching probes, verifying proportionally, and one session per work item."
---

# Session efficiency

A long session costs tokens superlinearly: every turn re-sends the accumulated history. These rules are about how much context each step consumes, not about doing less work, and the last section says where they stop.

## Keep large output out of the transcript

- Redirect anything that can be large to a file and read narrow slices of it: `bundle exec rspec spec/features > tmp/rspec.log 2>&1`, then `grep -c 'examples, ' tmp/rspec.log`, `sed -n '/Failures:/,/^Finished/p' tmp/rspec.log`, or a `view_range`. `tmp/` is gitignored; never put scratch output under `app/`, `docs/`, `public/` or `config/`, where it becomes a diff.
- Prefer counts and summaries to raw content: `grep -c` over `grep`, `tail -n 50 log/development.log` over `cat`, a query that returns counts over one whose rows you then read.
- When a tool says its output was truncated or written to a file, do not re-read the file whole. Search it and read the range that matters.
- Fetch each external payload once — a PR body, a review body, a ticket — and reuse what is already in context the next time it is needed. Reading the same PR three times is three round trips for one paragraph.
- A run of the full suite, a `brakeman` scan and a `bundler-audit` scan each print far more than the decision they inform needs. Capture the counts and the failing lines, not the whole transcript.

## Batch, don't drip

- Put independent shell probes in one invocation: `git status --short; git log --oneline -3; grep -n load_defaults config/application.rb`.
- Make independent reads in parallel — several file reads, or several greps, in one turn — rather than one after another.
- Ask one question per search. A grep for six unrelated strings is six searches, and a whole-file read to answer one line costs the whole file.

## Verify proportionally

- While iterating, run the file you changed: `bundle exec rspec spec/models/collection_spec.rb`, or one example with `spec/models/collection_spec.rb:42`. Seconds.
- `bundle exec rspec --tag smoke` is the fast signal that the core journeys still work: five journeys, roughly fifteen seconds, cheap enough to run more than once. It does not cover what you changed.
- The full suite, `bundle exec rspec`, is what has to pass and takes about two to three minutes. Run it at the end of the work, and again after a change that can reach a shared surface. `docs/testing.md` is the authority on the layers and what each one can prove.
- Do not run a suite after a change that cannot affect it — documentation, an instruction file, or a Markdown edit. For a Ruby file whose only change is a comment, `bundle exec rubocop <that file>` is the whole check.
- One green run at the gate is enough. Repeating the full suite "to be sure" is the most common waste in a session.
- **A CI failure still gets one cheap discriminating check before it is called a flake.** RSpec runs in random order here (`config.order = :random` in `spec/spec_helper.rb`) and prints the seed, so reproduce once with `bundle exec rspec --seed <the seed from the CI log>`, or run the named file alone, and only then decide. A failure in a subsystem the branch "never touched" can be a real regression through a shared surface — a route, a middleware, a status row — so "not my area" is not evidence. What not to do is bisect, stash changes, or run the whole suite repeatedly with fresh seeds to chase something one re-run already cleared.

## Session shape

- **One session per work item**: implementation, then review rounds, then verification. Do not carry a long implementation history into a separate planning or verification task, and open a new session for a new work item that shares no state with this one.
- **Plan before coding** for anything non-trivial — this repository requires it, through the `brainstorming` and `writing-plans` skills, with the plan saved to the gitignored `pull_requests/<ticket>_PLAN_<SLUG>.md`. Planning costs a fraction of the debugging it prevents.
- A staging run, `bin/staging-smoke`, costs minutes plus a network and produces evidence about a deployment; it belongs at the end, once, not between edits.

## Review rounds

Review rounds lose value as the findings get smaller, and the loop here uses Important and Minor. Work every Important finding regardless of the verdict word on the review, batch the Minor and the wording findings into a single follow-up, and stop opening new rounds once what is left is wording or a point already settled in `copilot-review-false-positives.instructions.md`. The procedure itself is in `copilot-review-threads.instructions.md`.

## When this conflicts with correctness

Never skip a verification the change actually needs. These rules cut duplicate and unbounded work, not required gates: if a targeted spec genuinely cannot cover the change, run the broader suite and say why. Before claiming a change is done the order is the focused spec, then `bundle exec rspec --tag smoke`, then the full `bundle exec rspec`, with the counts reported as they came out.
