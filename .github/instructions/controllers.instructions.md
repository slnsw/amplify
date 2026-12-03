---
applyTo: "app/controllers/**/*.rb"
description: "Controller conventions for Amplify — Pundit authorize before every mutation, the admin and api namespaces, the catch-all institution route that turns unknown paths into 404s, and where caching belongs."
---

# Controller conventions

## Authorization

`AdminController` includes Pundit, and its children call `authorize` before any mutation — on the record (`authorize @theme`) for a member action, on the class (`authorize Theme`) for a collection action. An action that mutates without an `authorize` call is a review finding, not a style preference.

Policies live in `app/policies/`, with `ApplicationPolicy` as the base for the rest.

## Namespaces

- `app/controllers/admin/` — staff screens, routed under `namespace :admin`.
- `app/controllers/api/` — machine endpoints such as `Api::CspReportsController`, routed under `namespace :api`.

## Routing traps

- **The catch-all makes unknown paths look like institution slugs.** `match '/*path' => "institutions#index"` sends every unmatched GET there, and `InstitutionsController#load_institution` resolves the segment with `Institution.friendly.find`, which raises `ActiveRecord::RecordNotFound`. An unknown path must therefore answer 404 and not 500, so keep that lookup raising `ActiveRecord::RecordNotFound` rather than rescuing it.
- **`get "health" => "rails/health#show"` deliberately skips `ApplicationController`.** It is the ALB target-group check: the built-in controller touches no database and runs none of this application's filters. Do not add behaviour here expecting application callbacks to fire.
- **The CSP report endpoint is a POST and must stay unauthenticated.** `post "/csp-violation-report-endpoint"` routes to `Api::CspReportsController`, which inherits `ActionController::Base` rather than `ApplicationController`, so the authentication and layout filters never apply. A browser posts these reports without credentials, so wrapping it in an authenticated controller would silently drop them.

## Caching

Clear a cache from `after_commit`, never from `after_save` — the reasoning and the rest of the rules are in `caching.instructions.md`.
