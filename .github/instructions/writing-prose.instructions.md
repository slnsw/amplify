---
applyTo: "**/*.md"
description: "How to write prose in Amplify — one paragraph per line, never wrap a sentence, and the same rule in commit bodies and PR descriptions."
---

# Writing prose

Do not hard-wrap sentences. Write one paragraph per line and let the reader's client do the wrapping.

A newline in the middle of a sentence is not cosmetic. In rendered markdown it collapses to a space at best, and in pull-request descriptions and reviews it shows as a stray line break that makes a careful paragraph read like a poem; in the raw text it makes the source painful to read and to diff, because editing one word reflows every following line and turns a one-word change into a whole-block diff. Wrapping at a fixed column also bakes an assumption about the reader's window width into the file, and the next author's editor disagrees with it.

Wrap only between paragraphs, list items, table rows and code blocks — never between the words of a sentence. A hard-wrapped bullet is the worst case: the continuation line is ambiguous about whether it belongs to the item above it or is a new item, and some renderers decide differently.

Keep the same rule for commit bodies and pull-request descriptions. They are read in terminals, in `git log`, and on the web, so a mid-sentence newline there is a visible defect rather than a style preference, and it is the version other people quote. A commit message body is one paragraph per line; a list in a commit message is one item per line.

The rule applies to everything in this repository written as prose: instruction files, plan documents, issue and PR text, commit bodies and code comments. It does not apply inside fenced code blocks, where the line breaks are content.
