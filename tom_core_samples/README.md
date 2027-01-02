# Tom Core Samples — one app, taught across the whole layer

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These sample projects are BSD-3-Clause licensed and internal (`publish_to: none`).

`tom_core_samples` is the **code companion to the Tom Core articles**. Instead of
a scattering of unrelated snippets, every sample here contributes to **one
running application — a todo-management system** — so the same domain model
flows from the server, through the client, into the showcases. Read an article,
open the matching sample, run it, change it.

## Before you copy anything: hardening for production

These samples run with seeded accounts and the framework's open defaults so
that they work on first start. **None of that is a production setup**, and an
application that copies a sample copies it too. Before an application built
from these patterns goes near real users:

1. **Seeded accounts and demo passwords are for development only.** The demo
   seeds (`@dev,test` migrations: `alice`, `bob`, `carol`, `dave`, `erin`,
   `audrey`) and the demo passwords `seedDemoPasswords()` fills in at boot
   (`*-pass`) exist so the walk-throughs authenticate. `seedDemoPasswords()`
   also sets `admin-pass` on the `[002]` administrator whenever that row has no
   password yet — in every environment, a production apply included — so a
   production deployment must never boot the sample auth server as it is.
2. **The `[002]` admin bootstrap is a shared account.** One account named
   `admin` that several people sign in to has no owner and leaves no trace of
   who did what. A production application names its first administrator as a
   person — created once, with a password or passkey that person sets — or
   takes its identities from an identity provider (OpenID Connect, SAML, SCIM;
   see [authentication](../tom_core_server/doc/authentication.md)), and gives
   no account the name `admin`.
3. **Switch the security defaults on.**
   - *Endpoint access declarations.* An endpoint without an access declaration
     is **open** until protection is switched on, and resource keys are not
     enforced at all while it is off. Declare access on every endpoint
     (`@TomPublicAccess()` where public is meant) and start production servers
     with `tom.protection.resourceKeys=true` — see
     [access control](../tom_core_server/doc/endpoints.md#access-control) and
     [switching protection](../tom_core_server/doc/configuration.md#switching-protection-off-from-the-command-line).
   - *The client authorization adapter.* With no adapter installed,
     `TomAuthorization.resolveAuth` answers `full` for every element — the
     development mode. A production client installs an adapter backed by the
     grants the server issued — see the kernel's
     [UI authorization](../tom_core_kernel/doc/security/security.md#tomauthorization-global-singleton).
   - *A real signing key.* The samples set no JWT key and fall back to this
     machine's development keys. Production servers are given their own
     signing key (`jwtSigningKeyFile`, verification keys, issuer and audience) —
     see [the signing keys](../tom_core_server/doc/authentication.md#the-signing-keys).
4. **For production identities and administration, use Tom UAM.** The
   samples' auth server is a teaching device. Tom applications are meant to
   take users, administrators, roles and their grants from
   [Tom UAM](../../../tom_uam/README.md), the framework's user and access
   management product, rather than from a copy of this auth server.

The advanced parts that seed accounts and configure authentication —
[02](README_advanced_02_project_layout_build.md),
[05](README_advanced_05_persistence_database.md) and
[06](README_advanced_06_authentication.md) — and the
[multi-tenant sample](multi_tenant_sample/README.md) point back to this note.

This document is the **map**; each sample ships its own article-grade `README.md`
with the depth. Nothing about a package's API is re-documented here — the samples
*use* the Tom Core packages and link back to their READMEs
([repository map](../README.md)).

**No sample package carries a `doc/` folder, and none carries a `doc/api/`
summary. That is a decision, not an omission**, and it is the same for all
nineteen. The framework packages carry API mirrors because they have consumers
who need the surface without reading the source; a sample has none. Every one
here is `publish_to: none`, nothing outside this folder imports one, and the
three libraries among them (`advanced_todo_domain`,
`advanced_todo_contracts`, `advanced_client_core`) are consumed only by their
siblings in this same tree.

What a reader of a sample wants is how the pieces fit, which is narrative — the
article-grade README beside each package, and the twenty-two guide documents in
this folder — rather than a symbol index. And a mirror here would be one nothing
holds true: the framework's summaries are derived and gated by their packages'
own suites, while a hand-copied index of a sample's internals would drift from
the first refactor with nothing to notice.

Where a sample exports a library surface worth indexing, its own README does it
instead, under a test that holds the index to the source: `todo_domain`,
`core_server_sample`, `advanced_client_core`, `advanced_ops_server` and
`advanced_todo_domain` carry a signature-level `## API` section checked in both
directions,
`advanced_app_server` and `advanced_auth_server` a library-level `## API` table,
and `advanced_todo_contracts` an endpoint table generated from its registry.

> **New here?** Start with the shared domain — `todo_domain` — to meet the
> entities every sample reuses, then follow the [learning path](#learning-path)
> from the server up through the responsive UI. The samples are designed to be
> read in that order; each one assumes the one before it.
>
> **Looking for the secured, full-stack version?** The `advanced_*` packages in
> this folder form a separate suite — **two servers, two databases, two Flutter
> clients** with live four-state field authorization and cross-user sharing. It
> is the secured successor to `core_server_sample` / `core_client_sample`. See
> its own map: [**Advanced Tom Core Full-Stack Sample**](README_advanced_sample.md).
>
> **Status: built.** All eight subprojects below are present and analyze-clean
> with green test suites — the shared `todo_domain` package, the six samples of
> the todo application, and the code-scanner sample.
> Each links back here and to the package READMEs it exercises. The two live
> demo apps in the repository root —
> [`tom_flutter_form_test`](tom_flutter_form_test/README.md) and
> [`tom_flutter_ui_test`](tom_flutter_ui_test/README.md) — remain the broadest
> runnable reference for the UI layer.

---

## What you can build by working through the samples

- **A real backend** — a todo-management API on `tom_core_server`: endpoints,
  a type-safe persistence layer against MySQL-in-Docker, configuration,
  caching, healthcheck, and four-state authorization.
- **A real Flutter client** — a login-gated todo app on `tom_core_flutter` +
  `tom_flutter_ui`, with CRUD forms whose fields render hidden / read-only /
  disabled / editable straight from the server's authorization decisions.
- **A working mental model of `tom_flutter_ui`** — the widget set, the forms
  framework, and the Advanced Container Layout engine, each shown beside the
  exact instantiation code that produced the rendered result.
- **Responsive layouts done the Tom way** — breakpoints, family-swap, and
  adaptive composition on the ACL engine across phone / tablet / desktop.

---

## The one application

Every sample shares a single domain — the reflected entities in `todo_domain`
(`User`, `Project`, `TodoList`, `TodoItem`, plus label/priority enums). The
server persists them, the client edits them, and the showcases render them. That
single source of truth is what lets the articles build on one another instead of
restarting from scratch each time.

```text
                         todo_domain
              (shared reflected entities: the model)
                       /              \
          core_server_sample     core_client_sample
            (persist + serve)      (login + CRUD UI)
                                          |
        ┌─────────────────────────────────┴───────────────────────────┐
   core_flutter_ui_showcase   core_flutter_form_showcase
   core_flutter_acl_sample    core_flutter_acl_responsive
        (the tom_flutter_ui library, taught surface by surface)
```

---

## The samples

Each row is a self-contained subproject with its own article-grade `README.md`,
linked from its name.

### Shared domain

| Project | What it is | Exercises |
| --- | --- | --- |
| [`todo_domain`](todo_domain/README.md) | The shared, reflected todo-management model (`User`, `Project`, `TodoList`, `TodoItem`, label/priority enums). Single source of truth depended on by both the server and the client samples. | [`tom_core_kernel`](../tom_core_kernel/README.md) reflection |

### Client & server

| Project | What it is | Exercises |
| --- | --- | --- |
| [`core_server_sample`](core_server_sample/README.md) | The backend: hosts the todo-management API and the security infrastructure, runs MySQL in Docker (compose + bootstrap), persists `todo_domain` entities, and enforces four-state authorization. | [`tom_core_server`](../tom_core_server/README.md) |
| [`core_client_sample`](core_client_sample/README.md) | The Flutter client: login/auth, todo lists, CRUD forms, and four-state field authorization. Runs against a seeded in-memory backend by default, with an honest live read path to `core_server_sample`. | [`tom_core_flutter`](../tom_core_flutter/README.md) · [`tom_flutter_ui`](../tom_flutter_ui/README.md) |

### `tom_flutter_ui` showcases

| Project | What it is | Exercises |
| --- | --- | --- |
| [`core_flutter_ui_showcase`](core_flutter_ui_showcase/README.md) | A component gallery: every `tom_flutter_ui` widget/component grouped by similarity, each cell pairing the **instantiation code** with the rendered widget. | [`tom_flutter_ui`](../tom_flutter_ui/README.md) widgets |
| [`core_flutter_form_showcase`](core_flutter_form_showcase/README.md) | The forms framework in depth — field types, validation, layout, theming, master-detail, and list forms. | [`tom_flutter_ui`](../tom_flutter_ui/README.md) forms |
| [`core_flutter_acl_sample`](core_flutter_acl_sample/README.md) | The Advanced Container Layout engine — sizing (M/P/X), growth, alignment, nesting, borders/titles, variants/breakpoints, and the four authorization states. | [`tom_flutter_ui`](../tom_flutter_ui/README.md) ACL |
| [`core_flutter_acl_responsive`](core_flutter_acl_responsive/README.md) | Responsive UIs on the ACL engine — breakpoints, family-swap, and adaptive layouts across phone / tablet / desktop widths. | [`tom_flutter_ui`](../tom_flutter_ui/README.md) ACL |

### Focused feature samples

Two samples stand outside the todo application: each shows one framework
capability on its own, and shares no domain with the others.

| Project | What it is | Exercises |
| --- | --- | --- |
| [`multi_tenant_sample`](multi_tenant_sample/README.md) | Tenancy end to end, live on MariaDB and PostgreSQL: two tenant types with their own migration trees, tenants of shared and schema isolation, an application system table beside tenant tables, the start's migrations and version guard, a tenant onboarded at runtime, a job planned per tenant type, suspend and resume, a move and a backup, the registry read by a restarted node. | [`tom_core_server`](../tom_core_server/README.md) tenancy, db_migration, scheduling |
| [`oidc_server_sample`](oidc_server_sample/README.md) | The OAuth 2.0 / OpenID Connect authorization server with the reference implementation of every hook: two tenants with their own issuers (`/t/<slug>`) and keys, a confidential and a public client per tenant, a test user, over MariaDB or PostgreSQL; its end-to-end suite drives the code flow with PKCE, refresh with rotation and reuse, client credentials, token exchange, userinfo, introspection, revocation and logout over HTTP; the target of the OpenID conformance suite. | [`tom_core_server`](../tom_core_server/README.md) authentication (authorization server), tenancy |
| [`core_flutter_code_scanner_sample`](core_flutter_code_scanner_sample/README.md) | Reading QR codes and barcodes with the device camera: an adapter that implements the `TomCodeScanner` contract over the `mobile_scanner` plugin, and a screen that scans through the contract. The plugin stays in the application; the framework holds only the contract. | [`tom_core_flutter`](../tom_core_flutter/README.md) security |

---

## Examples

Which samples ship an `example/` folder, and why the others do not. A sample is
itself an example, so the rule is about *what a reader runs*: a package whose
entry point is an application needs no second one, while a library or a
server whose most useful seam needs no infrastructure gets a runnable file.

| Project | `example/` | Why, or what to run instead |
| --- | --- | --- |
| `todo_domain` | yes — three examples and `run_all_examples.dart` | a library; see [`example/README.md`](todo_domain/example/README.md) |
| `core_server_sample` | yes — `run_all_examples.dart` | a database-free walkthrough of the server core — the domain ↔ record mapping and the four-state field authorization — that asserts its own results |
| `core_client_sample` | **no — exempt** | a Flutter GUI app: `lib/main.dart` is the entry point and the serial widget suite is its smoke test; argued in its README, [§13 Tests](core_client_sample/README.md#13-tests) |
| `core_flutter_ui_showcase`, `core_flutter_form_showcase` | **no — exempt** | Flutter showcase apps: each screen is an example, run with `flutter run` |
| `core_flutter_acl_sample`, `core_flutter_acl_responsive` | **no — exempt** | Flutter showcase apps, as above |
| `core_flutter_code_scanner_sample` | **no — exempt** | a Flutter app: `lib/main.dart` is the entry point, and its two suites run the adapter's mappings and the scan screen without a camera |
| `multi_tenant_sample` | **no — exempt** | a program: `bin/multi_tenant_start.dart` is the walk-through, printing each step, and its live suite asserts it on both databases (`testkit :test --profile live-mariadb --profile live-postgresql`) |
| `oidc_server_sample` | **no — exempt** | a server: `bin/oidc_server_start.dart` starts it, and its end-to-end suite asserts it over HTTP on both databases (`testkit :test --profile live-mariadb --profile live-postgresql`) |
| the ten `advanced_*` packages | the three hand-written libraries and `advanced_ops_server` — yes; the other five runtimes and the generated `advanced_openapi_client` — **no, exempt** | stated per package in [the advanced family's index](README_advanced_sample.md#the-ten-packages) |

An exempt row is a decision, not a gap: a sweep that finds no `example/` in one
of those packages has found what this table says.

## Learning path

Read the samples in this order — each assumes the model and infrastructure the
previous ones introduced.

| Order | Sample | Introduces |
| --- | --- | --- |
| 0 | [`todo_domain`](todo_domain/README.md) | The shared reflected entities every other sample reuses. |
| 1 | [`core_server_sample`](core_server_sample/README.md) | The server stack against MySQL-in-Docker — endpoints, persistence, auth, healthcheck. |
| 2 | [`core_client_sample`](core_client_sample/README.md) | A Flutter todo app with four-state field authorization — in-memory backend by default, live read path to the server. |
| 3 | [`core_flutter_ui_showcase`](core_flutter_ui_showcase/README.md) | Every `tom_flutter_ui` widget group, each shown with its instantiation code. |
| 4 | [`core_flutter_form_showcase`](core_flutter_form_showcase/README.md) | The forms framework in depth. |
| 5 | [`core_flutter_acl_sample`](core_flutter_acl_sample/README.md) | The Advanced Container Layout engine and the four authorization states. |
| 6 | [`core_flutter_acl_responsive`](core_flutter_acl_responsive/README.md) | Responsive UIs on the ACL engine. |

[`core_flutter_code_scanner_sample`](core_flutter_code_scanner_sample/README.md)
is not on the path: it assumes nothing from the samples before it and can be
read at any point.

---

## Running the samples

Each sample documents its own run command in its `README.md`. The common shape:

```bash
# Headless / server samples
cd tom_core_samples/<sample>
dart run                       # or: dart run example/run_all_examples.dart

# Flutter samples (UI showcases, client)
cd tom_core_samples/<sample>
buildkit :reflectiongenerator  # regenerate reflection if the model changed
flutter create --empty --platforms=macos .   # once per machine; or linux, windows, web
flutter run                    # pick a device when prompted
```

No Flutter sample ships platform folders, so each needs one generated before its
first run. `--empty` keeps `flutter create` from writing a counter-app test the
package cannot compile, and every sample's `.gitignore` covers what it writes.
Each sample's README names the platforms it supports — the two that talk to a
server over `dart:io` cannot target web — and the
`tom-core.flutter-platform-step` rule of `buildkit :check` holds every README to
naming the step.

`core_server_sample` additionally brings up MySQL in Docker (compose file +
bootstrap) — see its `README.md` for the one-command bring-up.
`multi_tenant_sample` brings up MariaDB and PostgreSQL in turn
(`testkit :test --profile live-mariadb --profile live-postgresql`).

---

## Reflection seeds

Sixteen of the twenty-one packages carry a generated `*.reflection.dart` — the
reflection seed a program or a test installs with `initializeReflection()` —
and four carry a **reflection segment** besides: `todo_domain`,
`advanced_todo_domain`, `advanced_todo_contracts` and `advanced_client_core`,
the packages other samples build on, like the framework packages (every
framework package with a `@tomReflector` class has one). The rule for both is
the same in every package, decided once here:

**Seeds and segments are tracked, and kept equal to what the generator emits
today.** They are not gitignored, because a fresh checkout must analyze, test
and run without anyone running the generator first: every server and client
entrypoint imports its own seed, and each domain package's tests and examples
import the one rooted at its `test/run_all_tests.dart`. No library barrel
exports a seed — a consumer installs its own, so two would collide on
`initializeReflection`. And they are not pinned to a generator version, because
a pinned seed is one that no run of `buildkit :reflectiongenerator` reproduces — a
consumer who regenerates then sees a diff indistinguishable from a real model
change.

**What a segment is.** A package opted in with `reflection_segment: true` in the
`tom_reflection_generator:` section of its `buildkit.yaml` has its own classes' reflection data in
`lib/src/<package>.reflection_segment.dart`, with a manifest beside it (its
fingerprint: the generator version, a hash of the package's sources, the
declarations of other packages it depends on). A seed is **linked** against the
segments of every package it reaches: it holds only the classes no segment
holds — the program's own, those of packages without a segment, SDK and
third-party classes — and its `initializeReflection()` registers each segment
and then its own data. So a seed is small, and a framework change moves the
framework package's segment, not every seed: a seed moves only when a class it
holds itself changes. A class another package's seed needs reflected is
covered by that package's segment once the package is opted in; no seed has to
reach for it.

A stale seed or segment still analyzes and still passes the suites, so nothing
fails; the check that sees it is the generator's own:

```bash
cd tom_core_samples/<sample>
buildkit :reflectiongenerator --check   # exits non-zero, naming the file, when stale; writes nothing
```

A seed's check also reports a stale segment of a package it reaches (by its
path), and a seed's run regenerates such a segment in place before linking
against it. `buildkit :reflectiongenerator` runs the shared `reflectiongenerator`
binary from the binaries layer with the package's `tom_reflection_generator:`
section (`generate_for`, the seed entry points); running `reflectiongenerator`
in the package directly does the same. An output whose code is unchanged is not
rewritten.

Run it after a model change, after a framework change the sample reaches, and
before committing a regenerated seed. When it fails: regenerate, run the
package's suite — and its live runner, where it has one — against the result,
and commit the seed and segment together with the change that moved them.

Across every package with a seed or a segment at once, the framework packages
included, from the repository root (and from `../core_extension` for its
packages; `--scope` is resolved against the Tom root, so it is given absolute):

```bash
buildkit :check --scope "$PWD" --rule generated.fresh --no-cache   # every seed and segment: stale or missing files
buildkit -b :reflectiongenerator                                   # regenerate them all, in dependency order
```

The rule `generated.fresh` runs the generator's `--check` in every package of
the nature `reflection` and reports each stale or missing file; it writes
nothing. Its verdict cache keys on a package's own files, pubspec, lock,
generator settings and generator version, not on the sources of the packages
it depends on by path — so after a change to `tom_core_kernel`,
`tom_core_server` or another framework package, run it with `--no-cache`, or a
sample's earlier verdict is taken for a seed the change made stale.
`buildkit -b` (`--build-order`) regenerates a segment before the seeds that
link against it.

---

## Documentation index

| Topic | Document |
| --- | --- |
| Tom Core repository map | [`../README.md`](../README.md) |
| Kernel (foundation) | [`../tom_core_kernel/README.md`](../tom_core_kernel/README.md) |
| Server stack | [`../tom_core_server/README.md`](../tom_core_server/README.md) |
| Flutter integration | [`../tom_core_flutter/README.md`](../tom_core_flutter/README.md) |
| Widget library | [`../tom_flutter_ui/README.md`](../tom_flutter_ui/README.md) |
| Live form demo app | [`../tom_flutter_form_test/doc/demo_catalogue.md`](tom_flutter_form_test/doc/demo_catalogue.md) |
| Live UI demo app | [`../tom_flutter_ui_test/doc/demo_catalogue.md`](tom_flutter_ui_test/doc/demo_catalogue.md) |

---

## Repository layout

```text
tom_core_samples/
  README.md                      this map
  README_advanced_*.md           the advanced sample's guides — start at README_advanced_sample.md
  README_tom_core_guidelines.md  the normative structure rules every sample is held to
  assets/                        the guides' figures (documentation only — see assets/README.md)
  tool/                          suite-level checks
  todo_domain/                   shared reflected model (User, Project, TodoList, TodoItem)
  core_server_sample/            backend: API + persistence + auth + MySQL-in-Docker
  core_client_sample/            Flutter client: login + todo CRUD + ACL field states
  core_flutter_ui_showcase/      widget gallery: component + instantiation code
  core_flutter_form_showcase/    forms framework in depth
  core_flutter_acl_sample/       Advanced Container Layout engine + four auth states
  core_flutter_acl_responsive/   responsive layouts on the ACL engine
  core_flutter_code_scanner_sample/  TomCodeScanner over the mobile_scanner camera plugin
  multi_tenant_sample/           tenancy end to end, live on MariaDB and PostgreSQL
  advanced_todo_domain/          the advanced sample's reflected domain and grade vocabulary
  advanced_todo_contracts/       its wire DTOs and endpoint registry
  advanced_client_core/          its Flutter-free authenticated HTTP client
  advanced_auth_server/          JWT issuer and /admin/* API          (:8081, auth_db :3307)
  advanced_app_server/           the secured task API                 (:8080, app_db :3308)
  advanced_ops_server/           scheduled back-office work over app_db
  advanced_app_client/           end-user Flutter app
  advanced_authadmin_client/     administrator Flutter console
  advanced_audit_client/         auditor Flutter app over the /audit-reports API
  advanced_openapi_client/       Dart clients generated from the servers' OpenAPI documents
```

Five of the packages also have an `assets/` folder of their own — the servers'
runtime configuration, loaded at boot. The suite-level `assets/` is not one of
those; it holds only figures.

## License

BSD 3-Clause licensed. Each sample carries the same
[`LICENSE`](../tom_core_kernel/LICENSE) as the rest of Tom Core; see any package
folder for the full text.
