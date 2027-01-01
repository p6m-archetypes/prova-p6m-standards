# The REST transport contract (YP6M-5208)

Every REST service archetype, in every language, runs one group of proofs: `p6m.rest.contract`.
The group holds what a black-box caller, the platform and the release pipeline see. It never
names a framework, a build tool or a file inside the service. The facts that differ per language
(which `p6m-actions` set up, cut and build the project) sit in one small table, `p6m.rest.LANGUAGES`,
and nowhere else.

This file states the contract. Each claim below is one rule, and each is proven twice: by this
package's own suite (against fakes, compliant first and then broken one rule at a time) and by
every archetype that runs the group (against its real rendered service).

## How an archetype runs it

```lua
local p6m = require("p6m")

-- `sut`: a p6m.sut booted from a render WITH persistence, so the CRUD routes exist.
-- `project`: a p6m.render fixture (any persistence) for the rendered workflows and manifests.
prova.group("dotnet-rest: the REST contract", { requires = { "docker" } }, function(g)
  p6m.rest.contract(g, {
    language = "dotnet",
    spec = spec,          -- the p6m.spec the render was answered from
    sut = sut,
    project = project,
    root = ".",           -- the archetype repository, for the deploy loop
  })
end)
```

The four parts are also callable on their own: `p6m.rest.api`, `p6m.rest.runtime`, `p6m.rest.ci`
and `p6m.rest.deploy_loop`. A language not yet in `p6m.rest.LANGUAGES` passes its row as
`language = { setup = …, cut_tag = …, build = …, build_with = { … }, deploy_weekday = … }`; the row moves into the
table when that archetype adopts.

An archetype that consumes this package reads these claims in its own repository by declaring
the package as a spec source:

```toml
[[specs.source]]
type = "package"
package = "p6m"
path = "docs/design/transports/rest.md"
```

Name this file, not the `docs/design` directory. The directory holds every transport's contract,
and an archetype can't prove another transport's claims (grpc.md's), so reading them all would
fail its `prova attest` gate.

## 1. API probes

The service boots from its production image, with persistence selected, on the in-container ports
`p6m.SERVICE_PORT` and `p6m.MANAGEMENT_PORT`. The collection is S2's: `/api/v1/{entity-name}s`.
The entity on the wire is a JSON object with `id` and `displayName`.

<!-- claim: rest-health -->
`GET /health/readiness` and `GET /health/liveness` on the management port answer `200` with a JSON
object that carries a `status` field.

<!-- claim: rest-create -->
`POST {collection}` with `{"displayName": …}` answers `201` and a JSON object holding a non-empty
`id` and the `displayName` it was sent.

<!-- claim: rest-read -->
`GET {collection}/{id}` for an entity that exists answers `200` and that entity: the same `id` and
`displayName`.

<!-- claim: rest-list -->
`GET {collection}` answers `200` and a JSON list that holds every entity created so far. The list
is either a bare array or an object whose `items` field is the array (both are accepted today; see
"Decided" below).

<!-- claim: rest-update -->
`PUT {collection}/{id}` with `{"displayName": …}` answers `200` and the entity with the new
`displayName`, and a later `GET` of that id shows the change.

<!-- claim: rest-delete -->
`DELETE {collection}/{id}` answers `204` with an empty body, and a later `GET` of that id answers
`404`.

<!-- claim: rest-not-found -->
`GET`, `PUT` and `DELETE` of an id that was never created answer `404`. The probe uses a random
UUID, so a service that keys entities by UUID can't answer it by route shape alone.

## 2. Runtime contract

<!-- claim: rest-ports-from-env -->
The service listens where the platform tells it to: its API on `SERVER_PORT` and its health
endpoints on `MANAGEMENT_PORT`. The proof boots with both set to values the render never used
(`18080`, `18081`), so a service that listens on a baked-in default never answers.

<!-- claim: rest-manifest-env -->
The rendered `PlatformApplication` (`.platform/kubernetes/base/application.yaml`) injects
`SERVER_PORT` and `MANAGEMENT_PORT` set to the service and management ports the render was
answered with, and `LOGGING_STRUCTURED: "true"`. It publishes both ports, and the production
Dockerfile `EXPOSE`s both.

<!-- claim: rest-readiness-probe -->
The rendered `PlatformApplication`'s `readinessProbe` targets the management port at
`/health/readiness`.

<!-- claim: rest-graceful-shutdown -->
On `SIGTERM` the service stops by itself and exits `0` within 10 seconds, well inside Kubernetes'
default 30-second grace period. The proof boots the production image, waits for readiness, sends
`SIGTERM` with `docker stop -t 10`, and reads the exit code. A process that ignores the signal is
killed at 10 seconds and exits `137`.

Structured logging, metrics and the `LOGGING_STRUCTURED` toggle are S4 to S6 in
`docs/standards.md` and are held by `p6m.standards.runtime`, which every service shape runs. This
group doesn't restate them.

## 3. CI shape

These hold on the rendered `.github/workflows/build.yaml` and `promote.yaml`. The trigger block,
the platform matrix, the manual version level and action-ref resolution are already claims in
`docs/standards.md` (`ci-single-trigger`, `image-platforms-deployable`, `cut-tags-are-promotable`,
`rendered-actions-resolve`), held by `p6m.standards.ci_parity`. This group doesn't restate them.

<!-- claim: rest-ci-build -->
The `build` job checks out on the fleet's checkout major, sets the toolchain up with the
language's setup action, cuts a version only on `main` (with the language's cut-tag action,
`id: cut-patch`), and builds and tests with the language's build action and its build inputs. Its
`version` and `tag` outputs are the cut step's.

<!-- claim: rest-ci-image -->
The `image` job needs `build` and `platforms`, builds `.platform/docker/prd/Dockerfile` with
`docker/build-push-action`, and pushes by digest only on `main`
(`push=${{ github.ref_name == 'main' }}`). A pull request builds the image and pushes nothing.

<!-- claim: rest-ci-publish -->
The `publish` job runs only on `main`, after `build` and `image`. It creates a GitHub release at
the cut tag, carrying `digest.txt`, and dispatches the new digest to the `dev` environment with
`p6m-actions/platform-application-manifest-dispatch@v1`.

<!-- claim: rest-ci-promote -->
`promote.yaml` runs only on `workflow_dispatch`, takes a target `environment` (`stg` or `prd`) and
a release `tag`, and promotes with `p6m-actions/release-promote-to-environment@v1`.

## 4. Deploy loop

The deploy loop is the reusable `deploy` package, `p6m-archetypes/prova-p6m-deploy-loop`: an `e2e/`
suite and an `E2E Deploy Loop` workflow, as the python and typescript REST archetypes first ran it
(YP6M-4961, YP6M-4859). Two decisions (2026-12-30) extend that shape: the loop runs weekly as well
as on demand, and its live claim is gated behind a switch rather than left as an open promise.

<!-- claim: rest-deploy-loop-on-demand -->
`.github/workflows/e2e.yaml` runs on `workflow_dispatch`, with a boolean `keep_resources` input,
and never on `push` or `pull_request`. Its token is read-only (`contents: read`). It runs the suite
with `prova-rs/run-action@v1` and `profile: e2e`, then runs
`prova attest p6m:docs/design/transports/rest.md#rest-deploy-loop-live`, so a run that deployed
attests the live claim.

<!-- claim: rest-deploy-loop-scheduled -->
The same workflow also runs on a `schedule:` with exactly one cron entry: weekly, at about 06:00 UTC
(hour `6`), on its language's night from the table below. It declares
`concurrency: { group: e2e-deploy-loop, cancel-in-progress: false }`. A running loop is never
cancelled, because a cancelled loop skips its teardown.

| Language | Night (cron day) |
|---|---|
| dotnet | Monday (`1`) |
| python | Tuesday (`2`) |
| typescript | Wednesday (`3`) |
| golang | Thursday (`4`) |
| java | Friday (`5`) |
| rust | Saturday (`6`) |

There are six languages and five weekdays, so rust takes Saturday. The table is
`p6m.rest.DEPLOY_WEEKDAYS`. GitHub scopes a concurrency group to one repository, so the shared
group name serializes a language's own runs, scheduled and manual. The one-night-per-language
schedule is what keeps scheduled loops in different repositories apart. Two manual dispatches in
different repositories can still overlap.

<!-- claim: rest-deploy-loop-suite -->
`prova.toml` declares the `deploy` package at `p6m-archetypes/prova-p6m-deploy-loop@v1` and an
`e2e` profile with `proofs = ["e2e"]` and `jobs = 1`. The `e2e/` suite requires `deploy` and
registers every deploy-loop step, in the loop's order: `preflight`, `render`, `push`, `build`,
`release`, `platform`, `argo_appears`, `argo_healthy`, `deployment_healthy`, `digest_deployed`,
`pods_stable`.

<!-- claim: rest-deploy-loop-gated -->
The live claim is gated, not promised. The e2e flow declares `switch = "deploy-loop"` and
`covers = "p6m:docs/design/transports/rest.md#rest-deploy-loop-live"`. `[run] proofs` includes
`e2e`, so every run sees the flow and holds it back, and `prova attest` reports the claim GATED
rather than missing. Only the `e2e` profile throws the switch (`switches = ["deploy-loop"]`). CI
runs `prova attest --gated=warn`, so the gate shows in every run and the build stays green. The flow
uses its own `prova.flow` with `deploy.step`, because the one-call `deploy.flow` can't carry the
switch or the covers.

<!-- claim: rest-deploy-loop-live -->
Run on demand or on its night, the loop takes a fresh render to a running deployment: the Build
workflow publishes an image, the `.platform` manifest receives its digest, ArgoCD syncs it Healthy,
and the deployed pods run that digest and stay Running. This needs a live cluster. Its proof is the
archetype's e2e flow, behind the `deploy-loop` switch, and the E2E Deploy Loop run attests it. Every
other run reports it GATED. This package has no live subject, so its own proof sits behind the same
switch and fails if thrown.

## Decided

- **List shape** (surveyed 2026-12-30). All six REST archetypes (dotnet, python, typescript, golang,
  java, rust) answer the list endpoint with a bare JSON array, so requiring the bare array changes no
  render. `rest-list` still accepts `{ "items": [...] }` until that is made the rule.
