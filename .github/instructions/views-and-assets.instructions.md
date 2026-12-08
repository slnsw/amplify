---
applyTo: "app/views/**/*,app/assets/**/*,gulp/**/*,gulpfile.js,app/helpers/**/*,spec/support/page_objects/**/*,spec/features/**/*"
description: "Views, decorators and the Gulp asset pipeline in Amplify — Bootstrap 4.3, committed bundles, Summernote's AutoSync, and why a CSS selector must never be built from user text."
---

# Views and assets

`docs/architecture.md` is the map — which screens are server-rendered ERB, and how the Backbone editor is wired to its JSON endpoints. This file carries the rules that have cost time.

## There are two asset pipelines, not one

Sprockets compiles `app/assets/stylesheets` and `app/assets/javascripts`; the layouts pull them in with `stylesheet_link_tag` and `javascript_include_tag`, and `app/assets/javascripts/application.js` and `app/assets/javascripts/admin_base.js` are manifests listing what each bundle contains. Gulp compiles three entry points into `public/assets/js/*-[hash].js` — `gulp/js/default.js`, the public Backbone app that mounts the transcript editor, `gulp/js/admin.js`, the CMS Backbone app, and `gulp/templates/**/*.ejs` concatenated into `templates.js`.

`gulp/scss/` is not compiled by anything. `gulp/config.js` declares a `sass` block, but `gulpfile.js` registers no sass task, `package.json` has no gulp-sass, and no stylesheet imports from `gulp/scss` — editing a file there changes nothing that is served. Stylesheet changes belong in `app/assets/stylesheets`, which Sprockets compiles.

## Bootstrap is 4.3.1

`Gemfile` pins `gem 'bootstrap', '~> 4.3.1'`, and the comment above it is the TODO to move to 5.x. `app/assets/stylesheets/application.css.scss` and `admin_base.scss` each `@import "bootstrap"`, and both JavaScript manifests require it — `app/assets/javascripts/application.js` and `app/assets/javascripts/admin_base.js`. So the markup and JavaScript API available are 4.3's: `data-toggle` and `data-target` rather than `data-bs-*`, and the 4.x spacing, flex and display utilities. A class name the two majors share — `d-flex`, `mt-3`, `col-md-6` — resolves against 4.3.1 and does what 4.3 says it does. Only a 5-only name or attribute does nothing, because nothing compiled here defines that class or binds that attribute: `data-bs-*`, `d-grid`, `gap-*` and `ms-*` are the ones to watch.

## The bundles are committed

`public/assets/js` holds the tracked bundles — the ones this file knows about are `admin-<hash>.js` with its `.min.js`, `default-<hash>.js` with its `.min.js`, and `templates-<hash>.js`. They are build output living in git. That list is a snapshot rather than the whole directory, so run `git ls-files public/assets` before relying on it. Changing anything under `gulp/` requires `npx gulp js` and a commit of the rebuilt bundles: a deploy runs `assets:precompile` for Sprockets and does not run Gulp (`docs/architecture.md`), so a source-only change ships nothing.

Views resolve a bundle through `ApplicationHelper#gulp_asset` (`app/helpers/application_helper.rb`), which globs `public/assets/js/<name>*<suffix>.js` and returns the shortest match, so a hashed filename is never written by hand. `gulp_asset_plain` caches that answer for twelve hours, and `npx gulp js` ends with `clear-cache` because of it: `js-cleanup` deletes the old hashed files, so a rebuild without the cache clear goes on serving a path that no longer exists until the entry expires.

`npx gulp js` also runs `js-deps`, which copies jQuery and j-toker out of `node_modules` into `gulp/js/vendor`. `js.cookie.js` is deliberately *not* copied — the vendored copy is patched for a prototype-pollution advisory, and `gulpfile.js` says so at the task. The hash is applied after `//=include` expansion for the same class of reason: hashing the entry point first digests only the include directives, so patching a vendored file would leave the served URL unchanged and keep the old copy in caches.

New Gulp bundles are served through `gulp_asset`; a Sprockets file is served with `javascript_include_tag` on its manifest name. Two shapes here do the opposite and neither is precedent. `app/views/layouts/cms.html.erb` hardcodes `<script src="/assets/js/templates.js">` and `<script src="/assets/js/admin.js">`, and neither unhashed file is in `public/assets/js`; do not copy that shape. `app/views/transcripts/show.html.erb:15,40` writes per-project paths by hand — `stylesheet_link_tag "/#{project_key}/assets/css/styles.css"` and `javascript_include_tag "/#{project_key}/assets/js/custom.js"` — which resolves to whatever the project content under `project/<project-id>/` ships rather than to a compiled bundle; do not copy that shape for a bundle this repository builds.

## Presentation logic goes in a decorator

`app/decorators/` holds the Draper decorators and views call `.decorate` on the record — for example in `app/views/home/_transcript_list.html.erb`, `app/views/search/_transcript_list.html.erb`, `app/views/admin/cms/_collection_list.html.erb` and `app/views/admin/stats/_flags_table.html.erb`. Presentation logic belongs in the decorator, not in the view and not in the model; `docs/architecture.md` states it in one line.

Most decorators inherit from `ApplicationDecorator`, but two do not: `app/decorators/transcript_decorator.rb` and `app/decorators/transcript_line_decorator.rb` inherit from `Draper::Decorator` directly, and those two wrap the product's central records. A method added to `ApplicationDecorator` is therefore a `NoMethodError` in the transcript views. A method needed by more than one decorator has to go where every decorator that needs it can see it — a concern included by both bases, or `ApplicationDecorator` once those two are reparented to it.

The helper modules still carry presentation code and are not precedent: `app/helpers/application_helper.rb` has `current_user_edits`, `time_display`, `page_title`, `display_time`, `footer_link`, `conditional_separator`, `display_separator?`, `presence_of` and `future_element`, `app/helpers/admin_helper.rb` has `publish_icon` and `order_transcripts_asc`, and `app/helpers/dashboard_helper.rb` has `edited_info`, `group_edits_by_transcripts`, `time_in_seconds` and `edits_min_display`. None of those counts as the complete set — read the helper module before adding a method, because it may already be there. A new presentation method goes in the decorator for the record, and one needed by more than one decorator goes where the paragraph above puts it.

## Summernote copies HTML, not text

`app/assets/javascripts/editor.js` initialises every `[data-provider="summernote"]` element, and Summernote's AutoSync plugin replaces the textarea with a contenteditable and copies the editor's HTML back into the textarea on `summernote.change`. Two consequences: type into `.note-editable` rather than `fill_in` the hidden textarea, which the next change event overwrites before the form posts; and do not compare the stored value with what was typed without parsing it, because `&`, `<` and `>` arrive escaped as `&amp;` and `&lt;`, and a line break arrives as `</p><p>` or `<br>`.

`AdminRichText` (`spec/support/page_objects/admin/rich_text.rb`) is the shape to copy. `stored_text` parses the textarea value with `Nokogiri::HTML.fragment`, joins its text nodes with a space and collapses whitespace, which is what a line break between blocks reads as; `plain_text` collapses whitespace on the typed value only, because that one is text rather than markup; and `wait_for_note_sync` polls inside `synchronize`, because the change events trail the last keystroke. It does not use `CGI.unescapeHTML`, and an unescape or a regex is the wrong tool here: unescaping leaves the markup in place, so a typed `&lt;p&gt;` and a real paragraph become indistinguishable, and a pattern match mangles the one into the other.

## A zero-argument IIFE has its own `arguments`

`gulp/js/utilities.js` defines the `UTIL` namespace inside `(function () { … })()`, and `gulp/js/analytics.js` opens the same way, while the jQuery plugins alongside them take `$` as a parameter. Inside a zero-argument IIFE, `arguments` is that IIFE's own empty argument list and not the enclosing function's, so a lookup that reads `arguments[0]` there gets `undefined` however the outer function was called — pass the value in as a named parameter instead. `node -e '(function (outer) { (function () { console.log(arguments[0]) })() })("x")'` prints `undefined`, which is the proof; `grep -rn '^(function' gulp/js --include=*.js` is the inventory, and nothing under `gulp/js/vendor/` is precedent.

## Never build a CSS selector from user text

A collection title can hold a quote, a backslash or a CSS metacharacter, and interpolating it into `input[value='…']` ends the string early or matches another box. Compare `value` in a loop instead, and raise with the text in the message when nothing matches. `InstitutionPage#filter_by_collection` (`spec/support/page_objects/institution_page.rb`) runs `querySelectorAll` inside `execute_script`, compares each `boxes[i].value` against the argument passed to the script, and raises `Capybara::ElementNotFound` naming the title.

## An element renders on a 404, and `loading="lazy"` defers its request

An `<img>` or a CSS background is present whether or not the file arrives, so page content proves nothing about the image. `loading="lazy"` makes it worse rather than better: the request starts after the element renders, so finding the element says even less. Assert the browser's resource log for that exact URL — `spec/features/public/home_spec.rb#loaded_image_status` polls `performance.getEntriesByType('resource')` for an entry whose `name` equals the resolved absolute `src`, which both waits for the request and refuses to match on a path fragment that any other image would satisfy. A read of the element itself passes on a 404; the spec says so above the example.

The `loading="lazy"` images this file knows about are the homepage thumbnails in `app/views/home/_transcript_list.html.erb` and `app/views/home/_transcript_preview.html.erb`. Grep `loading="lazy"` across `app/views` rather than assuming that set is complete, and apply the same resource-log assertion to any you find.

## A transform that runs on ready does not cover what is appended later

`window.legacyThumbnails` (`app/assets/javascripts/application.js`) rewrites each `img.transcript_item__image` into a background-image div carrying `object-fit-compat`, because a browser without `object-fit` stretches the image. It ran once on `$(document).ready`, so every row "Load more" appended kept its `<img>` and rendered stretched in those browsers: the first page was right and the appended pages were wrong, which is the difference a suite that only ever loads the first page cannot see. `app/views/home/_append.js.erb` re-runs it after the append.

Anything that transforms the DOM at ready time needs the same treatment wherever content can arrive later. `spec/features/public/home_spec.rb` pins this one by overriding `Modernizr.testProp` to report no `object-fit` and then asserting the appended row carries `object-fit-compat`; overriding the feature test is also how any other legacy-browser branch becomes testable in a current browser.
