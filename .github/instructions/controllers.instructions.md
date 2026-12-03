---
applyTo: "app/controllers/**/*.rb"
description: "Controller conventions for Amplify — Pundit authorize before every mutation, the admin and api namespaces, the catch-all institution route that turns unknown paths into 404s, and where caching belongs."
---

# Controller conventions

## Authorization

`AdminController` includes Pundit, and every action that changes data must call `authorize` before it does so — on the record (`authorize @theme`) for a member action, on the class (`authorize Theme`) for a collection action. Do not infer from a neighbouring action that the call is already there: `Admin::TranscriptionConventionsController` mutates in `create`, `update` and `destroy` with none, `Admin::ProfilesController` mutates in `update` and `update_transcribing_role` with none, and `Admin::Cms::TranscriptsController` authorizes in `destroy` only. A mutation without an `authorize` call is a review finding, not a style preference.

Policies live in `app/policies/`. `ApplicationPolicy` is the base for all but one: every policy inherits it except `StatsPolicy`, which is declared as `Struct.new(:user, :stats)`.

## Namespaces

- `app/controllers/admin/` — staff screens, routed under `namespace :admin`.
- `app/controllers/api/` — machine endpoints. `Api::Institutions::GuidsController` is routed under `namespace :api`; `Api::CspReportsController` lives in the same directory but is deliberately routed at the top level, for the reason in Routing traps.

## Routing traps

- **The catch-all makes unknown paths look like institution slugs.** `match '/*path' => "institutions#index"` sends every unmatched GET there, and `InstitutionsController#load_institution` resolves the segment with `Institution.friendly.find`, which raises `ActiveRecord::RecordNotFound`. An unknown path must therefore answer 404 and not 500, so keep that lookup raising `ActiveRecord::RecordNotFound` rather than rescuing it.
- **`get "health" => "rails/health#show"` deliberately skips `ApplicationController`.** It is the ALB target-group check: the built-in controller touches no database and runs none of this application's filters. Do not add behaviour here expecting application callbacks to fire.
- **The CSP report endpoint is a POST and must stay unauthenticated.** `post "/csp-violation-report-endpoint"` routes to `Api::CspReportsController`, which inherits `ActionController::Base` rather than `ApplicationController` and declares `skip_before_action :verify_authenticity_token`. Both are load-bearing, and they cover different things: the inheritance keeps the authentication include and the seven `before_action` hooks on `ApplicationController` — several of which touch the session and the database — out of a request path that browsers hit on every violation, while inheriting `ActionController::Base` does nothing about CSRF, which is a default of that class, so the `skip_before_action` line is the only thing turning verification off. A browser posts these reports with neither credentials nor a token, so a change that authenticates the endpoint or reinstates the CSRF check drops every report silently.

## Caching

Clear a cache from `after_commit`, never from `after_save` — the reasoning and the rest of the rules are in `caching.instructions.md`.
