---@meta p6m
--- prova-p6m-standards — p6m platform standards as executable proofs.
---
--- Editor-only type stub for `require("p6m")`: it gives consumers completion and signatures
--- and ships nothing at runtime. Keep it in sync with init.lua's public API as the plugin grows.

---@class p6m.Identity
---@field answers { project_name: string, entity_name: string } the raw answer key, for renders
--- The project — repo, directory, image, PlatformApplication, gRPC service.
--- NOTE `project_name` is KEBAB here (what the repo is actually called); archetect's key of the
--- same name expands to snake. The snake form is `project_snake`.
---@field project_name string  # "user-details-service"
---@field project_snake string # "user_details_service"
---@field ProjectName string   # "UserDetailsService"
---@field projectName string   # "userDetailsService"
--- The entity — the CRUD subject. S2: entity-named, not service-named.
---@field entity_name string   # "user-details"
---@field entity_snake string  # "user_details"
---@field EntityName string    # "UserDetails"
---@field entityName string    # "userDetails"
---@field solution string?     # "acme-platform" (when a solution is given)
--- Retiring aliases of the fields above (YP6M-3424) — kept while the hand-rolled suites convert
--- onto the shape harnesses. Same values, one derivation; do not author against them.
---@field PrefixName string    # deprecated → EntityName
---@field prefixName string    # deprecated → entityName
---@field prefix_kebab string  # deprecated → entity_name
---@field prefix_name string   # deprecated → entity_snake
---@field PascalFull string    # deprecated → ProjectName
---@field snake_full string    # deprecated → project_snake
---@field org_solution string? # deprecated → solution

---@class p6m.GrpcSurface
---@field package string      # flat "{project_snake}"
---@field service string      # "{ProjectName}"
---@field full_service string # "package.Service" as reflection reports it
---@field rpcs string[]       # Create/Get/List…s/Update/Delete {EntityName}
---@field entity string
---@field entity_fields string[]

---@class p6m.RestRoute
---@field method string
---@field path string
---@field status integer

---@class p6m.RestSurface
---@field base string         # "/api/v1/{entity-name}s"
---@field routes p6m.RestRoute[]
---@field entity_fields string[]

---@class p6m.GraphqlSurface
---@field type_name string    # "{EntityName}" (entity-named)
---@field queries string[]    # "{entityName}", "{entityName}s" — no get/list prefixes
---@field mutations string[]  # create/update/delete{EntityName}
---@field entity_fields string[] # camelCase at the boundary

local p6m = {}

--- The identity oracle. TAKES the two names an archetype was answered with and cases them; it
--- derives nothing — p6m-identity-library owns the one rule that defaults an entity off a project
--- name, and two implementations of it would drift. `entity` omitted means the shape has no domain
--- entity (overlay, basic), not "guess". Accepts any input shape ("User Details", "user-details").
---@param spec { project: string, entity: string?, solution: string? }
---@return p6m.Identity
function p6m.identity(spec) end

p6m.api = {}

--- Expected gRPC surface (S2) for an identity.
---@param id p6m.Identity
---@return p6m.GrpcSurface
function p6m.api.grpc_surface(id) end

--- Expected REST surface (S2) for an identity.
---@param id p6m.Identity
---@return p6m.RestSurface
function p6m.api.rest_surface(id) end

--- Expected GraphQL surface (S2) for an identity.
---@param id p6m.Identity
---@return p6m.GraphqlSurface
function p6m.api.graphql_surface(id) end

--- The platform env contract (S3): the var names every service must honor for a transport,
--- with the caller's concrete values merged in.
---@param id p6m.Identity
---@param transport "grpc"|"rest"|"graphql"
---@param values table<string, string>?
---@return table<string, string>
function p6m.env_contract(id, transport, values) end

---@class p6m.CiStack
---@field image string      # the toolchain image the commands run in
---@field commands string[] # the exact p6m-actions setup+build command sequence, in order

p6m.ci = {}

--- The CI command sequences (S10), per stack — the one place each rendered build.yaml's
--- setup/build steps are mirrored (p6m-actions pairs, or the community-action inline steps
--- golang/rust still run). Keys: "pnpm", "dotnet", "python", "java", "golang", "rust".
---@type table<string, p6m.CiStack>
p6m.ci.stacks = {}

--- The throwaway CI-parity Dockerfile text for a stack (S10): toolchain base, clean-render
--- context, one RUN per CI command. Pure — hermetically assertable.
---@param stack p6m.CiStack
---@param opts { image: string? }?
---@return string
function p6m.ci.dockerfile(stack, opts) end

------------------------------------------------------------------------------------------
-- p6m.empty — the retrofit overlay archetypes, E1–E8 (docs/standards.md §2b)
------------------------------------------------------------------------------------------

---@class p6m.OverlaySpec
---@field language string           # "rust" | "java" | "golang" | "python" | "typescript" | "dotnet"
---@field application string        # kebab: the image name, PlatformApplication name, CD directory
---@field application_snake string
---@field ApplicationName string
---@field solution string           # kebab solution slug — the namespace prefix
---@field registry string
---@field protocol string           # "REST" | "gRPC" | "GraphQL"
---@field service_port integer
---@field management_port integer
---@field persistence string
---@field cache string
---@field messaging string
---@field messaging_access string
---@field extras string[]           # paths beyond the common layer this archetype declares
---@field port_env_key string       # "SERVER_PORT" | "GRPC_PORT"
---@field port_protocol string      # "http" | "grpc"
---@field image_repository string   # "{registry}/{solution}/{application}"
---@field image string              # …":latest"
---@field required_answers table<string,any> # the three facts with no sane default (E2)
---@field answers table<string,any>          # required + the defaulted selections a variant exercises
---@field allowed string[]                   # E3's allowlist: platform layer + extras
---@field label string

p6m.empty = {}

--- E3: the COMPLETE set of paths an overlay may write. An allowlist, not a denylist of guessed
--- scaffolding names.
---@type string[]
p6m.empty.PLATFORM_LAYER = {}

--- The environments the manifests overlay, in promotion order.
---@type string[]
p6m.empty.ENVIRONMENTS = {}

--- E1: the overlay answer key and everything derived from it. `application` is the only name asked;
--- accepts any input shape. No prefix/suffix, no org × solution split, no author identity.
---@param o { language: string, application: string, solution: string, registry: string,
---           protocol: string?, service_port: integer?, management_port: integer?,
---           persistence: string?, cache: string?, messaging: string?, messaging_access: string?,
---           extras: string[]? }
---@return p6m.OverlaySpec
function p6m.empty.spec(o) end

--- `{solution}-{application}-{env}` — the namespace the platform reads solution + env back out of.
---@param s p6m.OverlaySpec
---@param env string
---@return string
function p6m.empty.namespace(s, env) end

--- The `resourceRequirements` the selected resources must produce, in manifest order (E6).
---@param s p6m.OverlaySpec
---@return { resourceType: string, resourceName: string, scope: string?, access: string? }[]
function p6m.empty.resource_requirements(s) end

--- The shared render fixture: one headless render with `defaults = false`, so a prompt outside the
--- tactical key errors instead of being papered over (E2).
---@param s p6m.OverlaySpec
---@param opts { source: string?, scope: any?, answers: table? }?
---@return prova.Fixture
function p6m.empty.render(s, opts) end

--- The paths a rendering intended to write, relative to its root and sorted (E3/E4's raw material).
---@param rendering prova.RenderResult
---@return string[]
function p6m.empty.written(rendering) end

p6m.empty.standards = {}

--- E3: the render is the platform servicing layer — all of it, nothing else, nothing at the repo
--- root but dotfiles, no leftover template markers.
---@param g any group builder
---@param project prova.Fixture
---@param s p6m.OverlaySpec
function p6m.empty.standards.layout(g, project, s) end

--- E6: the platform manifests say what the answers imply (env contract, image, ports, readiness,
--- resourceRequirements, per-environment namespaces).
---@param g any
---@param project prova.Fixture
---@param s p6m.OverlaySpec
function p6m.empty.standards.manifests(g, project, s) end

--- E5: the CI/CD wiring agrees with itself — every assertion spans two artifacts. `opts.cd_spec`
--- authors the three CD-dependent tests as open specs, for a language whose ci-library still stops
--- at build and so has no publish/dispatch step to be consistent with.
---@param g any
---@param project prova.Fixture
---@param s p6m.OverlaySpec
---@param opts { cd_spec: string? }?
function p6m.empty.standards.cicd(g, project, s, opts) end

--- E2: the prompt surface is the tactical minimum — a render from the required facts alone, plus
--- the declared composition surface for the defaulted prompts a render cannot observe.
---@param g any
---@param s p6m.OverlaySpec
---@param opts { source: string?, root: string?, catalog: string[]? }?
function p6m.empty.standards.prompt_surface(g, s, opts) end

--- E4: retrofit is additive and non-destructive — every pre-existing byte survives.
---@param g any
---@param s p6m.OverlaySpec
---@param opts { source: string?, legacy: table<string,string>?, hygiene: table<string,string>? }?
function p6m.empty.standards.retrofit(g, s, opts) end

--- E8: the rendered production image builds and the service starts over a default-shaped and a
--- divergent fixture app; nothing is copied out of the builder's /usr/local; a runtime_artifact the
--- build did not produce fails naming the answer; local and prd agree below the header.
--- A property of the archetype: invoke once, with any variant's spec. Docker-gated.
--- Adopting it also holds the acceptance CI lane to `must_run` docker, and fails when the
--- language has no fixtures (`opts.root`: the repo root, default ".").
---@param g any
---@param project prova.Fixture
---@param s p6m.OverlaySpec
---@param opts { source: string?, root: string? }?
function p6m.empty.standards.container_build(g, project, s, opts) end

--- E8's CI guarantee: does the lane the acceptance workflow runs (its profile, else [run])
--- `must_run` docker? Returns the verdict and a reason naming the lane.
---@param manifest table decoded prova.toml
---@param workflow table decoded .github/workflows/acceptance.yaml
---@return boolean ok, string why
function p6m.empty.ci_guarantees_docker(manifest, workflow) end

--- E8's fixture catalog for a language: exactly one default-shaped app, the rest divergent.
---@param language string
---@return { name: string, dir: string, divergent: string|nil, answers: table }[]
function p6m.empty.fixtures(language) end

--- The `COPY --from=<stage> /usr/local/...` lines of a Dockerfile (E8's static bar).
---@param dockerfile string
---@return string[]
function p6m.copies_from_usr_local(dockerfile) end

--- E7: the archetype repo's own suite + CI hygiene. The released-tag bar is a standing REMINDER
--- (tag `p6m-pin`): DUE while the p6m pin rides a moving ref, silent on a released tag; heed it
--- (`--heed=p6m-pin`) when the iteration window closes.
---@param g any
---@param opts { root: string? }?
function p6m.empty.standards.hygiene(g, opts) end

--- Everything that is a function of ONE answer set (E3–E6): invoke per variant.
---@param g any
---@param project prova.Fixture
---@param s p6m.OverlaySpec
---@param opts { source: string?, legacy: table<string,string>?, hygiene: table<string,string>?,
---              cd_spec: string? }?
function p6m.empty.standards.rendering(g, project, s, opts) end

--- Everything that is a property of the ARCHETYPE REPO rather than of a variant (E2, E7): invoke
--- once, whatever the variant count.
---@param g any
---@param s p6m.OverlaySpec
---@param opts { source: string?, root: string?, catalog: string[]? }?
function p6m.empty.standards.archetype(g, s, opts) end

--- E7's released-tag bar as a standing REMINDER (tag `p6m-pin`): DUE while the p6m pin rides a
--- moving ref, silent on a released tag. Call once at FILE ROOT, beside — never inside — a group.
---@param opts { root: string? }?
function p6m.pin_reminder(opts) end

-- p6m.service — the transport-neutral half of every transport contract (YP6M-5209). The rules
-- that read the manifest, Dockerfile, workflows, deploy loop or management port, implemented once
-- and called by p6m.rest and p6m.grpc with their descriptor. docs/design/transports/grpc.md,
-- "The shared boundary".

---@class p6m.Transport
---@field name string            # claim prefix: "rest" | "grpc"
---@field label string           # test-name prefix: "REST" | "gRPC"
---@field doc string             # where the claims live, e.g. "docs/design/transports/grpc.md"
---@field port_env string        # the service-port variable: "SERVER_PORT" | "GRPC_PORT"
---@field port_protocol string?  # the protocol the service port is published with, when checked
---@field deploy_hour integer    # UTC hour the weekly deploy loop starts

p6m.service = {}
---@type table<string, p6m.Transport>
p6m.service.TRANSPORTS = {}
---@type table<string, p6m.RestLanguage>
p6m.service.LANGUAGES = {}
---@type string[]
p6m.service.DEPLOY_STEPS = {}
---@type string
p6m.service.DEPLOY_PACKAGE = ""
---@type table<string, integer>
p6m.service.DEPLOY_WEEKDAYS = {}
---@type string
p6m.service.DEPLOY_CONCURRENCY = "e2e-deploy-loop"
---@type string
p6m.service.DEPLOY_SWITCH = "deploy-loop"
--- Management-port probes: `health`, `management_port`, each `(sut) -> findings`.
---@type table<string, fun(sut: table): string[]>
p6m.service.probes = {}
--- Neutral rules by name (no transport prefix): `(root, { transport, spec?, language? }) -> findings`.
---@type table<string, fun(root: string, o: { transport: string|p6m.Transport, spec: table?, language: any? }): string[]>
p6m.service.checks = {}
---@param transport string|p6m.Transport
---@return p6m.Transport
function p6m.service.transport(transport) end
--- `p6m:<doc>#<name>-deploy-loop-live`.
---@param transport string|p6m.Transport
---@return string
function p6m.service.live_claim(transport) end
---@param language string|p6m.RestLanguage
---@return p6m.RestLanguage
function p6m.service.language(language) end
---@return string[] findings
function p6m.service.graceful_stop(t, sut) end
function p6m.service.deploy_loop_live(t) end
--- Register one test covering `<doc>#<name>-<rule>`; `fn(t)` answers findings.
function p6m.service.test(g, transport, name, rule, fn) end
function p6m.service.runtime(g, transport, sut_fixture, project_fixture, spec) end
function p6m.service.ci(g, transport, project_fixture, spec, language) end
function p6m.service.deploy_loop(g, transport, root, language) end

-- p6m.rest — the REST transport contract (docs/design/transports/rest.md, YP6M-5208)

---@class p6m.RestLanguage
---@field setup string      # the setup action, e.g. "p6m-actions/dotnet-setup@v1"
---@field cut_tag string    # the cut-tag action
---@field build string      # the build action
---@field build_with table<string, any>? # build inputs the contract requires (tests on)
---@field deploy_weekday integer? # the deploy loop's weekly night, cron day (1 = Monday)

p6m.rest = {}
---@type table<string, p6m.RestLanguage>
p6m.rest.LANGUAGES = {}
---@type string[]
p6m.rest.DEPLOY_STEPS = {}
---@type string
p6m.rest.DEPLOY_PACKAGE = ""
--- The deploy loop's night per language, as a cron day (1 = Monday … 6 = Saturday).
---@type table<string, integer>
p6m.rest.DEPLOY_WEEKDAYS = {}
---@type integer
p6m.rest.DEPLOY_HOUR = 6
---@type string
p6m.rest.DEPLOY_CONCURRENCY = "e2e-deploy-loop"
---@type string
p6m.rest.DEPLOY_SWITCH = "deploy-loop"
---@type string
p6m.rest.LIVE_CLAIM = ""
--- Live probes by claim id: `(sut) -> findings`.
---@type table<string, fun(sut: table): string[]>
p6m.rest.probes = {}
--- Hermetic checks by claim id: `(root, spec?, language?) -> findings`.
---@type table<string, fun(root: string, spec: table?, language: p6m.RestLanguage?): string[]>
p6m.rest.checks = {}

--- A language's row: a key of `p6m.rest.LANGUAGES`, or a row passed through. Errors by name.
---@param language string|p6m.RestLanguage
---@return p6m.RestLanguage
function p6m.rest.language(language) end

--- Boot a second container from the sut's image and env, SIGTERM it, read the exit code.
---@param t any
---@param sut { image: string, env: table<string,string>, network: string? }
---@return string[] findings
function p6m.rest.graceful_stop(t, sut) end

--- The deploy loop's live half in this package: always raises (its proof is switch-gated).
function p6m.rest.deploy_loop_live(t) end

--- §1 API probes against a booted REST sut (persistence selected).
function p6m.rest.api(g, sut_fixture) end
--- §2 runtime contract: the live sut plus the rendered manifest and Dockerfile.
function p6m.rest.runtime(g, sut_fixture, project_fixture, spec) end
--- §3 the rendered CI's shape.
---@param language string|p6m.RestLanguage
function p6m.rest.ci(g, project_fixture, spec, language) end
--- §4 the deploy loop, on the archetype repository: on demand, scheduled, the suite, the gate.
---@param root string?
---@param language string|p6m.RestLanguage
function p6m.rest.deploy_loop(g, root, language) end
--- The whole REST contract in one call.
---@param o { language: string|p6m.RestLanguage, spec: table, sut: any, project: any, root: string? }
function p6m.rest.contract(g, o) end

-- p6m.grpc — the gRPC transport contract (docs/design/transports/grpc.md, YP6M-5209). Its own
-- rpc, health and reflection probes, plus p6m.service under the gRPC descriptor.

p6m.grpc = {}
---@type table<string, p6m.RestLanguage>
p6m.grpc.LANGUAGES = {}
---@type string[]
p6m.grpc.DEPLOY_STEPS = {}
---@type string
p6m.grpc.DEPLOY_PACKAGE = ""
---@type table<string, integer>
p6m.grpc.DEPLOY_WEEKDAYS = {}
---@type integer
p6m.grpc.DEPLOY_HOUR = 8
---@type string
p6m.grpc.DEPLOY_CONCURRENCY = "e2e-deploy-loop"
---@type string
p6m.grpc.DEPLOY_SWITCH = "deploy-loop"
---@type string
p6m.grpc.LIVE_CLAIM = ""
--- Live probes by claim id: `(sut) -> findings`. The sut needs `id`, `api` (a grpc.client),
--- `service_url` ("host:port") and `management` (an http client).
---@type table<string, fun(sut: table): string[]>
p6m.grpc.probes = {}
--- Hermetic checks by claim id: `(root, spec?, language?) -> findings`.
---@type table<string, fun(root: string, spec: table?, language: any?): string[]>
p6m.grpc.checks = {}
---@param language string|p6m.RestLanguage
---@return p6m.RestLanguage
function p6m.grpc.language(language) end
---@return string[] findings
function p6m.grpc.graceful_stop(t, sut) end
function p6m.grpc.deploy_loop_live(t) end
--- §1 API probes against a booted gRPC sut (persistence selected).
function p6m.grpc.api(g, sut_fixture) end
--- §2 runtime contract.
function p6m.grpc.runtime(g, sut_fixture, project_fixture, spec) end
--- §3 the rendered CI's shape.
function p6m.grpc.ci(g, project_fixture, spec, language) end
--- §4 the deploy loop, on the archetype repository.
function p6m.grpc.deploy_loop(g, root, language) end
--- The whole gRPC contract in one call.
---@param o { language: string|p6m.RestLanguage, spec: table, sut: any, project: any, root: string? }
function p6m.grpc.contract(g, o) end

return p6m
