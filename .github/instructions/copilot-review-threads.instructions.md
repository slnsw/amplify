---
description: "Use when processing unresolved Copilot review threads on a pull request — fetch, validate against the reviewed commit, fix, reply, resolve, and sync the PR description. Also covers the suppressed comments Copilot hides in the review body."
---

# Copilot review threads

This is the procedure for one review round on a pull request in `slnsw/amplify`. It applies whenever the task is to work through review findings — "next review round on PR 185", "address the Copilot threads", "work through the review comments", or a pasted thread.

A minimal prompt is enough. Nothing here has to be asked for: the thread fetch **and** the review-body fetch, the commit check, reply-then-resolve, the PR-description sync and the final report are the round. A round that skipped one of them has not finished.

Run one round per session. Everything the round needs is on disk, and a fresh session keeps the context that would otherwise be re-sent on every turn small.

## Read first

1. `copilot-review-false-positives.instructions.md` — the findings this repository has already settled. Read it before acting on anything, so a settled point is answered with evidence instead of re-argued.
2. `pull_requests/<ticket>_PULL_REQUEST.md` — the living PR description: what earlier rounds changed and what is still open. The real names look like `pull_requests/146251_PULL_REQUEST.md`, and plans are `pull_requests/<ticket>_PLAN_<SLUG>.md`. `pull_requests/` is gitignored, so the local file is the source of truth and is what gets published to GitHub at the end of the round.
3. The topic file for the area the thread touches, such as `controllers`, `ruby-rails-conventions`, `testing`, `migrations`, `jobs`, `caching`, `bugsnag`, `views-and-assets`, `deploy-and-staging` or `writing-prose`. That list is an illustration, not an inventory: `ls .github/instructions/` is the inventory, and a sentence here goes stale the moment a file is added.

Do not re-derive what those files already state.

## Fetch the unresolved threads

`gh` plus Ruby. This repository is not Ruby-only — `package.json` and the `gulp/` pipeline are here too — but it has no Python: `.tool-versions` names Ruby and Node only, so `python3 --version` exits 126 with `No version is set for command python3`. Parse JSON with `ruby -e`, and do not reach for `python3`.

```bash
gh api graphql -f query='
{
  repository(owner: "slnsw", name: "amplify") {
    pullRequest(number: NUMBER) {
      reviewThreads(first: 100) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id
          isResolved
          isOutdated
          comments(first: 10) {
            nodes { author { login } body path line originalLine }
          }
        }
      }
    }
  }
}' | ruby -e '
require "json"
data = JSON.parse(STDIN.read)

if (errors = data["errors"])
  warn "GraphQL errors — nothing was checked:"
  errors.each { |e| warn "  #{e["message"]}" }
  exit 1
end

threads = data.dig("data", "repository", "pullRequest", "reviewThreads")
abort "Unexpected response shape: #{data.inspect[0, 300]}" unless threads

page = threads["pageInfo"] || {}
if page["hasNextPage"]
  abort "More than 100 review threads — page through with after: \"#{page["endCursor"]}\" and append the results."
end

nodes = threads["nodes"]
open  = nodes.reject { |t| t["isResolved"] }
puts "threads=#{nodes.length} unresolved=#{open.length}"
open.each do |t|
  c = t["comments"]["nodes"].first
  puts
  puts "ID: #{t["id"]} | outdated=#{t["isOutdated"]}"
  puts "File: #{c["path"]}:#{c["line"] || c["originalLine"]}"
  puts "Author: #{c["author"]["login"]}"
  puts "Body: #{c["body"].to_s[0, 600]}"
end
'
```

`line` is `null` on an outdated thread, which is why `originalLine` is fetched as well — an outdated thread still needs an answer. A thread with more than ten comments is truncated by `comments(first: 10)`; raise it if a body is cut off mid-sentence.

The script stops non-zero on a GraphQL `errors` array and on `pageInfo.hasNextPage`, so `threads=0 unresolved=0` can only mean a sweep that ran and found nothing. Without those two guards it also means a query that failed: a nonexistent pull request number yields `{"data":{"repository":{"pullRequest":null}},"errors":[…]}` on stdout with exit 1, and the `|| []` in the obvious version of this script turns that into a clean-looking zero.

## Then read the review bodies

This is the fetch most often missed. Copilot does not only post threads: some findings live inside the review body rather than in a thread, and `reviewThreads` never contains them. A thread-only sweep therefore reports "0 unresolved" while real findings sit unread, and a review carrying such findings and no threads at all is not a contradiction.

The shape of those findings has not been observed in this repository: no review body here was seen to carry a heading of that form, and every review checked so far reported a count of zero — a number re-derived below rather than trusted. The regex is therefore a guess at how the findings are introduced rather than a fact about this repository. The first round that meets a non-zero count should read the body, correct the regex if the heading differs, and record the shape here.

Run both fetches every round. This one prints the commit each review ran against and its suppressed count, which is the number to act on:

```bash
gh api repos/slnsw/amplify/pulls/NUMBER/reviews --paginate | ruby -e '
require "json"
JSON.parse(STDIN.read).each do |r|
  body = r["body"].to_s
  puts "id=#{r["id"]} commit=#{r["commit_id"].to_s[0, 7]} suppressed=#{body[/Suppressed comments \((\d+)\)/, 1] || 0}"
end'
```

Then read the body of each review whose count is above zero:

```bash
gh api repos/slnsw/amplify/pulls/NUMBER/reviews/REVIEW_ID --jq .body | sed -n '/Suppressed comments/,$p'
```

Report that count in the final output even when it is zero — that is how the reader knows the second fetch happened. Every review on the most recent pull requests checked when this file was written (PRs 178–185) reported 0, which is a reason to keep a one-command check rather than a reason to skip it; re-derive with the command above rather than trusting this sentence.

A finding inside the review body has no thread to reply to. Assess it exactly like a thread, fix the valid ones, and answer all of them in a single PR comment — `gh pr comment NUMBER -R slnsw/amplify --body-file pull_requests/<ticket>_REVIEW_ROUND_<N>.md` — quoting each finding and stating the action. That comment is the auditable equivalent of reply-and-resolve.

## Validate before writing any code

### Which commit did the review run against?

`commit_id` from the reviews call is the commit Copilot reviewed, and Copilot reviews the **pushed** commit. If `HEAD` or the working tree already contains the fix, the finding is a duplicate: verify it against the current code, reply that it is already fixed, name the commit, and change nothing. A whole round can be duplicates this way.

Suppressed comments can also duplicate a thread answered in an earlier round, because both are computed from the same snapshot. Before touching code, check the PR's resolved threads for the same file and line; if it matches, answer with the thread id and the commit that fixed it.

### Categorise

- **Valid** — accurate, not yet fixed, not previously discussed.
- **Duplicate** — already fixed or already answered. Cite the thread id or the commit.
- **Invalid** — factually wrong, or contradicted by the code. Name the file and line that contradicts it, and cite the guard-rail spec if the register has one.
- **Oscillation** — the review asks to reverse a change it previously asked for. Settle it with a reply and a short code comment recording the decision; do not flip the code again.
- **Documentation drift** — the finding quotes one of this repository's own instruction files or code comments. The doc is usually the thing that is wrong: narrow the claim to the case it actually covers. Fix **every** copy — grep the repository for the sentence's distinctive phrase, because the same claim tends to exist in an instruction file and a code comment, sometimes in `docs/` too. Fixing only the copy the reviewer quoted guarantees another round.
- **Incomplete earlier fix** — the finding targets something already fixed but names a different scenario. Write the spec that reproduces that exact scenario and watch it fail before replying; restating the earlier fix is how a finding comes back a third time.

### Anti-loop checks

```bash
# The commit each review ran against, newest last
gh api repos/slnsw/amplify/pulls/NUMBER/reviews --paginate \
  --jq '.[] | "\(.id) \(.submitted_at) \(.commit_id[0:7])"'

# Fixes that exist locally but are not pushed — the usual cause of a stale review
git log --oneline origin/$(git branch --show-current)..HEAD

# A fix already sitting in the working tree
git diff HEAD -- path/to/file.rb

# Has this line been changed back and forth?
git log --oneline -6 -- path/to/file.rb
```

If the history shows the same line changed in both directions, it is an oscillation: settle it, do not change it again.

## Act on each category

- **Valid** — the minimal fix, using patterns already in the repository. Do not refactor beyond the thread.
- **Duplicate or invalid** — a concise inline reply with the evidence. No code change.
- **Oscillation** — pick the objectively correct option, add a brief comment saying why it is settled, reply, resolve.
- **Documentation drift** — correct every copy of the claim. Comment-only edits are safe and are the fix.
- **Incomplete earlier fix** — reproduce the named scenario in a failing spec first, then fix it. A fix that depends on ordering or timing should be replaced with one that has no interleavings to get wrong.

## Tests and lint

```bash
bundle exec rspec spec/path/to/file_spec.rb --format progress
bundle exec rubocop path/to/file.rb spec/path/to/file_spec.rb
```

Run the whole suite only when the touched code is shared. RuboCop in this repository has pre-existing offences in `app/controllers` and `spec/support`; compare against the base commit before reporting that a change added none, and settle the point from `copilot-review-false-positives.instructions.md` rather than re-arguing it.

## Reply, then resolve

Always in that order. A resolved thread with no reply gives the reader nothing to audit, and a reply added to an already-resolved thread is easy to miss.

```bash
THREAD_ID='gid://...'
REPLY='Fixed in abc1234 — the guard now checks the resolved path.'

gh api graphql \
  -f query='mutation($thread: ID!, $body: String!) {
    addPullRequestReviewThreadReply(input: { pullRequestReviewThreadId: $thread, body: $body }) {
      comment { id }
    }
  }' \
  -f thread="$THREAD_ID" \
  -f body="$REPLY"
```

For a reply containing apostrophes, double quotes or backticks, keep it in a file and pass the contents — `-f body="$(cat pull_requests/<ticket>_REVIEW_REPLY.md)"` — so the shell does not mangle it.

```bash
gh api graphql \
  -f query='mutation($thread: ID!) {
    resolveReviewThread(input: { threadId: $thread }) { thread { isResolved } }
  }' \
  -f thread="$THREAD_ID" \
  | ruby -e 'require "json"; puts JSON.parse(STDIN.read).dig("data", "resolveReviewThread", "thread", "isResolved")'
```

Bulk, one thread at a time so a single failure does not hide the rest:

```bash
for id in ID1 ID2 ID3; do
  gh api graphql \
    -f query='mutation($thread: ID!) { resolveReviewThread(input: { threadId: $thread }) { thread { isResolved } } }' \
    -f thread="$id" \
    | ruby -e 'require "json"; puts "#{ARGV[0]} => #{JSON.parse(STDIN.read).dig("data", "resolveReviewThread", "thread", "isResolved")}"' "$id"
done
```

## Update the PR description

The local file is `pull_requests/<ticket>_PULL_REQUEST.md`. Add or amend the bullets for what this round changed, then publish it with `gh pr edit -R slnsw/amplify`. Publishing the description is not a commit and not a push; both of those stay forbidden.

```bash
gh pr edit NUMBER -R slnsw/amplify --body-file pull_requests/<ticket>_PULL_REQUEST.md
```

Do this even for a spec-only round. A description that lags the diff is what makes the next review raise points about code it cannot see.

## Constraints

- `gh` for every GitHub operation. Do not use the GitKraken MCP tools.
- Pin the repository on every `gh` invocation — `-R slnsw/amplify` on `gh pr …`, and the full `repos/slnsw/amplify/…` path or the `owner`/`name` arguments on `gh api`. This checkout's `gh` resolves its default repository to a fork rather than `slnsw/amplify`: `gh repo view --json nameWithOwner` reports the fork, and `gh pr view 185` fails with `Could not resolve to a PullRequest` where `gh pr view 185 -R slnsw/amplify` succeeds. An unpinned command therefore either fails or — on a number that exists in both — writes review text into a different public repository.
- Do not commit and do not push. Stage explicit paths only — never `git add -A` and never `git add .`; `pull_requests/`, `.superpowers/` and `coverage/` are gitignored because they hold local drafts and agent workspaces.
- Work on the files the threads reference, plus the other copies of a drifted claim. Nothing else.
- This repository is public. Never put client names, credentials, internal hostnames or another repository's details into a reply, and never publish reproduction steps or an impact assessment for an **unfixed** vulnerability — see `SECURITY.md`.
- A finding that proves to be a false positive belongs in `copilot-review-false-positives.instructions.md` in the same round, with its guard. A fact that matters only to this PR belongs in the PR description.

## Final output

Every round ends with this block, and the suppressed line is always present:

```
Thread results: <thread id> | valid / duplicate / invalid / oscillation / documentation drift / incomplete earlier fix | action taken
Suppressed comments: <N> assessed → <file:line> | verdict | action    (or "none in the newest review" / "0 in every review")
Files changed: <list>
Checks: bundle exec rspec <file> → N examples, 0 failures | bundle exec rubocop <files> → N offence(s), M pre-existing
Staged files: <list>, plus the output of git status --short
PR description: updated (local + GitHub) | not needed because ...
```
