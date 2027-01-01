# The gRPC transport contract (YP6M-5209)

Every gRPC service archetype, in every language, runs one group of proofs: `p6m.grpc.contract`.
It is the REST contract (`rest.md`, YP6M-5208) for gRPC, and it reuses what the REST group
settled. The group holds what a black-box caller, the platform and the release pipeline see. It
never names a framework, a build tool or a file inside the service. The facts that differ per
language sit in one table, `p6m.service.LANGUAGES`, which the REST and gRPC groups share.

This file states the contract. Each claim below is one rule, and each is proven twice: by this
package's own suite (against fakes, compliant first and then broken one rule at a time) and by
every archetype that runs the group (against its real rendered service).

## How an archetype runs it

```lua
local p6m = require("p6m")

-- `sut`: a p6m.sut booted with transport = "grpc" from a render WITH persistence, so the CRUD rpcs
-- answer from a store.
-- `project`: a p6m.render fixture (any persistence) for the rendered workflows and manifests.
prova.group("dotnet-grpc: the gRPC contract", { requires = { "docker" } }, function(g)
  p6m.grpc.contract(g, {
    language = "dotnet",
    spec = spec,          -- the p6m.spec the render was answered from (transport = "grpc")
    sut = sut,
    project = project,
    root = ".",           -- the archetype repository, for the deploy loop
  })
end)
```

The four parts are also callable on their own: `p6m.grpc.api`, `p6m.grpc.runtime`, `p6m.grpc.ci`
and `p6m.grpc.deploy_loop`. A language not yet in `p6m.service.LANGUAGES` passes its row as
`language = { setup = …, cut_tag = …, build = …, build_with = { … }, deploy_weekday = … }`.

An archetype reads these claims in its own repository by declaring the package as a spec source:

```toml
[[specs.source]]
type = "package"
package = "p6m"
path = "docs/design/transports/grpc.md"
```

Name this file, not the `docs/design` directory. The directory holds every transport's contract,
and an archetype can't prove another transport's claims (rest.md's), so reading them all would
fail its `prova attest` gate.

## The shared boundary

Most of a transport contract is not about the transport. One implementation of each rule holds
for both groups, in `p6m.service`:

| Rule | Shared (`p6m.service`) | gRPC's own (`p6m.grpc`) |
|---|---|---|
| API probes (§1) | the management-port health half of `grpc-health` | every rpc probe, `grpc.health.v1`, reflection |
| Ports from env (§2) | the `MANAGEMENT_PORT` half | the `GRPC_PORT` half (it speaks gRPC) |
| Manifest env, readiness probe, SIGTERM (§2) | all of it | two descriptor facts: the port variable is `GRPC_PORT`, and the service port is published as `protocol: grpc` |
| CI shape (§3) | all of it | nothing |
| Deploy loop (§4) | all of it | the descriptor facts: the live claim's id and the loop's start hour |

The line is drawn at what a rule **reads**. A rule that reads the rendered manifest, the
Dockerfile, the workflows, the archetype's `prova.toml` and `e2e/` suite, or the HTTP management
port reads the same thing whichever protocol the service speaks, so it is shared. A rule that
has to speak the service's protocol (an rpc, a health check over gRPC, reflection) is the
transport's own. A fact that differs by transport but is checked the same way (the port variable,
the port protocol, the claim prefix, the start hour) is a field of the transport's descriptor in
`p6m.service.TRANSPORTS`, not a second copy of the check.

`p6m.rest` keeps its whole public API. `p6m.rest.contract`, `api`, `runtime`, `ci`,
`deploy_loop`, `probes`, `checks`, `language`, `graceful_stop`, `LANGUAGES` and the `DEPLOY_*`
names all still answer, with the same test names and claim ids. The tables are the shared ones,
not copies, so a language row added for gRPC is a row REST sees too.

## 1. API probes

The service boots from its production image, with persistence selected, with `GRPC_PORT` and
`MANAGEMENT_PORT` set to `p6m.SERVICE_PORT` and `p6m.MANAGEMENT_PORT`. The service is S2's:
`{project_snake}.{ProjectName}`, with rpcs `Create{Entity}`, `Get{Entity}`, `List{Entity}s`,
`Update{Entity}` and `Delete{Entity}`. The entity on the wire is `{ id, display_name }`. The probes
call it with Prova's `grpc` driver, which learns the schema from the server by reflection and
needs no `.proto`.

<!-- claim: grpc-health -->
`grpc.health.v1.Health/Check` with an empty `service` answers `SERVING` on the gRPC port, and
`GET /health/readiness` and `GET /health/liveness` on the management port answer `200` with a JSON
object that carries a `status` field.

<!-- claim: grpc-reflection -->
The gRPC port serves server reflection, and reflection describes every service a caller needs:
S2's service and `grpc.health.v1.Health`. A client that holds no `.proto` connects and resolves
both. Either reflection version (`v1` or `v1alpha`) will do.

<!-- claim: grpc-create -->
`Create{Entity}` with `{ display_name }` answers `OK` and the entity itself (not wrapped in a
response message), holding a non-empty `id` and the `display_name` it was sent.

<!-- claim: grpc-read -->
`Get{Entity}` with the `id` of an entity that exists answers `OK` and that entity: the same `id`
and `display_name`.

<!-- claim: grpc-list -->
`List{Entity}s` with an empty request answers `OK` and a response whose `items` holds every
entity created so far, with no paging: the response declares no paging field (no
`next_page_token`, filled or not). Prova's client decodes the response from the schema reflection
serves, so a field the proto declares reaches the probe even when the service never sets it, and
any response field whose name contains `page` is a finding. A proto doesn't declare paging fields
it doesn't fill; paging, if it's ever wanted, gets its own claim.

<!-- claim: grpc-update -->
`Update{Entity}` with `{ id, display_name }` answers `OK` and the entity with the new
`display_name`, and a later `Get{Entity}` of that id shows the change.

<!-- claim: grpc-delete -->
`Delete{Entity}` with `{ id }` answers `OK`, and a later `Get{Entity}` of that id answers
`NOT_FOUND`.

<!-- claim: grpc-not-found -->
`Get{Entity}`, `Update{Entity}` and `Delete{Entity}` of an id that was never created answer
`NOT_FOUND`. The probe uses a random, well-formed UUID, so a service that checks the id's format
first (and answers `INVALID_ARGUMENT` to a malformed one) still has to look it up.

## 2. Runtime contract

<!-- claim: grpc-ports-from-env -->
The service listens where the platform tells it to: its gRPC API on `GRPC_PORT` and its health
endpoints on `MANAGEMENT_PORT`. The proof boots with both set to values the render never used
(`18080`, `18081`), so a service that listens on a baked-in default never answers.

<!-- claim: grpc-manifest-env -->
The rendered `PlatformApplication` (`.platform/kubernetes/base/application.yaml`) injects
`GRPC_PORT` and `MANAGEMENT_PORT` set to the service and management ports the render was answered
with, and `LOGGING_STRUCTURED: "true"`. It publishes both ports, the service port with
`protocol: grpc`, and the production Dockerfile `EXPOSE`s both.

<!-- claim: grpc-readiness-probe -->
The rendered `PlatformApplication`'s `readinessProbe` targets the management port at
`/health/readiness`. It is an HTTP probe, as for REST; `grpc.health.v1` is for callers and load
balancers, and `grpc-health` holds it.

<!-- claim: grpc-graceful-shutdown -->
On `SIGTERM` the service stops by itself and exits `0` within 10 seconds, well inside Kubernetes'
default 30-second grace period. The proof boots the production image, waits for readiness, sends
`SIGTERM` with `docker stop -t 10`, and reads the exit code. A process that ignores the signal is
killed at 10 seconds and exits `137`.

Exit `0` holds for every language, the JVM included. A JVM stopped by `SIGTERM` runs its shutdown
hooks and then exits `143` unless a hook ends the process with status `0` (for example, Spring
Boot's graceful shutdown completing and the application exiting `0`). Reporting `143` as clean
would make the rule mean something different per language.

Structured logging, metrics and the `LOGGING_STRUCTURED` toggle are S4 to S6 in
`docs/standards.md`, held by `p6m.standards.runtime`. This group doesn't restate them.

## 3. CI shape

These hold on the rendered `.github/workflows/build.yaml` and `promote.yaml`, and they are the
REST group's rules, word for word: the same `ci-library` renders both transports' workflows.
The trigger block, the platform matrix, the manual version level and action-ref resolution stay
in `docs/standards.md`.

<!-- claim: grpc-ci-build -->
The `build` job checks out on the fleet's checkout major, sets the toolchain up with the
language's setup action, cuts a version only on `main` (with the language's cut-tag action,
`id: cut-patch`), and builds and tests with the language's build action and its build inputs. Its
`version` and `tag` outputs are the cut step's.

<!-- claim: grpc-ci-image -->
The `image` job needs `build` and `platforms`, builds `.platform/docker/prd/Dockerfile` with
`docker/build-push-action`, and pushes by digest only on `main`
(`push=${{ github.ref_name == 'main' }}`). A pull request builds the image and pushes nothing.

<!-- claim: grpc-ci-publish -->
The `publish` job runs only on `main`, after `build` and `image`. It creates a GitHub release at
the cut tag, carrying `digest.txt`, and dispatches the new digest to the `dev` environment with
`p6m-actions/platform-application-manifest-dispatch@v1`.

<!-- claim: grpc-ci-promote -->
`promote.yaml` runs only on `workflow_dispatch`, takes a target `environment` (`stg` or `prd`) and
a release `tag`, and promotes with `p6m-actions/release-promote-to-environment@v1`.

## 4. Deploy loop

The same reusable `deploy` package (`p6m-archetypes/prova-p6m-deploy-loop@v1`), the same
workflow shape and the same decisions of 2026-12-30 as REST: on demand and weekly, one night per
language, the shared concurrency group, a running loop never cancelled, and the live claim gated
behind the `deploy-loop` switch and attested with `--gated=warn`.

<!-- claim: grpc-deploy-loop-on-demand -->
`.github/workflows/e2e.yaml` runs on `workflow_dispatch`, with a boolean `keep_resources` input,
and never on `push` or `pull_request`. Its token is read-only (`contents: read`). It runs the suite
with `prova-rs/run-action@v1` and `profile: e2e`, then runs
`prova attest p6m:docs/design/transports/grpc.md#grpc-deploy-loop-live`, so a run that deployed
attests the live claim.

<!-- claim: grpc-deploy-loop-scheduled -->
The same workflow also runs on a `schedule:` with exactly one cron entry: weekly, on its
language's night from REST's table (`p6m.service.DEPLOY_WEEKDAYS`: dotnet Monday through rust
Saturday), starting at hour `8` UTC. It declares
`concurrency: { group: e2e-deploy-loop, cancel-in-progress: false }`. A running loop is never
cancelled, because a cancelled loop skips its teardown.

The night is the language's, shared with its REST archetype. The hour is two hours after REST's
06:00, because a language's REST and gRPC loops live in different repositories, GitHub's
concurrency group doesn't span repositories, and the REST loop's job times out at 60 minutes.
Starting both at 06:00 would put two loops on the shared ArgoCD and `.platform` repository at
once, which is what the one-night-per-language schedule exists to prevent. Decided 2027-01-01
(below). It relies on the REST loop finishing within its 60-minute job timeout, which each REST
archetype's `e2e.yaml` sets.

<!-- claim: grpc-deploy-loop-suite -->
`prova.toml` declares the `deploy` package at `p6m-archetypes/prova-p6m-deploy-loop@v1` and an
`e2e` profile with `proofs = ["e2e"]` and `jobs = 1`. The `e2e/` suite requires `deploy` and
registers every deploy-loop step, in the loop's order: `preflight`, `render`, `push`, `build`,
`release`, `platform`, `argo_appears`, `argo_healthy`, `deployment_healthy`, `digest_deployed`,
`pods_stable`.

<!-- claim: grpc-deploy-loop-gated -->
The live claim is gated, not promised. The e2e flow declares `switch = "deploy-loop"` and
`covers = "p6m:docs/design/transports/grpc.md#grpc-deploy-loop-live"`. `[run] proofs` includes
`e2e`, so every run sees the flow and holds it back, and `prova attest` reports the claim GATED
rather than missing. Only the `e2e` profile throws the switch (`switches = ["deploy-loop"]`). CI
runs `prova attest --gated=warn`, so the gate shows in every run and the build stays green.

<!-- claim: grpc-deploy-loop-live -->
Run on demand or on its night, the loop takes a fresh render to a running deployment: the Build
workflow publishes an image, the `.platform` manifest receives its digest, ArgoCD syncs it Healthy,
and the deployed pods run that digest and stay Running. This needs a live cluster. Its proof is the
archetype's e2e flow, behind the `deploy-loop` switch, and the E2E Deploy Loop run attests it. Every
other run reports it GATED. This package has no live subject, so its own proof sits behind the same
switch and fails if thrown.

## Where the six archetypes stand

Surveyed 2026-12-31 from each archetype's `main` by reading source; nothing was rendered or run
for this table except dotnet (see the adoption PR). "Yes" means the source meets the rule as
written; it isn't a proof. Each "no" is that archetype's adoption work.

| Claim | dotnet | golang | java | python | rust | typescript |
|---|---|---|---|---|---|---|
| `grpc-health` | yes | yes | unverified (the gRPC health service comes from the starter's default) | yes | no: reflection doesn't describe health, so no reflection client can call it | yes |
| `grpc-reflection` | yes | yes | yes | yes (`v1alpha`) | no: describes S2's service only (`v1`) | yes |
| `grpc-create`, `-read`, `-update`, `-delete`, `-not-found` | yes | yes | yes | yes | yes | yes |
| `grpc-list` | yes, after `next_page_token` was removed (adoption PR) | yes | yes | no: the proto declares `next_page_token` | yes | no: the proto declares `next_page_token` |
| `grpc-ports-from-env` | yes | yes | yes | yes | yes | yes |
| `grpc-manifest-env`, `grpc-readiness-probe` | yes (one shared manifests library renders all six) | yes | yes | yes | yes | yes |
| `grpc-graceful-shutdown` | yes, by the .NET host (run: exits `0`) | yes, explicit | unverified: no shutdown hook exits `0`, and a JVM stopped by SIGTERM otherwise exits `143` | no: no handler | no: handles Ctrl-C (SIGINT) only | no: no handler |
| `grpc-ci-*` | yes | yes | yes | yes | yes | yes |
| `grpc-deploy-loop-*` | no loop yet | no loop yet | no loop yet | no loop yet | no loop yet | no loop yet |

All six already pass S2's CRUD round trip through the same `grpc` driver (their Acceptance runs on
`main` are green), which is what shows that Prova's client reads both reflection versions.
Without persistence the six disagree (java and python answer `UNIMPLEMENTED`, dotnet and
typescript answer stubs that never say `NOT_FOUND`, golang and rust keep an in-memory store), which
is why §1 boots with persistence selected, as REST's does.

## Decided

- **Service shape** (surveyed 2026-12-31). All six return the entity itself from Create, Get and
  Update, an empty `Delete{Entity}Response` from Delete, and `items` from List, with an empty List
  request. The claims state that shape.
- **List is unpaged** (the User, 2027-01-01). List returns every entity, and a proto declares no
  paging field it doesn't fill, so `next_page_token` goes. It was declared and never filled in
  three protos (dotnet, python, typescript); dotnet drops it in its adoption, python and
  typescript when they adopt. Paging, if it's ever wanted, gets its own claim.
- **The gRPC loop starts at 08:00 UTC on the language's REST night** (the User, 2027-01-01). Two
  hours after REST's 06:00, so a language's two loops don't share the cluster. It relies on the REST
  loop finishing within its 60-minute job timeout; a REST run that starts late or overruns can
  still overlap. `p6m.service.TRANSPORTS.grpc.deploy_hour`. GraphQL, when it comes, needs its own
  hour.
- **SIGTERM exits `0` in every language** (the User, 2027-01-01). A JVM exits `0` from a shutdown
  hook (for example, Spring Boot's graceful shutdown); `143` is not accepted. java stays unverified
  until its adoption runs the proof.
- **Reflection and `grpc.health.v1` on the service port** are S2's, decided 2026-07-22. This
  contract only adds that reflection must describe the health service too, because that's what
  lets a caller with no `.proto` (grpcurl, Prova) check health.
- **Readiness stays HTTP on the management port**, as for REST and as S5 states. The manifest
  library renders it that way for all six.

## Not required (yet)

- **`INVALID_ARGUMENT` for an empty `display_name` on Create** (the User, 2027-01-01: a follow-up,
  not this contract). None of the six rejects it today; each creates an entity with an empty name.
  When it's wanted, it becomes its own claim.

## Open questions for the User

1. **Reflection in production.** S2 serves reflection on the service port in every environment.
   Some teams turn it off in production because it publishes the schema. The contract follows S2.
