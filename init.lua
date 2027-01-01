-- prova-p6m-standards — p6m platform standards as executable proofs.
--
-- One parameterized suite every p6m service archetype must pass, so that services rendered from
-- the same answers are indistinguishable at the API and at runtime, regardless of language. The
-- spec is docs/standards.md (S1–S10); this module is its oracle: every expectation is a pure
-- function of the ANSWER KEY given to the archetype — never of the language.
--
--   local p6m = require("p6m")
--   local id  = p6m.identity{ project = "user-details-service", entity = "user-details" }
--   id.ProjectName       -- "UserDetailsService"  (repo, image, gRPC service)
--   id.EntityName        -- "UserDetails"         (the CRUD subject)
--   p6m.api.rest_surface(id).base   -- "/api/v1/user-detailss"
--
-- Layered so the hermetic core (identity + api surfaces) needs nothing but Lua; the live layers
-- (sut fixture, standards suites) come in on top and need only Docker.

local p6m = {}

-- ── S1: identity — the casing oracle ────────────────────────────────────────────────────────────

--- Split a human name into lowercase word tokens. Accepts any of the shapes a prompt answer or a
--- derived key can arrive in: "User Details", "user-details", "user_details", "UserDetails".
local function tokens(s)
  s = tostring(s)
  local words = {}
  -- Separate camel humps first so "UserDetails" tokenizes like "User Details".
  s = s:gsub("(%l)(%u)", "%1 %2")
  for w in s:gmatch("%w+") do
    words[#words + 1] = w:lower()
  end
  return words
end

local function cap(w)
  return (w:gsub("^%l", string.upper))
end

local function pascal(ws)
  local out = {}
  for _, w in ipairs(ws) do
    out[#out + 1] = cap(w)
  end
  return table.concat(out)
end

local function camel(ws)
  local p = pascal(ws)
  return (p:gsub("^%u", string.lower))
end

local function joined(ws, sep)
  return table.concat(ws, sep)
end

--- The identity every standard is stated in terms of (S1): every cased variant of the two names
--- an archetype is answered with, and nothing else.
---
--- THE ORACLE TAKES; IT DOES NOT DERIVE. `project` and `entity` are both explicit inputs, because
--- the p6m identity surface has exactly one implementation — `p6m-identity-library`, which owns
--- the rule that defaults an entity off a project name — and a prompt library and an oracle that
--- each derive the same names is a drift machine. Pass this the SAME values you answered the
--- render with; `p6m.spec{}`-style shape harnesses do that structurally, which is why a suite
--- should build its identity through one rather than by hand.
---
--- `entity` therefore defaults to `project` rather than re-implementing the strip: an omitted
--- entity means "this shape has no domain entity" (the overlay and basic archetypes), never
--- "guess what the library would have done".
---
--- Casing is archetect's own inflection engine by way of `prova.str`, so a name cased here and a
--- name cased by a template agree by construction.
---
---@param spec { project: string, entity: string?, solution: string? }
function p6m.identity(spec)
  assert(type(spec) == "table" and spec.project,
    "p6m.identity requires { project = ... } — the project name the archetype was answered with")
  assert(spec.prefix == nil and spec.suffix == nil,
    "p6m.identity no longer takes prefix/suffix (S1, YP6M-3424): pass { project = \"billing-service\""
    .. ", entity = \"billing\" }. prefix x suffix was one name doing two jobs — the project name and"
    .. " the CRUD entity — and they are separate answers now.")

  local proj = tokens(spec.project)
  local ent = tokens(spec.entity or spec.project)

  local id = {
    -- The raw answers, echoed so a suite can round-trip them straight into an archetect render
    -- without restating them — the render and the expectation then cannot disagree.
    answers = {
      project_name = spec.project,
      entity_name = spec.entity or spec.project,
    },

    -- The project: repo, directory, container image, PlatformApplication, Tilt resource,
    -- OTEL_SERVICE_NAME, and the gRPC service name.
    --
    -- NOTE the spelling trap: `project_name` here is KEBAB, because that is what the repo and
    -- image are actually called. Archetect's key of the same name expands to SNAKE. The snake form
    -- is `project_snake` — never reach for `project_name` expecting `billing_service`.
    project_name = joined(proj, "-"),
    project_snake = joined(proj, "_"),
    ProjectName = pascal(proj),
    projectName = camel(proj),

    -- The entity: the CRUD subject. S2 fixes it as entity-named, not service-named — a
    -- `billing-service` exposes `/api/v1/billings`, type `Billing`, rpc `CreateBilling`.
    entity_name = joined(ent, "-"),
    entity_snake = joined(ent, "_"),
    EntityName = pascal(ent),
    entityName = camel(ent),
  }

  if spec.solution then
    id.solution = joined(tokens(spec.solution), "-")
  end

  -- ── Retiring vocabulary (YP6M-3424) ───────────────────────────────────────────────────────────
  -- Twenty-one hand-rolled suites still read these. They are ALIASES of the fields above, computed
  -- once from one input — a rename with a transition window, not a second derivation. They go with
  -- the last suite that reads them, which is the shape-harness work; the reminder below carries it.
  id.PrefixName  = id.EntityName
  id.prefixName  = id.entityName
  id.prefix_kebab = id.entity_name
  id.prefix_name = id.entity_snake
  id.PascalFull  = id.ProjectName
  id.snake_full  = id.project_snake
  id.org_solution = id.solution

  return id
end

--- Whether a log line parses as a JSON object. `prova.parse.json` does NOT exist on any engine
--- (checked against released v0.11.0 and a source build) — it was reached through `pcall`, which
--- swallowed the nil and reported "not JSON" for every line ever inspected. That broke S4 in both
--- directions at once: "logs are structured JSON lines" could never pass, and "the flag is read"
--- passed vacuously because every line counted as non-JSON. `json.decode` is stable on both.
local function is_json_object(line)
  local ok, v = pcall(json.decode, line)
  return ok and type(v) == "table"
end
p6m.is_json_object = is_json_object

-- ── S2: the API surfaces — expectations per transport ───────────────────────────────────────────

p6m.api = {}

--- Expected gRPC surface: flat package `{project_name}`, service `{PrefixName}{SuffixName}`,
--- full CRUD rpcs named from the entity (`{PrefixName}`), naive-plural List. `messages` pins the
--- request/response shapes — the drift the survey found lives there as much as in rpc names.
function p6m.api.grpc_surface(id)
  local P = id.EntityName
  return {
    package = id.project_snake,
    service = id.ProjectName,
    -- fully-qualified name as reflection reports it
    full_service = id.project_snake .. "." .. id.ProjectName,
    rpcs = {
      "Create" .. P,
      "Get" .. P,
      "List" .. P .. "s",
      "Update" .. P,
      "Delete" .. P,
    },
    messages = {
      entity = { name = P, fields = { "id", "display_name" } },
      create_request = { name = "Create" .. P .. "Request", fields = { "display_name" } },
      get_request = { name = "Get" .. P .. "Request", fields = { "id" } },
      list_request = { name = "List" .. P .. "sRequest", fields = {} },
      list_response = { name = "List" .. P .. "sResponse", fields = { "items" } },
      update_request = { name = "Update" .. P .. "Request", fields = { "id", "display_name" } },
      delete_request = { name = "Delete" .. P .. "Request", fields = { "id" } },
      delete_response = { name = "Delete" .. P .. "Response", fields = {} },
    },
    entity = P,
    entity_fields = { "id", "display_name" },
  }
end

--- Expected REST surface: `/api/v1/{prefix-name}s`, five routes with standard status semantics.
function p6m.api.rest_surface(id)
  local base = "/api/v1/" .. id.entity_name .. "s"
  return {
    base = base,
    routes = {
      { method = "POST", path = base, status = 201 },
      { method = "GET", path = base, status = 200 },
      { method = "GET", path = base .. "/{id}", status = 200 },
      { method = "PUT", path = base .. "/{id}", status = 200 },
      { method = "DELETE", path = base .. "/{id}", status = 204 },
    },
    entity_fields = { "id", "display_name" },
  }
end

--- Expected GraphQL surface: entity-named type `{PrefixName}`, prefix-free query fields,
--- create/update/delete mutations. Served at /graphql on the service port.
function p6m.api.graphql_surface(id)
  local P, c = id.EntityName, id.entityName
  return {
    type_name = P,
    queries = { c, c .. "s" },
    mutations = { "create" .. P, "update" .. P, "delete" .. P },
    entity_fields = { "id", "displayName" }, -- GraphQL surfaces camelCase at the boundary
  }
end

-- ── S3: the environment contract (what the platform manifests inject) ───────────────────────────

--- The env var NAMES every service must honor, per transport, with the values the caller chooses
--- merged in. The sut fixture boots with shifted port values to prove the service reads them.
function p6m.env_contract(id, transport, values)
  local env = {
    LOGGING_STRUCTURED = "true",
    OTEL_SERVICE_NAME = id.project_name,
  }
  env[transport == "grpc" and "GRPC_PORT" or "SERVER_PORT"] = nil -- named by the contract; value from caller
  for k, v in pairs(values or {}) do
    env[k] = v
  end
  return env
end

-- ── S8: the containerized SUT ───────────────────────────────────────────────────────────────────

-- In-container ports. Deliberately NOT the render defaults (8080/8081): the service only becomes
-- reachable if it actually READS the injected env (S3) — a service that ignores SERVER_PORT and
-- listens on its baked default never answers readiness, and that is the proof.
p6m.SERVICE_PORT = 18080
p6m.MANAGEMENT_PORT = 18081

--- Build a rendered service's own Dockerfile — the PRODUCTION one by default, because that is
--- the artifact CI publishes and the platform deploys; proving `local` only proves the dev inner
--- loop — and boot it as a container on the topology network, wired per the platform env
--- contract. Call INSIDE a `prova.topology` factory (it uses `ctx.network` implicitly via the
--- resource layer). `spec.dockerfile` overrides (e.g. ".platform/docker/local/Dockerfile").
---
--- Ordering matters cold: the image is built FIRST, before any resource with a readiness clock is
--- provisioned — a cold image build can saturate the machine long enough to blow a sibling DB's
--- readiness deadline.
---
---@param ctx any prova context (inside a topology factory)
---@param spec { root: string, id: table, transport: "grpc"|"rest"|"graphql",
---              db: table?, env: table<string,string>?, timeout: string? }
---   `root`: the rendered project directory (holding .platform/docker/). `db`: a resource recipe
---   namespace (e.g. `require("postgres")`) — provisioned here, after the build, auto-joining the
---   network. `env`: extra vars merged over the contract.
function p6m.sut(ctx, spec)
  local id, transport = spec.id, spec.transport
  local port_key = transport == "grpc" and "GRPC_PORT" or "SERVER_PORT"

  local image = docker.build{
    context = spec.root,
    dockerfile = spec.dockerfile or ".platform/docker/prd/Dockerfile",
  }

  -- Alias the DB uniquely per SUT: concurrent topologies otherwise share the recipe's default
  -- alias ("postgres"), and DNS on interleaved networks can hand one SUT its sibling's database.
  local db = spec.db and spec.db.container(ctx, { alias = id.project_name .. "-db" }) or nil

  local env = p6m.env_contract(id, transport, {
    [port_key] = tostring(p6m.SERVICE_PORT),
    MANAGEMENT_PORT = tostring(p6m.MANAGEMENT_PORT),
  })
  if db then
    env.DB_HOST = db.network.host
    env.DB_PORT = tostring(db.network.port)
    env.DB_USERNAME = "prova"
    env.DB_PASSWORD = "prova"
    env.DB_DBNAME = "prova"
  end
  for k, v in pairs(spec.env or {}) do
    env[k] = v
  end

  local app = prova.containerized{
    name = id.project_name,
    image = image,
    ports = { p6m.SERVICE_PORT, p6m.MANAGEMENT_PORT },
    env = env,
    timeout = spec.timeout or "120s",
    url = function(hp)
      return (transport == "grpc" and "" or "http://") .. "127.0.0.1:" .. hp
    end,
  }.container(ctx)

  local mgmt_port = app.container:host_port(p6m.MANAGEMENT_PORT)
  local management_url = "http://127.0.0.1:" .. mgmt_port

  -- Readiness on the MANAGEMENT port (S5) — reachable only if MANAGEMENT_PORT was honored (S3).
  http.wait_for(management_url .. "/health/readiness", { timeout = spec.timeout or "120s" })

  -- S4's other half: the flag must be READ, not merely defined. Boot a sibling from the SAME
  -- image with LOGGING_STRUCTURED=false and keep its logs — a service that is always-JSON
  -- regardless of the flag fails the runtime suite's plain-mode assertion. Skippable via
  -- `check_logging_toggle = false` for callers that only need the primary SUT.
  local plain_logs
  if spec.check_logging_toggle ~= false then
    local plain_env = {}
    for k, v in pairs(env) do
      plain_env[k] = v
    end
    plain_env.LOGGING_STRUCTURED = "false"
    local plain = prova.containerized{
      name = id.project_name .. "-plainlog",
      image = image,
      ports = { p6m.SERVICE_PORT, p6m.MANAGEMENT_PORT },
      env = plain_env,
      timeout = spec.timeout or "120s",
      url = function(hp)
        return "http://127.0.0.1:" .. hp
      end,
    }.container(ctx)
    http.wait_for(
      "http://127.0.0.1:" .. plain.container:host_port(p6m.MANAGEMENT_PORT) .. "/health/readiness",
      { timeout = spec.timeout or "120s" }
    )
    -- Async log transports (e.g. pino-pretty's worker thread) can lag readiness: give plain-mode
    -- output a bounded window to flush a non-JSON line before snapshotting. If none ever appears,
    -- keep the final snapshot — the runtime suite makes the actual judgment (and fails honestly).
    local function has_non_json(logs)
      for line in logs:gmatch("[^\r\n]+") do
        if not is_json_object(line) then return true end
      end
      return false
    end
    plain_logs = plain.container:logs()
    if not has_non_json(plain_logs) then
      pcall(prova.retry, function()
        plain_logs = plain.container:logs()
        assert(has_non_json(plain_logs), "no non-JSON plain-mode line flushed yet")
      end, { timeout = "10s", every = "500ms" })
    end
  end

  local api
  if transport == "rest" then
    api = http.client{ base_url = app.url }
  elseif transport == "grpc" then
    api = grpc.client(app.url)
  elseif transport == "graphql" then
    api = graphql.client{ url = app.url .. "/graphql" }
  else
    error("p6m.sut: unknown transport " .. tostring(transport))
  end

  return {
    id = id,
    transport = transport,
    api = api,
    management = http.client{ base_url = management_url },
    db = db,
    container = app.container,
    service_url = app.url,
    management_url = management_url,
    plain_logs = plain_logs,
    -- What a second boot of the same service needs (the REST contract's SIGTERM proof): the
    -- built image, the env it booted with, and the topology network its DB answers on.
    image = image,
    env = env,
    network = ctx.network and ctx.network.name or nil,
  }
end

-- ── The one CRUD script, per transport ──────────────────────────────────────────────────────────
-- Normalized operations so S2 is ONE semantic script everywhere. Each returns
-- `{ status_ok: boolean, not_found: boolean?, id: string?, display_name: string? }`.

local drivers = {}

drivers.rest = function(sut)
  local surface = p6m.api.rest_surface(sut.id)
  local base = surface.base
  local function norm(res, expect_status)
    local ok = res.status == expect_status
    local body = ok and res.status ~= 204 and res:json() or nil
    return {
      status_ok = ok,
      not_found = res.status == 404,
      id = body and body.id,
      display_name = body and body.displayName,
      items = body and body.items or body, -- list endpoints: bare array or { items = [...] }
    }
  end
  return {
    create = function(name) return norm(sut.api:post(base, { json = { displayName = name } }), 201) end,
    get = function(rid) return norm(sut.api:get(base .. "/" .. rid), 200) end,
    list = function() return norm(sut.api:get(base), 200) end,
    update = function(rid, name)
      return norm(sut.api:put(base .. "/" .. rid, { json = { displayName = name } }), 200)
    end,
    delete = function(rid) return norm(sut.api:delete(base .. "/" .. rid), 204) end,
    get_missing = function(rid) return norm(sut.api:get(base .. "/" .. rid), 200) end,
  }
end

drivers.grpc = function(sut)
  local surface = p6m.api.grpc_surface(sut.id)
  local S = surface.full_service
  local function norm(st)
    local e = st.response
    -- entity may be the response itself or nested (List); callers pick fields they need
    return {
      status_ok = st.ok,
      not_found = st.code == "NotFound",
      id = e and e.id,
      display_name = e and e.display_name,
      items = e and e.items,
    }
  end
  local rpc = surface.rpcs -- Create, Get, List, Update, Delete in order
  return {
    create = function(name) return norm(sut.api:call_status(S .. "/" .. rpc[1], { display_name = name })) end,
    get = function(rid) return norm(sut.api:call_status(S .. "/" .. rpc[2], { id = rid })) end,
    list = function() return norm(sut.api:call_status(S .. "/" .. rpc[3], {})) end,
    update = function(rid, name)
      return norm(sut.api:call_status(S .. "/" .. rpc[4], { id = rid, display_name = name }))
    end,
    delete = function(rid) return norm(sut.api:call_status(S .. "/" .. rpc[5], { id = rid })) end,
    get_missing = function(rid) return norm(sut.api:call_status(S .. "/" .. rpc[2], { id = rid })) end,
  }
end

drivers.graphql = function(sut)
  local s = p6m.api.graphql_surface(sut.id)
  local one, many = s.queries[1], s.queries[2]
  local sel = "{ id displayName }"
  local function norm(res, field)
    local node = res.data and res.data[field]
    return {
      status_ok = res.errors == nil and node ~= nil,
      not_found = node == nil or node == false,
      id = type(node) == "table" and node.id or nil,
      display_name = type(node) == "table" and node.displayName or nil,
      items = type(node) == "table" and node[1] ~= nil and node or nil,
    }
  end
  return {
    create = function(name)
      return norm(sut.api:execute(
        "mutation($n: String!) { " .. s.mutations[1] .. "(displayName: $n) " .. sel .. " }",
        { n = name }), s.mutations[1])
    end,
    get = function(rid)
      return norm(sut.api:execute(
        "query($i: ID!) { " .. one .. "(id: $i) " .. sel .. " }", { i = rid }), one)
    end,
    list = function()
      return norm(sut.api:execute("query { " .. many .. " " .. sel .. " }"), many)
    end,
    update = function(rid, name)
      return norm(sut.api:execute(
        "mutation($i: ID!, $n: String!) { " .. s.mutations[2] .. "(id: $i, displayName: $n) " .. sel .. " }",
        { i = rid, n = name }), s.mutations[2])
    end,
    delete = function(rid)
      local res = sut.api:execute(
        "mutation($i: ID!) { " .. s.mutations[3] .. "(id: $i) }", { i = rid })
      return { status_ok = res.errors == nil and res.data and res.data[s.mutations[3]] ~= false }
    end,
    get_missing = function(rid)
      return norm(sut.api:execute(
        "query($i: ID!) { " .. one .. "(id: $i) " .. sel .. " }", { i = rid }), one)
    end,
  }
end

--- The transport driver for a booted sut — the normalized CRUD operations S2 asserts through.
function p6m.driver(sut)
  return assert(drivers[sut.transport], "no driver for " .. tostring(sut.transport))(sut)
end

-- ── S10: CI parity — the rendered project's own CI commands, from a clean render ────────────────

p6m.ci = {}

--- rendered-actions-resolve: does `owner/repo@ref` exist on its host? One `git ls-remote` per
--- unique ref per RUN (cached in-process — the same refs render in every variant), asked of tags
--- AND heads so a branch pin resolves too. The lesson (2026-09-03): a pin's SPELLING can be held
--- hermetically, but only the host knows whether the tag exists — promote.yaml shipped fleet-wide
--- against p6m-actions/release-promote-to-environment@v1 while that repo had zero tags.
---@param repo string # "owner/name"
---@param ref string  # the pin after `@`
---@return boolean
local resolved_action_refs = {}

-- Deliberately UNAUTHENTICATED (credential helpers off): the consumer of record is a rendered
-- project's runner in a CUSTOMER org, which holds no p6m credentials — "resolves" means the ref
-- exists AND the repo is visible to that consumer. An authenticated probe would bless what the
-- fleet cannot use: release-promote-to-environment sat `internal` while every sibling was
-- public (measured 2026-09-03, the same incident that shipped promote.yaml against its missing
-- v1), and a dev machine's ambient credentials saw it fine — which is exactly how the gap hid.
local function git_ls_remote(repo, refspecs)
  return shell.run({
    "git", "-c", "credential.helper=", "ls-remote",
    "https://github.com/" .. repo .. ".git",
    refspecs[1], refspecs[2] or refspecs[1],
  }, { timeout = "30s", env = { GIT_TERMINAL_PROMPT = "0" } })
end

function p6m.ci.action_ref_resolves(repo, ref)
  local key = repo .. "@" .. ref
  if resolved_action_refs[key] == nil then
    local r = git_ls_remote(repo, { "refs/tags/" .. ref, "refs/heads/" .. ref })
    resolved_action_refs[key] = r.code == 0 and type(r.stdout) == "string" and r.stdout:find("%S") ~= nil
  end
  return resolved_action_refs[key]
end

--- Can this environment reach github.com at all? A canary against a public repo known to exist
--- (repository-release — the release machinery itself); cached per run. Proofs gate on this and
--- SKIP where it is false: with no network, "does the ref resolve" has no honest answer either
--- way, and a false FAIL teaches the wrong lesson.
---@return boolean
local actions_host_reachable_verdict = nil
function p6m.ci.actions_host_reachable()
  if actions_host_reachable_verdict == nil then
    local r = git_ls_remote("p6m-actions/repository-release", { "HEAD" })
    actions_host_reachable_verdict = r.code == 0 and type(r.stdout) == "string" and r.stdout:find("%S") ~= nil
  end
  return actions_host_reachable_verdict
end

--- The command sequences the rendered projects' CI pipelines run (the `p6m-actions` setup +
--- build steps), per stack — mirrored HERE and nowhere else, so when an action changes this
--- table is the one place to follow. Conditional steps keep the action's own guard verbatim
--- (parity means failing exactly where CI would fail, skipping exactly where CI would skip).
--- Reporting-only flags (trx loggers, results directories) are dropped: they can't change
--- pass/fail, and S10 proves the command path, not the reporting.
p6m.ci.stacks = {
  -- js-pnpm-setup@v1 + js-pnpm-build@v1
  pnpm = {
    image = "node:22",
    commands = {
      "npm install -g pnpm",
      "pnpm install",
      [[if grep -q '"lint":' package.json; then pnpm lint; else echo "no lint script"; fi]],
      [[if grep -q '"test":' package.json; then pnpm test; else echo "no test script"; fi]],
      [[if grep -q '"build":' package.json; then pnpm build; else echo "no build script"; fi]],
    },
  },
  -- dotnet-setup@v1 + dotnet-build@v1 (Release, tests on — the rendered build.yaml's shape)
  dotnet = {
    image = "mcr.microsoft.com/dotnet/sdk:9.0",
    commands = {
      "dotnet restore . --verbosity minimal",
      "dotnet build . --configuration Release --no-restore --verbosity minimal",
      "dotnet test . --configuration Release --no-build --verbosity minimal",
    },
  },
  -- python-uv-setup@v1 + python-uv-build@v1 (uv preinstalled in the image — the setup action's
  -- curl-install, resolved). The repository-login step is credentialed and publish-facing; the
  -- always-run path proven here resolves from public PyPI, like a fresh contributor's clone.
  python = {
    image = "ghcr.io/astral-sh/uv:python3.12-bookworm",
    commands = {
      "uv sync",
      [[if grep -q '\[tool\.ruff\]' pyproject.toml; then uv run ruff check; else echo "no ruff config"; fi]],
      [[if grep -q '\[tool\.pytest\]' pyproject.toml || find . -name 'test_*.py' -o -name '*_test.py' | grep -q .; then uv run pytest; else echo "no tests"; fi]],
      "uv build",
    },
  },
  -- java-maven-setup@v1 + java-maven-build@v1, whose invocation the rendered build.yaml overrides
  -- to a bare verify (run-test "false", build-command "mvn verify --no-transfer-progress").
  java = {
    image = "maven:3-eclipse-temurin-21",
    commands = {
      "mvn verify --no-transfer-progress",
    },
  },
  -- golang-setup@v1 + golang-build@v1 (created 2026-07-27; golang was the last ecosystem with no
  -- p6m-actions trio, which is why this stack used to mirror community actions). The commands are
  -- unchanged by that convergence — they moved from the rendered workflow into golang-build, which
  -- is where S10 says they belong: two guarded codegen steps for code that is imported but never
  -- rendered — protoc gen/ for gRPC BEFORE tidy (protoc is standalone, and tidy must see gen/),
  -- gqlgen for GraphQL AFTER tidy (it is a Go tool, so its dep must resolve first). tidy first
  -- materializes go.sum (a fresh render ships none). gofmt and vet are the config-free,
  -- toolchain-native gates, matching what rust (fmt + clippy) and python (ruff) already run.
  -- golangci-lint stays out of both: it is a third-party meta-linter whose enabled set moves
  -- between its own releases, so a repo that passes today would fail on a version bump it never
  -- asked for.
  --
  -- Mirror status (2026-07-27): golang-build's gofmt/vet defaults are on a PR
  -- (p6m-actions/golang-build#YP6M-3172), because that org now requires one for main. Until it
  -- merges this stack is deliberately STRICTER than the rendered CI rather than looser — the
  -- archetypes were made gofmt-clean first, so it passes today and holds the line against
  -- regression while the action catches up. If that PR is rejected, drop these two commands.
  --
  -- The gofmt line is a guard, not a bare command, because `gofmt -l` reports misformatted files on
  -- stdout and still EXITS 0 — a bare `gofmt -l .` in a RUN layer always "succeeds" and would prove
  -- nothing. The action makes the same distinction.
  golang = {
    image = "golang:1.23",
    commands = {
      "if [ -d proto ]; then apt-get update && apt-get install -y protobuf-compiler"
        .. " && go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.5"
        .. " && go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@v1.5.1"
        .. " && mkdir -p gen && protoc -I proto"
        .. " --go_out=gen --go_opt=paths=source_relative"
        .. " --go-grpc_out=gen --go-grpc_opt=paths=source_relative"
        .. " $(find proto -name '*.proto'); fi",
      "go mod tidy",
      "if [ -f gqlgen.yml ]; then go run github.com/99designs/gqlgen generate && go mod tidy; fi",
      [[if [ -n "$(gofmt -l .)" ]; then echo "misformatted:"; gofmt -l .; exit 1; fi]],
      "go vet ./...",
      "go build ./...",
      "go test ./...",
    },
  },
  -- rust-setup@v1 + rust-build@v1 defaults (format-check, lint, test, build — all on), per the
  -- converged rust-ci-library#dev pipeline. protoc first: prost/tonic build scripts need it and
  -- neither rust-setup nor the runner image provides it (S10's rust catch — the workflow now
  -- installs it too; the image ships clippy/rustfmt with its stable toolchain).
  rust = {
    image = "rust:1",
    commands = {
      -- environment the runner's rust-setup provides: fmt/clippy components (the rust:1 image
      -- ships the bare toolchain) and protoc (S10's rust catch — nothing on the runner had it)
      "rustup component add rustfmt clippy",
      "apt-get update && apt-get install -y protobuf-compiler",
      "cargo fmt -- --check",
      "cargo clippy -- -D warnings",
      "cargo test",
      "cargo build",
    },
  },
}

--- The throwaway CI-parity Dockerfile for a stack: toolchain base, clean-render context, one
--- RUN per CI command — so `docker.build` success IS "the CI command sequence succeeds on a
--- fresh clone", and a failure names the exact command that broke, layer-cached up to it.
--- Pure text so the hermetic self-suite can hold it; `ci_parity` writes and builds it.
---
--- Pinned to `linux/amd64` because the p6m-actions runners are `ubuntu-latest` (amd64): the
--- proof must build the arch CI builds, or it is not parity. On an arm64 host amd64 runs under
--- emulation (slower, faithful); it also sidesteps arch-specific toolchain bugs that would
--- otherwise make the proof lie — e.g. Grpc.Tools ships an arm64 `protoc` that segfaults
--- (exit 139) where the amd64 binary CI uses is fine.
function p6m.ci.dockerfile(stack, opts)
  local lines = {
    "FROM --platform=linux/amd64 " .. ((opts and opts.image) or stack.image),
    "WORKDIR /ci",
    "COPY . .",
  }
  for _, cmd in ipairs(stack.commands) do
    lines[#lines + 1] = "RUN " .. cmd
  end
  return table.concat(lines, "\n") .. "\n"
end

-- ── The service shapes: one harness per shape, so a suite is a thin invocation ───────────────────
--
-- A p6m archetype comes in one of three SHAPES, and the shape — not the language — decides which
-- standards have a subject:
--
--   full    (rest/grpc/graphql) generates a domain: S1-S10, CRUD over the entity
--   basic   generates a bootable service with no domain: S1, S3-S9 (no S2 CRUD)
--   overlay (empty) generates only the platform layer: E1-E7 (see p6m.empty below)
--
-- The overlay shape has had this triple — `spec{}` / `render` / `standards.*` — since 2026-07-27,
-- and its six suites are ~75-line thin invocations that cannot drift from each other. The other
-- twenty-four hand-rolled theirs, and the cost was measurable: twenty-one called `archetect.render`
-- themselves, and the entity's persistence table alone had FOUR answers across the fleet (`items`,
-- `Items`/`DisplayName`, `` `items` ``, `{prefix_name}s`) for one standard that says it is
-- name-derived. Every one of those suites passed. A suite that encodes the drift it exists to catch
-- is worse than no suite, because it reports green.
--
-- So the identity, the render answers and the SQL oracle all come from ONE spec here. A suite that
-- builds its expectations and its render from the same object cannot answer the archetype one thing
-- and assert another.

-- No path allowlist here on purpose. Containment (`writes ⊆ allowed`) is the OVERLAY's bar (E3),
-- because an overlay that writes project scaffolding has broken its contract. A service archetype
-- is supposed to write scaffolding, and it is language-specific, so an allowlist would be a
-- per-language list to maintain that proves nothing.

--- The service-shape spec: one object that answers the render AND states the expectation.
---
--- `project` is the only name required. `entity` is passed through to `p6m.identity` untouched —
--- neither this nor the oracle re-derives it, because p6m-identity-library owns that rule (S1). A
--- full-shape suite should pass both, and pass the SAME `entity` it answers the render with, which
--- is automatic here: `s.answers` and `s.id` are built from the one input.
---
---@param o { language: string, shape: string?, transport: string?,
---           project: string, entity: string?, solution: string, registry: string?,
---           persistence: string?, cache: string?, messaging: string?, messaging_access: string?,
---           answers: table?, extras: string[]? }
function p6m.spec(o)
  assert(type(o) == "table" and o.project, "p6m.spec requires { project = ... }")
  local language = assert(o.language, "p6m.spec requires { language = ... }")
  local shape = o.shape or "full"
  assert(shape == "full" or shape == "basic",
    "p6m.spec shape must be \"full\" or \"basic\" — the overlay shape is p6m.empty.spec")

  local transport = o.transport
  if shape == "full" then
    assert(transport == "rest" or transport == "grpc" or transport == "graphql",
      "p6m.spec{ shape = \"full\" } requires transport = \"rest\" | \"grpc\" | \"graphql\"")
  end

  -- A basic archetype generates no domain, so it has no entity — and the oracle must be told that
  -- rather than left to guess a strip it deliberately does not implement (S1).
  local entity = shape == "full" and (o.entity or o.project) or nil

  local s = {
    language = language,
    shape = shape,
    transport = transport,
    id = p6m.identity{ project = o.project, entity = entity, solution = o.solution },
    registry = o.registry or "ghcr.io/acme",
    persistence = o.persistence or "None",
    cache = o.cache or "None",
    messaging = o.messaging or "None",
    messaging_access = o.messaging_access or "produce",
    extras = o.extras or {},
  }

  s.protocol = ({ rest = "REST", grpc = "gRPC", graphql = "GraphQL" })[transport] or "REST"
  s.service_port = o.service_port or (transport == "grpc" and 50051 or 8080)
  s.management_port = o.management_port or (s.service_port + 1)

  -- The directory a service archetype renders its project into — `project-name`, not the
  -- destination root. Every consumer needs it to reach the rendered tree.
  s.project_dir = s.id.project_name

  -- S2's persistence oracle, stated ONCE. The entity's table is name-derived with the same naive
  -- plural the API uses, which is the whole point: `items` hardcoded in a suite cannot fail when a
  -- rendered service hardcodes `items` too, so the drift survived precisely where it was checked.
  --
  -- Storage naming is the one place the fleet legitimately differs: EF Core names tables and
  -- columns after the CLR property names (PascalCase), every other stack uses snake. That is the
  -- standard's own principle — idiomatic inside, identical at the boundary — so the API surface
  -- stays identical while the storage spelling stays native. It is stated here rather than in six
  -- suites, so a language cannot quietly invent a third convention.
  local pascal_storage = (language == "dotnet")
  s.table_name = entity
    and (pascal_storage and (s.id.EntityName .. "s") or (s.id.entity_snake .. "s"))
    or nil
  s.display_name_column = pascal_storage and "DisplayName" or "display_name"

  -- The identity facts with no sane default. A headless render with ONLY these and no defaults
  -- fallback must succeed — E2's mechanism, generalized off the overlays onto every service shape.
  -- Language-specific required answers (a Maven group id, a Go module path) are merged by the
  -- consumer through `o.answers`, and each one it must supply is a prompt this bar makes visible.
  -- `image_registry` belongs here, not merely in `answers`: no library in the composition gives it
  -- a default (registry hostnames are company-specific), so a defaults=false render demands it. The
  -- E2 check surfaced that the first time it ran against a real archetype — which is what it is for.
  s.required_answers = {
    project_name = s.id.project_name,
    solution_name = s.id.solution,
    image_registry = s.registry,
  }
  if entity then s.required_answers.entity_name = s.id.entity_name end

  s.answers = {
    project_name = s.id.project_name,
    solution_name = s.id.solution,
    image_registry = s.registry,
    service_port = s.service_port,
    management_port = s.management_port,
    persistence = s.persistence,
    cache = s.cache,
    messaging = s.messaging,
    messaging_access = s.messaging_access,
  }
  if entity then s.answers.entity_name = s.id.entity_name end

  for k, v in pairs(o.answers or {}) do
    s.answers[k] = v
    -- A language answer with no default is required for the E2 render too; the consumer declares
    -- which by listing it in `o.required`, defaulting to all of them (the safe direction: a stray
    -- entry only makes the E2 render more specific, never less).
    if (o.required == nil) or o.required[k] then s.required_answers[k] = v end
  end

  s.label = language .. "-" .. (transport or shape)
    .. "[" .. s.id.project_name .. "/" .. s.persistence .. "]"
  return s
end

--- The shared render fixture for a service shape. One headless render per spec, into a named
--- tempdir so several specs in one file cannot collide.
---
--- `ctx:tempdir()` is ADDRESSED, not created: every unnamed call in one scope answers with the same
--- directory, so N renders into one destination leave the first winner in place and every later
--- spec silently asserts against it — a suite that proves one variant N times, all green. The name
--- is the fix and it is not optional.
---@param s table a `p6m.spec` result
---@param opts { source: string?, scope: any?, answers: table?, defaults: boolean? }?
function p6m.render(s, opts)
  opts = opts or {}
  return prova.fixture(s.label .. ":project", opts.scope or Scope.File, function(ctx)
    local answers = {}
    for k, v in pairs(s.answers) do answers[k] = v end
    for k, v in pairs(opts.answers or {}) do answers[k] = v end
    return archetect.render{
      source = opts.source or ".",
      answers = answers,
      destination = ctx:tempdir(s.label),
      defaults = opts.defaults ~= false,
    }
  end)
end

-- ── E1–E7: the retrofit overlay archetypes (namespace stays `empty`) ────────────────────────────
--
-- A retrofit overlay archetype targets an EXISTING application: it renders only the platform
-- servicing layer (CI/CD workflows, container builds, platform manifests, repo hygiene) IN PLACE
-- at the destination root, and never a line of project scaffolding. Nothing it emits can be
-- booted, so S2 and S4-S7 have no subject and S10 has no rendered project whose CI could run.
-- What replaces them is stricter containment (E3), a non-destructive retrofit (E4), and
-- cross-artifact coherence of the CI/CD wiring (E5) — the seams that actually break a legacy
-- app's first deploy.
-- The spec is docs/standards.md §2b.

p6m.empty = {}

--- E3: the platform servicing layer — the COMPLETE set of paths an overlay may write. Held as an
--- ALLOWLIST rather than a denylist of guessed scaffolding names: `writes ⊆ allowed` cannot be
--- satisfied by a language the oracle never heard of, needs no per-language list to maintain, and
--- names the offending file when it fails. Archetypes declare anything extra they carry (e.g. a
--- Tiltfile) via `spec.extras` — declared, so it is a decision and not an accident.
p6m.empty.PLATFORM_LAYER = {
  -- repo hygiene (dotfiles only; E3's root rule). A legacy repo keeps its own — see E4.
  ".dockerignore",
  ".editorconfig",
  ".gitattributes",
  ".gitignore",
  -- CI. cut-tag.yaml is deliberately absent (retired 2026-09-03, YP6M-3663): the version level
  -- is an input of build.yaml's workflow_dispatch, so a render that still ships a tag-only
  -- workflow fails containment here.
  ".github/workflows/build.yaml",
  ".github/workflows/promote.yaml",
  -- container builds (the prd one is what CI publishes and the platform deploys)
  ".platform/docker/local/Dockerfile",
  ".platform/docker/prd/Dockerfile",
  -- CD: the platform manifests
  ".platform/kubernetes/base/application.yaml",
  ".platform/kubernetes/base/application_customizations.yaml",
  ".platform/kubernetes/base/kustomization.yaml",
  ".platform/kubernetes/dev/application_patch.yaml",
  ".platform/kubernetes/dev/kustomization.yaml",
  ".platform/kubernetes/stg/application_patch.yaml",
  ".platform/kubernetes/stg/kustomization.yaml",
  ".platform/kubernetes/prd/application_patch.yaml",
  ".platform/kubernetes/prd/kustomization.yaml",
}

--- The environments the manifests overlay, in the order the platform promotes through them.
p6m.empty.ENVIRONMENTS = { "dev", "stg", "prd" }

local function set_of(list)
  local s = {}
  for _, v in ipairs(list) do
    s[v] = true
  end
  return s
end

-- prova's document formats read with `decode` and write with `encode` — api-freeze §1, ratified
-- 2026-07-23 and amended 2026-07-26. The former `parse`/`dump` spellings were removed outright with
-- NO aliases, deliberately: "a shim would only be a second name to keep working, a second thing to
-- document, and a route for the drift to grow back." This plugin briefly carried such a shim, which
-- was the wrong instinct — it let consumers keep running an engine four releases behind without
-- noticing. The fleet resolves its engine through `prova-rs/run-action@v1`, which now tracks every
-- prova release automatically, so the current names are the only ones any consumer sees.


--- E1: the overlay answer key and everything derived from it. `application` is the ONLY name asked
--- — it is at once the image name, the PlatformApplication name, the CD manifest directory and the
--- Tilt resource; `solution` is the namespace prefix the platform operator reads the solution back
--- out of. Accepts any input shape ("Example Service", "example-service", "ExampleService").
---
--- Deliberately NOT here: prefix/suffix decomposition, org × solution split, author identity — a
--- service archetype needs those to name code it generates, and an overlay generates none.
---@param o { language: string, application: string, solution: string, registry: string,
---           protocol: string?, service_port: integer?, management_port: integer?,
---           persistence: string?, cache: string?, messaging: string?, messaging_access: string?,
---           extras: string[]? }
function p6m.empty.spec(o)
  assert(type(o) == "table" and o.application, "p6m.empty.spec requires { application = ... }")
  local app = tokens(o.application)
  local protocol = o.protocol or "REST"
  local service_port = o.service_port or (protocol == "gRPC" and 50051 or 8080)

  local s = {
    language = assert(o.language, "p6m.empty.spec requires { language = ... }"),
    application = joined(app, "-"),
    application_snake = joined(app, "_"),
    ApplicationName = pascal(app),
    solution = joined(tokens(assert(o.solution, "p6m.empty.spec requires { solution = ... }")), "-"),
    registry = assert(o.registry, "p6m.empty.spec requires { registry = ... }"),
    protocol = protocol,
    service_port = service_port,
    management_port = o.management_port or (service_port + 1),
    -- E1b: how to build and run the EXISTING application. The overlay cannot guess these — a
    -- retrofit target may be a single crate or a workspace, flat or multi-module, src/ layout or
    -- not — so they are answers, defaulted to what each language's own service archetype produces.
    build_command = o.build_command,
    runtime_artifact = o.runtime_artifact,
    persistence = o.persistence or "None",
    cache = o.cache or "None",
    messaging = o.messaging or "None",
    messaging_access = o.messaging_access or "produce",
    extras = o.extras or {},
  }

  -- S3's contract, as the manifest must inject it for this transport
  s.port_env_key = protocol == "gRPC" and "GRPC_PORT" or "SERVER_PORT"
  s.port_protocol = protocol == "gRPC" and "grpc" or "http"
  s.image_repository = s.registry .. "/" .. s.solution .. "/" .. s.application
  s.image = s.image_repository .. ":latest"

  -- E2: the three facts with no sane default. Rendering with ONLY these and no defaults fallback
  -- must succeed — that is the whole prompt-surface proof.
  s.required_answers = {
    project_name = s.application,
    solution_name = s.solution,
    image_registry = s.registry,
  }

  -- The full key: the required facts plus the defaulted selections a variant exercises.
  s.answers = {
    project_name = s.application,
    solution_name = s.solution,
    image_registry = s.registry,
    protocol = s.protocol,
    service_port = s.service_port,
    management_port = s.management_port,
    persistence = s.persistence,
    cache = s.cache,
    messaging = s.messaging,
    messaging_access = s.messaging_access,
    build_command = s.build_command,
    runtime_artifact = s.runtime_artifact,
  }

  -- E3's allowlist for this archetype
  s.allowed = {}
  for _, f in ipairs(p6m.empty.PLATFORM_LAYER) do
    s.allowed[#s.allowed + 1] = f
  end
  for _, f in ipairs(s.extras) do
    s.allowed[#s.allowed + 1] = f
  end

  s.label = s.language .. "-empty[" .. s.application .. "/" .. s.protocol .. "/" .. s.persistence .. "]"
  return s
end

--- The namespace the manifests place the application in for an environment: `{solution}-{app}-{env}`
--- (E1 — the convention the platform operator derives solution + environment back out of).
function p6m.empty.namespace(s, env)
  return s.solution .. "-" .. s.application .. "-" .. env
end

--- The resourceRequirements the selected resources must produce, in manifest order (E6). Keyed by
--- resourceName because that is the handle the platform injects connection secrets under.
function p6m.empty.resource_requirements(s)
  local want = {}
  local db = ({ PostgreSQL = "postgresql", MySQL = "mysql" })[s.persistence]
  if db then
    want[#want + 1] = { resourceType = db, resourceName = "db" }
  end
  if s.cache == "Redis" then
    want[#want + 1] = { resourceType = "redis", resourceName = "cache" }
  end
  local bus = ({ Kafka = "kafka", Pulsar = "pulsar-topic" })[s.messaging]
  if bus then
    want[#want + 1] = {
      resourceType = bus,
      resourceName = "messaging",
      scope = "Shared",
      access = s.messaging_access,
    }
  end
  return want
end

--- The shared render fixture: one headless render of the overlay per spec, with `defaults = false`
--- so a prompt outside the tactical key errors instead of being papered over (E2). Scope.File by
--- default — every consumer today is a single-file suite, where Scope.Suite degrades to file scope
--- with a warning on every run. A consumer that grows a suite.lua and wants one render shared
--- across its files opts in with `scope = Scope.Suite`.
---@param s table a `p6m.empty.spec` result
---@param opts { source: string?, scope: any?, answers: table? }?
function p6m.empty.render(s, opts)
  opts = opts or {}
  return prova.fixture(s.label .. ":project", opts.scope or Scope.File, function(ctx)
    return archetect.render{
      source = opts.source or ".",
      answers = opts.answers or s.answers,
      -- NAMED, and that is load-bearing. `ctx:tempdir()` is ADDRESSED, not created: every unnamed
      -- call in one scope answers with the SAME directory. A suite with two variants therefore
      -- rendered both into one destination, and since prova 0.19 preserves an existing path rather
      -- than overwriting it, the FIRST variant won and the second silently asserted against it —
      -- so every overlay suite's second variant (the single-word name, the gRPC port contract, the
      -- full resourceRequirements set) was never actually proven. Latent from 0.19 until the
      -- YP6M-3424 sweep pushed a change that made the expectations disagree loudly enough to see.
      destination = ctx:tempdir(s.label),
      defaults = false,
    }
  end)
end

-- The paths a render intended to write, relative to its root and sorted — E3/E4's raw material.
-- `RenderResult.writes` is authoritative: it is what the overlay CLAIMS, independent of whatever
-- was already on disk (which is exactly the distinction E4 turns on).
local function written(rendering)
  local root, rel = rendering.path, {}
  for _, abs in ipairs(rendering.writes or {}) do
    rel[#rel + 1] = abs:sub(#root + 2)
  end
  table.sort(rel)
  return rel
end
p6m.empty.written = written

p6m.empty.standards = {}

--- E3: the render IS the platform servicing layer — all of it, and nothing else.
function p6m.empty.standards.layout(g, project, s)
  g:test("renders the platform servicing layer", function(t)
    local r = t:use(project)
    t:expect_all(function()
      for _, f in ipairs(s.allowed) do
        t:expect(fs.exists(r.path .. "/" .. f), f):is_true()
      end
    end)
  end)

  g:test("renders nothing but the platform servicing layer", {
    proves = "E3: an allowlist, so scaffolding in a language the oracle never heard of still fails",
  }, function(t)
    local allowed = set_of(s.allowed)
    t:expect_all(function()
      for _, f in ipairs(written(t:use(project))) do
        t:expect(allowed[f], f .. " is not part of the platform layer"):is_true()
      end
    end)
  end)

  g:test("writes nothing at the repo root but dotfiles and declared extras", {
    proves = "E3: a generated top-level Dockerfile/Makefile/README is scaffolding by another name,"
      .. " and in a retrofit it lands beside (or instead of) the app's own. A root file that is"
      .. " genuinely required by name (Tilt only reads ./Tiltfile) has to be DECLARED in extras —"
      .. " the point is that it is a visible decision and not an accretion",
  }, function(t)
    local declared = set_of(s.extras)
    t:expect_all(function()
      for _, f in ipairs(written(t:use(project))) do
        if not f:find("/") and not declared[f] then
          t:expect(f:sub(1, 1) == ".", "undeclared root-level " .. f):is_true()
        end
      end
    end)
  end)

  g:test("leaves no unrendered template markers", function(t)
    t:expect(t:use(project)):is_fully_rendered()
  end)

  g:test("the dockerignore keeps the language's build state out of the COPY . . context", {
    covers = "docs/standards.md#overlay-dockerignore",
    proves = "both Dockerfiles COPY . ., and CI installs dependencies BEFORE building the image —"
      .. " so without ignores the runner's node_modules/target/bin ride into the context and can"
      .. " poison the in-image build (Maks, max-ts-app, 2026-09-03). Asserted on parsed RULES,"
      .. " never the file's prose — S9's lesson: an assertion a comment can satisfy holds nothing",
  }, function(t)
    local raw = fs.read(t:use(project).path .. "/.dockerignore")
    local rules = {}
    for line in raw:gmatch("[^\r\n]+") do
      local l = line:match("^%s*(.-)%s*$")
      if l ~= "" and not l:match("^#") then
        rules[#rules + 1] = l
      end
    end
    local function some_rule_names(token)
      for _, rule in ipairs(rules) do
        if rule:find(token, 1, true) then
          return true
        end
      end
      return false
    end
    -- The per-language build state a host/CI install produces; golang keeps only the common
    -- entries (excluding vendor/ would break vendored module builds).
    local REQUIRED = {
      typescript = { "node_modules" },
      rust = { "target" },
      java = { "target" },
      dotnet = { "bin", "obj" },
      python = { "__pycache__", ".venv" },
      golang = {},
    }
    t:expect_all(function()
      t:expect(some_rule_names(".git"), "a rule excludes .git"):is_true()
      for _, token in ipairs(REQUIRED[s.language] or {}) do
        t:expect(some_rule_names(token), "a rule excludes the language's `" .. token .. "`"):is_true()
      end
    end)
  end)

  g:test("the container build is driven by the answers, not by an assumed layout", {
    proves = "E1b: an overlay retrofits an EXISTING application, so a Dockerfile that hardcodes a"
      .. " module name, a crate, a src/ layout or an output path only containerizes applications"
      .. " already shaped like our own archetypes — which is the one thing a retrofit tool cannot"
      .. " assume. Asserted with NON-DEFAULT values so it cannot pass by coincidence: the defaults"
      .. " happen to equal what the greenfield archetypes produce.",
  }, function(t)
    if s.build_command == nil and s.runtime_artifact == nil then
      t:skip("variant supplies neither build_command nor runtime_artifact")
    end
    local root = t:use(project).path
    t:expect_all(function()
      for _, kind in ipairs({ "prd", "local" }) do
        local df = fs.read(root .. "/.platform/docker/" .. kind .. "/Dockerfile")
        if s.build_command then
          t:expect(df, kind .. " runs the answered build command"):contains(s.build_command)
        end
        if s.runtime_artifact then
          t:expect(df, kind .. " uses the answered runtime artifact"):contains(s.runtime_artifact)
        end
        -- and copies the whole repo rather than naming parts of it
        t:expect(df, kind .. " copies the repo wholesale"):matches("COPY %. %.")
      end
    end)
  end)
end

--- E6: the platform manifests say what the answers imply.
function p6m.empty.standards.manifests(g, project, s)
  local BASE = "/.platform/kubernetes/base/"

  g:test("PlatformApplication carries the platform env contract", function(t)
    local app = yaml.decode(fs.read(t:use(project).path .. BASE .. "application.yaml"))
    t:expect(app.apiVersion, "apiVersion"):equals("meta.p6m.dev/v1alpha1")
    t:expect(app.kind, "kind"):equals("PlatformApplication")
    t:expect(app.metadata.name, "metadata.name"):equals(s.application)
    t:expect(app.metadata.labels["p6m.dev/app"], "app label"):equals(s.application)

    -- S3, as the manifest must inject it: the transport's port key and nothing else's
    local other = s.port_env_key == "GRPC_PORT" and "SERVER_PORT" or "GRPC_PORT"
    t:expect(app.spec.config[s.port_env_key], s.port_env_key):equals(tostring(s.service_port))
    t:expect(app.spec.config[other], other .. " must not be injected for " .. s.protocol):is_nil()
    t:expect(app.spec.config.MANAGEMENT_PORT, "MANAGEMENT_PORT"):equals(tostring(s.management_port))
    t:expect(app.spec.config.LOGGING_STRUCTURED, "LOGGING_STRUCTURED"):equals("true")
  end)

  g:test("PlatformApplication deploys the derived image on both ports", function(t)
    local app = yaml.decode(fs.read(t:use(project).path .. BASE .. "application.yaml"))
    local d = app.spec.deployment
    t:expect(d.image, "image"):equals(s.image)

    local by_port = {}
    for _, p in ipairs(d.ports or {}) do
      by_port[p.port] = p.protocol
    end
    t:expect(by_port[s.service_port], "service port protocol"):equals(s.port_protocol)
    t:expect(by_port[s.management_port], "management port protocol"):equals("http")

    -- S5: readiness is probed on the management port, never the service port
    t:expect(d.readinessProbe.port, "readiness port"):equals(s.management_port)
    t:expect(d.readinessProbe.path, "readiness path"):equals("/health/readiness")
  end)

  g:test("resourceRequirements match the selected resources", function(t)
    local app = yaml.decode(fs.read(t:use(project).path .. BASE .. "application.yaml"))
    local want, got = p6m.empty.resource_requirements(s), app.spec.resourceRequirements or {}
    t:expect(#got, "requirement count"):equals(#want)
    t:expect_all(function()
      for i, w in ipairs(want) do
        local g_ = got[i] or {}
        t:expect(g_.resourceType, "requirement " .. i .. " type"):equals(w.resourceType)
        t:expect(g_.resourceName, "requirement " .. i .. " name"):equals(w.resourceName)
        if w.scope then
          t:expect(g_.scope, "requirement " .. i .. " scope"):equals(w.scope)
          t:expect(g_.access, "requirement " .. i .. " access"):equals(w.access)
        end
      end
    end)
  end)

  -- YP6M-3831 (manifests-library v1.1): the platform provisions and targets the
  -- {solution}-{app}-{env} namespace, so an overlay neither creates nor overrides it.
  g:test("every environment overlay parses and leaves the namespace to the platform", function(t)
    local root = t:use(project).path
    t:expect_all(function()
      for _, env in ipairs(p6m.empty.ENVIRONMENTS) do
        local dir = root .. "/.platform/kubernetes/" .. env .. "/"
        local kust = yaml.decode(fs.read(dir .. "kustomization.yaml"))
        t:expect(kust.kind, env .. " kustomization kind"):equals("Kustomization")
        t:expect(kust.namespace, env .. " kustomization namespace"):is_nil()
        t:expect(fs.exists(dir .. "namespace.yaml"), env .. " namespace.yaml"):is_false()
      end
    end)
  end)
end

--- E5: the CI/CD wiring agrees with itself. Every assertion here spans TWO artifacts — a first
--- deploy breaks on disagreement between them, never on either one read alone.
---
--- `opts.cd_spec` authors the three CD-dependent tests as open specs with that reason: a language
--- whose ci-library still stops at build has no publish step and no dispatch step for them to be
--- consistent WITH, and that is a gap in the ci-library, not a disagreement in the overlay.
---@param opts { cd_spec: string? }?
--- The CI pipeline's four claims, held on any rendered project: the empty shapes' overlay
--- (`p6m.empty.standards.cicd`) and every full shape's render (`p6m.standards.ci_parity`) carry
--- the same ci-library pipeline, so one implementation proves both. `root(t)` is the project's
--- directory, the one holding `.github/workflows/`.
local function ci_pipeline(g, root)
  local function workflow(t)
    return yaml.decode(fs.read(root(t) .. "/.github/workflows/build.yaml"))
  end

  local function step_using(steps, pattern)
    for _, step in ipairs(steps or {}) do
      if step.uses and step.uses:find(pattern) then
        return step
      end
    end
  end

  g:test("the build workflow triggers once per change", {
    covers = "docs/standards.md#ci-single-trigger",
    proves = "DECIDED 2026-09-03: push:[main] + pull_request (+ workflow_dispatch for ad-hoc runs)."
      .. " The pull_request run tests the MERGE ref — what main becomes — and the main push owns"
      .. " the release tail; push:['**'] + pull_request built every in-repo PR twice (Maks)."
      .. " NOTE the rendered workflow spells pull_request/workflow_dispatch as `{}`: a bare"
      .. " `pull_request:` decodes to a nil-valued (absent) key, unassertable from Lua",
  }, function(t)
    local build = workflow(t)
    local on = build[true] or build["on"]
    t:expect(on.push and on.push.branches, "push filters branches"):never():is_nil()
    t:expect(table.concat(on.push.branches, ","), "push builds main only"):equals("main")
    t:expect(on.pull_request ~= nil, "pull_request builds the merge ref"):is_true()
    t:expect(on.workflow_dispatch ~= nil, "workflow_dispatch covers ad-hoc runs"):is_true()
  end)

  g:test("images build for the org's platforms on native runners, never qemu", {
    covers = "docs/standards.md#image-platforms-deployable",
    proves = "DECIDED 2026-09-15 (YP6M-3779): the org variable P6M_IMAGE_PLATFORMS picks the"
      .. " platforms, defaulting to both; each builds on its NATIVE runner. Emulated arm64"
      .. " segfaulted Node and ran cargo 25 minutes (measured 2026-09-14), so no job may set up"
      .. " qemu — an org without arm runners sets the variable to linux/amd64",
  }, function(t)
    local jobs = workflow(t).jobs
    -- By `id: resolve` (what the job's `matrix` output reads), not position; the run script is
    -- matched loosely so quoting and spacing changes don't fail the bar.
    local resolve
    for _, step in ipairs(jobs.platforms and jobs.platforms.steps or {}) do
      if step.id == "resolve" then
        resolve = step
      end
    end
    t:expect(resolve, "a `platforms` job with an `id: resolve` step"):never():is_nil()
    local run = resolve.run or ""
    local function says(pattern, what)
      t:expect(run:find(pattern) ~= nil, what):is_true()
    end
    t:expect_all(function()
      says("vars%.P6M_IMAGE_PLATFORMS%s*||%s*[\"']linux/amd64,%s*linux/arm64[\"']",
        "org variable, both-platform default")
      says("runner[\"']?%s*:%s*[\"']?ubuntu%-24%.04%-arm", "arm64 maps to a native arm runner")
      t:expect(jobs.image and jobs.image["runs-on"], "image job runner"):equals("${{ matrix.runner }}")
      for name, job in pairs(jobs) do
        t:expect(step_using(job.steps, "setup%-qemu"), name .. " job sets up qemu"):is_nil()
      end
    end)
  end)

  g:test("a manual release is the same pipeline at a chosen version level", {
    covers = "docs/standards.md#cut-tags-are-promotable",
    proves = "DECIDED 2026-09-03: the version level is an INPUT of the one pipeline, not a second"
      .. " workflow with its own tail — the retired tag-only cut minted tags with no release and"
      .. " no digest, unpromotable by construction (Maks). The dispatch input and its wiring are"
      .. " the whole mechanism; cut-tag.yaml's absence is held by E3's allowlist",
  }, function(t)
    local build = workflow(t)
    local on = build[true] or build["on"]
    local input = on.workflow_dispatch
      and on.workflow_dispatch.inputs
      and on.workflow_dispatch.inputs["version-level"]
    t:expect(input, "a version-level dispatch input"):never():is_nil()
    t:expect(table.concat((input or {}).options or {}, ","), "the levels"):equals("patch,minor,major")
    local cut = step_using(build.jobs.build.steps, "cut%-tag")
    t:expect(cut, "a cut-tag step in the build job"):never():is_nil()
    t:expect(cut["with"]["version-level"], "the cut step wires the input")
      :equals("${{ inputs.version-level || 'patch' }}")
  end)

  g:test("every org-owned action a workflow references resolves on its host", {
    covers = "docs/standards.md#rendered-actions-resolve",
    proves = "a pin's spelling can be held hermetically, but only the host knows whether the tag"
      .. " EXISTS — promote.yaml shipped fleet-wide against an action with zero tags (2026-09-03)."
      .. " Org-owned refs only: community actions are not ours to release, and the render already"
      .. " fetches from the same network this asks one ls-remote per unique ref of",
  }, function(t)
    if not p6m.ci.actions_host_reachable() then
      t:skip("github.com is unreachable from this environment — with no network, ref"
        .. " resolvability has no honest answer either way")
    end
    local root = root(t)
    local refs = {}
    for _, wf in ipairs(fs.glob(root, ".github/workflows/*.yaml")) do
      local doc = yaml.decode(fs.read(wf))
      for _, job in pairs(doc.jobs or {}) do
        for _, step in ipairs(job.steps or {}) do
          if step.uses then
            local repo, ref = step.uses:match("^([%w%-%._]+/[%w%-%._]+)@(.+)$")
            if repo and (repo:find("^p6m%-actions/") or repo:find("^archetect%-actions/")) then
              refs[repo .. "@" .. ref] = { repo = repo, ref = ref }
            end
          end
        end
      end
    end
    -- Probe before asserting: shell.run yields, and a yield cannot cross expect_all's C boundary.
    local verdicts = {}
    for key, r in pairs(refs) do
      verdicts[key] = p6m.ci.action_ref_resolves(r.repo, r.ref)
    end
    t:expect_all(function()
      for key, ok in pairs(verdicts) do
        t:expect(ok, key .. " exists on its host"):is_true()
      end
    end)
  end)

end

function p6m.empty.standards.cicd(g, project, s, opts)
  local cd_spec = opts and opts.cd_spec

  local function workflow(t)
    return yaml.decode(fs.read(t:use(project).path .. "/.github/workflows/build.yaml"))
  end

  -- Named steps are found by the action they use, so a renamed step never silently stops being
  -- checked (which a `name:` lookup would).
  -- ci-libraries v1.5 (YP6M-3779) split the pipeline: `build` cuts and compiles, `image` builds
  -- per platform on its native runner, `publish` assembles the manifest, releases and dispatches.
  local function job_steps(t, name)
    return (workflow(t).jobs[name] or {}).steps
  end

  local function step_using(steps, pattern)
    for _, step in ipairs(steps or {}) do
      if step.uses and step.uses:find(pattern) then
        return step
      end
    end
  end

  g:test("the build workflow is a valid workflow", function(t)
    local build = workflow(t)
    -- `on:` is the YAML 1.1 boolean `true` once decoded — pin the trigger by that key
    t:expect(build[true] or build["on"], "workflow triggers"):never():is_nil()
    t:expect(build.jobs and build.jobs.build, "a `build` job"):never():is_nil()
  end)

  ci_pipeline(g, function(t) return t:use(project).path end)

  g:test("the build workflow names the application as its image", { promises = cd_spec }, function(t)
    local env = workflow(t).env or {}
    t:expect(env.IMAGE_NAME, "IMAGE_NAME"):equals(s.application)
    t:expect(env.APPLICATION_NAME, "APPLICATION_NAME"):equals(s.application)
  end)

  g:test("the image job's build-push file names a Dockerfile the overlay rendered", {
    promises = cd_spec,
    proves = cd_spec == nil
      and "E5: the publish step and the container build are two artifacts; CD dies on the seam"
      or nil,
  }, function(t)
    local r = t:use(project)
    local image = step_using(job_steps(t, "image"), "docker/build%-push%-action")
    t:expect(image, "a docker/build-push-action step in the image job"):never():is_nil()
    local path = image["with"]["file"]
    t:expect(fs.exists(r.path .. "/" .. path), "Dockerfile " .. path .. " exists"):is_true()
  end)

  g:test("the manifest-dispatch directory is the application name", {
    promises = cd_spec,
    proves = cd_spec == nil
      and "E5: directory-name is the path CD writes into in the manifests repo — a mismatch means"
        .. " the pipeline is green and the deployment never updates"
      or nil,
  }, function(t)
    local dispatch = step_using(job_steps(t, "publish"), "platform%-application%-manifest%-dispatch")
    t:expect(dispatch, "a platform-application-manifest-dispatch step"):never():is_nil()
    -- Both resolve through workflow env, which the sibling test pinned to the application name.
    t:expect(dispatch["with"]["directory-name"], "directory-name"):equals("${{ env.APPLICATION_NAME }}")
    t:expect(dispatch["with"]["image-name"], "image-name"):equals("${{ env.IMAGE_NAME }}")
  end)

  -- The promotion tail. dev deploys automatically on merge (the dispatch step above); stg and prd
  -- move only by manual dispatch of promote.yaml, replaying the digest the build recorded in its
  -- GitHub release. The seams are the same E5 kind — promote and build are two artifacts, and a
  -- disagreement means a promotion that runs green and deploys nothing.

  local function promote_workflow(t)
    return yaml.decode(fs.read(t:use(project).path .. "/.github/workflows/promote.yaml"))
  end

  g:test("the promote workflow dispatches over the manual promotion environments", {
    promises = cd_spec,
    proves = cd_spec == nil
      and "E5: dev deploys automatically on merge, so every LATER environment must be reachable by"
        .. " manual dispatch — without promote.yaml a release can never leave dev"
      or nil,
  }, function(t)
    local wf = promote_workflow(t)
    local dispatch = (wf[true] or wf["on"]).workflow_dispatch
    t:expect(dispatch, "a workflow_dispatch trigger"):never():is_nil()
    t:expect(dispatch.inputs and dispatch.inputs.tag, "a tag input"):never():is_nil()
    local choices = dispatch.inputs and dispatch.inputs.environment
      and dispatch.inputs.environment.options
    -- The promotion order minus dev, computed from ENVIRONMENTS so the chain has one author.
    local manual = {}
    for _, env in ipairs(p6m.empty.ENVIRONMENTS) do
      if env ~= "dev" then manual[#manual + 1] = env end
    end
    t:expect(table.concat(choices or {}, ","), "environment choices")
      :equals(table.concat(manual, ","))
  end)

  g:test("the promote step promotes the same application the build published", {
    promises = cd_spec,
    proves = cd_spec == nil
      and "E5: promote.yaml's image-name and directory-name must equal build.yaml's, or an stg/prd"
        .. " promotion dispatches into a manifest directory CD never populated"
      or nil,
  }, function(t)
    local build_env = workflow(t).env or {}
    local wf = promote_workflow(t)
    local step = step_using(wf.jobs.promote.steps, "release%-promote%-to%-environment")
    t:expect(step, "a release-promote-to-environment step"):never():is_nil()
    local env = wf.env or {}
    t:expect(env.IMAGE_NAME, "IMAGE_NAME"):equals(build_env.IMAGE_NAME)
    t:expect(env.APPLICATION_NAME, "APPLICATION_NAME"):equals(build_env.APPLICATION_NAME)
    -- Both resolve through promote.yaml's env, pinned to build.yaml's just above.
    t:expect(step["with"]["image-name"], "image-name"):equals("${{ env.IMAGE_NAME }}")
    t:expect(step["with"]["directory-name"], "directory-name"):equals("${{ env.APPLICATION_NAME }}")
    t:expect(step["with"]["tag"], "tag"):equals("${{ inputs.tag }}")
    t:expect(step["with"]["environment"], "environment"):equals("${{ inputs.environment }}")
  end)

  g:test("the build's release carries the digest artifact promotion replays", {
    promises = cd_spec,
    proves = cd_spec == nil
      and "E5: release-promote-to-environment downloads `digest.txt` from the release named by the"
        .. " tag; a build that renames or drops the artifact leaves every tag it cut unpromotable"
      or nil,
  }, function(t)
    local release = step_using(job_steps(t, "publish"), "ncipollo/release%-action")
    t:expect(release, "a release-creating step"):never():is_nil()
    t:expect(release["with"].artifacts, "release artifacts"):equals("digest.txt")
  end)

  g:test("the dev overlay renames the same image repository the manifest deploys", function(t)
    local kust = yaml.decode(
      fs.read(t:use(project).path .. "/.platform/kubernetes/dev/kustomization.yaml")
    )
    local names = {}
    for _, img in ipairs(kust.images or {}) do
      names[img.name] = img
    end
    local dev = names[s.image_repository]
    t:expect(dev, "a kustomize image rename for " .. s.image_repository):never():is_nil()
    t:expect(dev.newName, "local image name"):equals(s.application)
  end)

  g:test("every workflow step is pinned to a version", function(t)
    local root = t:use(project).path
    t:expect_all(function()
      for _, wf in ipairs(fs.glob(root, ".github/workflows/*.yaml")) do
        local doc = yaml.decode(fs.read(wf))
        for job_name, job in pairs(doc.jobs) do
          for _, step in ipairs(job.steps or {}) do
            if step.uses then
              t:expect(step.uses:find("@"), job_name .. ": " .. step.uses .. " is unpinned")
                :never():is_nil()
            end
          end
        end
      end
    end)
  end)
end

--- E2: the prompt surface IS the tactical minimum. Two halves, because a render can only observe
--- one of them: a headless render with ONLY the required facts and no defaults fallback proves
--- nothing else is REQUIRED; the archetype's own catalog proves no vestigial DEFAULTED prompt
--- survives (a suffix selector, a debug port nothing publishes — invisible to a render).
---@param opts { source: string?, root: string?, catalog: string[]? }?
function p6m.empty.standards.prompt_surface(g, s, opts)
  opts = opts or {}
  local source = opts.source or "."

  g:test("renders from the tactical answers alone, with no defaults fallback", {
    proves = "E2: archetect makes an unanswered prompt that has no default a hard error naming the"
      .. " key, so a required answer the overlay's output never reads cannot hide",
  }, function(t)
    local r = archetect.render{
      source = source,
      answers = s.required_answers,
      destination = t:tempdir(),
      defaults = false,
    }
    t:expect(#written(r) > 0, "the overlay rendered its platform layer"):is_true()
  end)

  g:test("composes no prompt library that asks for identity opinions", {
    proves = "E2's other half: a DEFAULTED vestigial prompt is invisible to a render, so the bar"
      .. " is held on the declared composition surface instead",
  }, function(t)
    -- The overlay shape composes the SAME declared vocabulary as every other shape
    -- (`p6m.PROMPT_LIBRARIES`, S1b) plus its language's CI library. Reusing that list rather than
    -- keeping a second copy here is the point: two allowlists for one bar drift, and this one had
    -- already fallen behind — it predated p6m-identity, so an overlay that adopted the fleet's
    -- single identity implementation failed for doing the right thing.
    local names = {}
    for _, n in ipairs(opts.catalog or p6m.PROMPT_LIBRARIES) do names[#names + 1] = n end
    names[#names + 1] = s.language .. "-ci"
    local allowed = set_of(names)
    local manifest = yaml.decode(fs.read((opts.root or ".") .. "/archetype.yaml"))
    t:expect_all(function()
      for name in pairs(manifest.catalog or {}) do
        t:expect(allowed[name], "composed library `" .. name .. "`"):is_true()
      end
    end)
  end)

  g:test("the SCM switch moves the prompt surface, never the output", {
    covers = "docs/standards.md#scm-handoff",
    proves = "S1d's negative control: a guard wired around content instead of around the page "
      .. "would quietly ship a second, smaller render shape to whoever passes the switch. The "
      .. "switch is allowed to remove a QUESTION and nothing else",
  }, function(t)
    local function tree(label, switches)
      return table.concat(written(archetect.render{
        source = source,
        answers = s.answers,
        destination = t:tempdir(s.label .. ":s1d:" .. label),
        switches = switches,
      }), "\n")
    end
    t:expect(tree("switched", { p6m.SCM_SWITCH }),
      "-s " .. p6m.SCM_SWITCH .. " renders exactly the files an unswitched run does")
      :equals(tree("plain", nil))
  end)
end

--- E4: retrofit is additive. Seeds a fake legacy application, renders the overlay over it, and
--- holds what the overlay must not touch.
---
--- Two halves, because only one of them is the ARCHETYPE's to satisfy:
---
---   * The application's own project files must survive — a property of the archetype (it is E3
---     restated on a dirty tree: the writes stay inside the platform layer), so a full proof.
---   * The application's own HYGIENE files (.gitignore/.editorconfig/.gitattributes) should survive
---     too — but whether they do is the RENDER ENGINE's overwrite policy, not the archetype's, and
---     the two engines disagree: the archetect CLI skips a path that already exists, while prova's
---     in-process engine overwrites everything it writes. So it is authored as a spec (measured
---     2026-07-27 against archetect 3.4.0 / prova 0.11.0). See docs/standards.md §2b E4.
---@param opts { source: string?, legacy: table<string,string>?, hygiene: table<string,string>? }?
function p6m.empty.standards.retrofit(g, s, opts)
  opts = opts or {}
  -- Project files the overlay has no business owning, in the shapes real repos have them.
  local legacy = opts.legacy or {
    ["README.md"] = "# legacy application\n",
    ["Dockerfile"] = "FROM scratch\n# the application's own image build\n",
    ["Makefile"] = "build:\n\t@echo the application's own build\n",
    ["src/entrypoint.txt"] = "the application's own source tree\n",
  }
  -- Hygiene files the overlay would otherwise own.
  local hygiene = opts.hygiene or {
    [".gitignore"] = "/legacy-build-output\n",
    [".editorconfig"] = "root = true\n[*]\nindent_size = 7\n",
  }

  local function retrofit(t, seed)
    local dest = t:tempdir()
    for path, contents in pairs(seed) do
      fs.write(dest .. "/" .. path, contents)
    end
    archetect.render{
      source = opts.source or ".",
      answers = s.answers,
      destination = dest,
      defaults = false,
    }
    return dest
  end

  g:test("retrofits an application without touching its project files", {
    proves = "E4: E3's containment restated on a dirty tree — the overlay adds its platform layer"
      .. " to a repo that already has a build, a README and a source tree, and leaves them alone",
  }, function(t)
    local dest = retrofit(t, legacy)
    t:expect_all(function()
      for path, contents in pairs(legacy) do
        t:expect(fs.read(dest .. "/" .. path), path .. " untouched"):equals(contents)
      end
      -- …and the platform layer still landed alongside them
      for _, f in ipairs({
        ".github/workflows/build.yaml",
        ".platform/kubernetes/base/application.yaml",
        ".platform/docker/prd/Dockerfile",
      }) do
        t:expect(fs.exists(dest .. "/" .. f), f .. " added"):is_true()
      end
    end)
  end)

  g:test("leaves the application's own hygiene files alone", {
    proves = "E4: the app's ignores and formatting rules outrank ours. The archetect CLI always"
      .. " skipped an existing path; prova's in-process engine clobbered it until the headless"
      .. " driver learned to honor the render's if_exists policy (prova v0.19.0 — the [requires]"
      .. " floor). The engines agree now, so the bar holds from a proof. YP6M-3172",
  }, function(t)
    local dest = retrofit(t, hygiene)
    t:expect_all(function()
      for path, contents in pairs(hygiene) do
        t:expect(fs.read(dest .. "/" .. path), path .. " untouched"):equals(contents)
      end
    end)
  end)
end

-- ── E8: the container build runs, for any application of the language (YP6M-4395) ──────────────

--- The `COPY --from=<stage> /usr/local/…` lines in a Dockerfile: a runtime stage reaching into the
--- builder's /usr/local only works when the application's build happened to install there. Copying
--- INTO /usr/local, or from a published image (`--from=ghcr.io/…`), is not flagged — the bar is
--- about where the BUILD put its output.
---@param dockerfile string
---@return string[] offending lines, in order
function p6m.copies_from_usr_local(dockerfile)
  local hits = {}
  for line in (dockerfile .. "\n"):gmatch("([^\n]*)\n") do
    local from, rest = line:match("^%s*COPY%s+.-%-%-from=(%S+)%s+(.*)$")
    if from and not from:find("[/:]") then
      -- strip any further flags (--chown=…, --link) before the first source path
      local src = rest:gsub("^%-%-%S+%s+", ""):gsub("^%-%-%S+%s+", ""):match("^(%S+)")
      if src and src:find("^/usr/local/") then
        hits[#hits + 1] = line
      end
    end
  end
  return hits
end

-- The directory this package was loaded from — fixtures ship beside init.lua, so a consumer that
-- resolved the package from a git tag reads them out of its own cache, not out of its repo.
-- `pkg` is bound only when prova loads this as a package; `prova package lint` loads the bare file
-- without it, and the self-tests run from the repo root, where "." is the package.
local PACKAGE_ROOT = (pkg and pkg.dir) or "."

--- E8's fixture catalog: per overlay language, small EXISTING applications the overlay is rendered
--- over and whose image must build and boot. Exactly one is default-shaped (answers nothing — the
--- archetype's own defaults must containerize it); every other is DIVERGENT, laid out and built
--- the way real retrofit targets are, answering `build_command`/`runtime_artifact` as its team
--- would. `__APP__` in a fixture file is replaced by the application name at render time.
p6m.empty.FIXTURES = {
  python = {
    { name = "installed", answers = {} },
    {
      name = "uv-sync",
      divergent = "YP6M-4395: a customer retrofit — `uv sync --locked` installs into the project"
        .. " environment, not /usr/local, and the console script is not named after the app",
      answers = { build_command = "uv sync --locked --no-dev", runtime_artifact = "fixture-console" },
    },
  },
}

---@param language string
---@return { name: string, dir: string, divergent: string|nil, answers: table }[]
function p6m.empty.fixtures(language)
  local out = {}
  for _, f in ipairs(p6m.empty.FIXTURES[language] or {}) do
    out[#out + 1] = {
      name = f.name,
      dir = PACKAGE_ROOT .. "/fixtures/overlay/" .. language .. "/" .. f.name,
      divergent = f.divergent,
      answers = f.answers,
    }
  end
  return out
end

-- Seed `dest` with a fixture app, substituting the application name.
local function seed_fixture(fixture, dest, application)
  for _, abs in ipairs(fs.glob(fixture.dir, "**/*")) do
    local ok, contents = pcall(fs.read, abs) -- directories raise; only files are copied
    if ok then
      fs.write(dest .. "/" .. abs:sub(#fixture.dir + 2), (contents:gsub("__APP__", application)))
    end
  end
end

-- The overlay rendered over a fixture app: the tactical answers, with the container-build pair
-- taken from the FIXTURE (nil = the archetype's default) rather than from the variant.
local function render_over_fixture(t, s, fixture, overrides, opts)
  local dest = t:tempdir(s.label .. ":e8:" .. fixture.name)
  seed_fixture(fixture, dest, s.application)
  local answers = {}
  for k, v in pairs(s.answers) do
    answers[k] = v
  end
  answers.build_command, answers.runtime_artifact = nil, nil
  for k, v in pairs(fixture.answers or {}) do
    answers[k] = v
  end
  for k, v in pairs(overrides or {}) do
    answers[k] = v
  end
  archetect.render{ source = (opts and opts.source) or ".", answers = answers, destination = dest }
  return dest
end

-- The profile the acceptance workflow runs prova under: run-action's `profile:` input, or a
-- `--profile <name>` / `--profile=<name>` in its `args:`. nil = no profile, only [run].
local function ci_profile(workflow)
  for _, job in pairs((workflow and workflow.jobs) or {}) do
    for _, step in ipairs(job.steps or {}) do
      if step.uses and step.uses:find("^prova%-rs/run%-action@") then
        local with = step["with"] or {}
        if with.profile then return with.profile end
        local args = tostring(with.args or "")
        return args:match("%-%-profile[=%s]+(%S+)")
      end
    end
  end
end

--- E8's CI guarantee: the lane the acceptance workflow runs must `must_run` docker, so a runner
--- without a daemon FAILS rather than skipping E8's build-and-boot half and exiting green. The
--- lane's must_run is its profile's, else [run]'s (a profile overlays [run]).
---@param manifest table the decoded prova.toml
---@param workflow table the decoded .github/workflows/acceptance.yaml
---@return boolean ok, string why
function p6m.empty.ci_guarantees_docker(manifest, workflow)
  local profile = ci_profile(workflow)
  local lane = profile and manifest.profiles and manifest.profiles[profile]
  local where = profile and ("[profiles." .. profile .. "]") or "[run]"
  local must_run = (lane and lane.must_run) or (manifest.run and manifest.run.must_run)
  if profile and not (lane and lane.must_run) then
    where = where .. " (or the [run] it overlays)"
  end
  for _, need in ipairs(must_run or {}) do
    if tostring(need):match("^%s*docker%f[^%w_-]") then
      return true, where .. " must_run docker"
    end
  end
  return false, "the acceptance workflow runs prova under " .. where .. ", whose must_run does not"
    .. ' list docker — add must_run = ["docker"] there, or a runner without a daemon skips E8\'s'
    .. " build-and-boot tests and the suite still passes"
end

--- E8: the rendered production image BUILDS and the service STARTS, over a default-shaped and a
--- divergent application of the overlay's language; the Dockerfile takes nothing from the builder's
--- /usr/local; and an answer that disagrees with the build fails with a message naming the answer.
--- A property of the archetype, not of a variant: invoke once, with any variant's spec.
--- Adopting E8 also brings two E7-family guards: a language with no fixtures fails rather than
--- quietly running the static half alone, and the CI lane must `must_run` docker. Both are held
--- only here, so an overlay that has not adopted E8 is not held to them.
---@param opts { source: string?, root: string? }?
function p6m.empty.standards.container_build(g, project, s, opts)
  local root = (opts and opts.root) or "."
  local fixtures = p6m.empty.fixtures(s.language)

  if #fixtures == 0 then
    g:test("E8 has fixtures for " .. s.language, { covers = "docs/standards.md#overlay-container-build" },
      function()
        error("no E8 fixtures for " .. s.language .. ": add a default-shaped and a divergent app under"
          .. " fixtures/overlay/" .. s.language .. "/ and list them in p6m.empty.FIXTURES", 0)
      end)
  end

  g:test("the acceptance CI lane must_run docker, so E8's build-and-boot half cannot skip", {
    covers = "docs/standards.md#overlay-container-build",
    proves = "E7 for an overlay that adopts E8: `requires = { \"docker\" }` skips on a runner without"
      .. " a daemon, and a suite whose boot tests all skipped still exits 0",
  }, function()
    local ok, why = p6m.empty.ci_guarantees_docker(
      toml.decode(fs.read(root .. "/prova.toml")),
      yaml.decode(fs.read(root .. "/.github/workflows/acceptance.yaml")))
    if not ok then error(why, 0) end
  end)

  g:test("the runtime stage copies nothing out of the builder's /usr/local", {
    covers = "docs/standards.md#overlay-container-build",
    falsified_by = function(t)
      local df = t:use(project).path .. "/.platform/docker/prd/Dockerfile"
      fs.write(df, fs.read(df) .. "\nCOPY --from=builder /usr/local/bin/app /usr/local/bin/app\n")
    end,
  }, function(t)
    local root = t:use(project).path
    t:expect_all(function()
      for _, kind in ipairs({ "prd", "local" }) do
        local hits = p6m.copies_from_usr_local(fs.read(root .. "/.platform/docker/" .. kind .. "/Dockerfile"))
        t:expect(hits, kind .. " Dockerfile copies out of /usr/local"):is_empty()
      end
    end)
  end)

  g:test("local and prd are one build, differing only in their header", {
    covers = "docs/standards.md#overlay-container-build",
    proves = "the inner loop must exercise the image CI publishes — a fix that lands in one copy and"
      .. " not the other is how a Tilt build stays green over a broken deploy",
  }, function(t)
    local root = t:use(project).path
    local function body(kind)
      return (fs.read(root .. "/.platform/docker/" .. kind .. "/Dockerfile"):gsub("^#[^\n]*\n", ""))
    end
    t:expect(body("local")):equals(body("prd"))
  end)

  local env_port = s.port_env_key
  for _, fixture in ipairs(fixtures) do
    g:test("the image builds and the service starts: " .. s.language .. "/" .. fixture.name, {
      covers = "docs/standards.md#overlay-container-build",
      requires = { "docker" },
      proves = fixture.divergent or "the archetype's defaults containerize a default-shaped app",
    }, function(t)
      local dest = render_over_fixture(t, s, fixture, nil, opts)
      local image = docker.build{
        context = dest,
        dockerfile = ".platform/docker/prd/Dockerfile",
        tag = "p6m-e8-" .. s.language .. "-" .. fixture.name .. ":latest",
      }
      local c = docker.run{
        image = image,
        ports = { s.service_port, s.management_port },
        env = { [env_port] = tostring(s.service_port), MANAGEMENT_PORT = tostring(s.management_port) },
      }
      t:defer(function() c:stop() end)
      local ok, err = pcall(http.wait_for,
        "http://127.0.0.1:" .. c:host_port(s.management_port) .. "/health/readiness", { timeout = "60s" })
      t:expect(ok, "readiness on MANAGEMENT_PORT — " .. tostring(err) .. "\n" .. tostring(c:logs()))
        :is_true()
    end)
  end

  local default = fixtures[1]
  if default then
    g:test("a runtime_artifact the build did not produce fails, naming the answer", {
      covers = "docs/standards.md#overlay-container-build",
      requires = { "docker" },
      proves = "AC: no answer can disagree with the Dockerfile in a way that surfaces only as a bare"
        .. " `COPY … not found` — the stage step names the answer and what the build did produce",
    }, function(t)
      local dest = render_over_fixture(t, s, default, { runtime_artifact = "e8-never-built" }, opts)
      local ok, err = pcall(docker.build, {
        context = dest,
        dockerfile = ".platform/docker/prd/Dockerfile",
        tag = "p6m-e8-" .. s.language .. "-wrong-artifact:latest",
      })
      t:expect(ok, "the build fails"):is_false()
      -- Match only what the step PRINTED (BuildKit's `#<step> <secs> …` output lines), never the
      -- echoed RUN command: the error also quotes the failing command's source text, which names
      -- the answer whether or not the step ever explains itself.
      local printed = {}
      for line in tostring(err):gmatch("[^\n]+") do
        local out = line:match("^%s*#%d+ %d+%.%d+ (.*)$")
        if out then printed[#printed + 1] = out end
      end
      local said = table.concat(printed, "\n")
      t:expect(said, "the step printed a message naming the answer"):contains("runtime_artifact")
      t:expect(said, "…and its value"):contains("e8-never-built")
    end)
  end
end

--- E7: the archetype repo's own suite and CI hygiene. The released-tag bar is a REMINDER, not a
--- test (see below), so a fleet iterating the standards on `dev` stays green while the pin owes
--- attention; `--heed=p6m-pin` (or a profile's `heed = ["p6m-pin"]`) enforces it when the
--- iteration window closes.
---@param opts { root: string? }?
function p6m.empty.standards.hygiene(g, opts)
  opts = opts or {}
  local root = opts.root or "."

  g:test("the suite is configured on the keys prova reads", function(t)
    local manifest = toml.decode(fs.read(root .. "/prova.toml"))
    t:expect(manifest.run and manifest.run.proofs, "[run] proofs (S9: `paths` is dead in ≥0.7)")
      :never():is_nil()
    t:expect(manifest.dependencies and manifest.dependencies.p6m, "[dependencies] p6m"):never():is_nil()
  end)

  g:test("prova's own generated artifacts are gitignored, not committed", {
    proves = "S9: every prova run writes .luarc.json and annotations/, and .luarc.json holds"
      .. " absolute paths into ONE machine's prova data dir and plugin cache. Ignoring them is not"
      .. " tidiness — a tracked one is committed the moment anyone else runs the suite, and it"
      .. " silently overwrites whatever paths the last person committed. Found tracked in 19 of the"
      .. " fleet's prova packages on 2026-07-27.",
  }, function(t)
    local gitignore = fs.read(root .. "/.gitignore")
    t:expect_all(function()
      for _, artifact in ipairs({ ".last-failed.json", ".luarc.json", "annotations/" }) do
        t:expect(gitignore, artifact .. " ignored"):contains(artifact)
      end
    end)
  end)

  -- E7's released-tag bar is NOT a test here: it is the `p6m-pin` REMINDER, declared at file
  -- root via `p6m.pin_reminder()` (a reminder registers outside any group).

  g:test("acceptance CI runs the suite on prova-rs/run-action, with no toolchain", {
    proves = "E7: an overlay suite renders and inspects, so a runner needs nothing but prova —"
      .. " a language setup step here is a claim about a project that was never generated",
  }, function(t)
    local wf = yaml.decode(fs.read(root .. "/.github/workflows/acceptance.yaml"))
    local prova_step
    t:expect_all(function()
      for _, job in pairs(wf.jobs) do
        for _, step in ipairs(job.steps or {}) do
          if step.uses then
            if step.uses:find("^prova%-rs/run%-action@v") then
              prova_step = step
            end
            t:expect(step.uses:find("setup%-"), "no toolchain step, but found " .. step.uses):is_nil()
          end
        end
      end
    end)
    t:expect(prova_step, "a prova-rs/run-action@v… step"):never():is_nil()
  end)

  g:test("acceptance CI tracks run-action@v1 rather than pinning an engine version", {
    proves = "E7: the engine version belongs in run-action, which is bumped on every prova release"
      .. " (automatically, since 2026-07-28), so tracking the tag is what keeps a suite on the engine"
      .. " the fleet runs. A local `version:` silently freezes it — and is invisible next to a tag"
      .. " that still looks current. This assertion previously REQUIRED such a pin, which is how"
      .. " these six ended up frozen on v0.11.0 while run-action@v1 already served v0.14.0, across a"
      .. " breaking deserializer rename.",
  }, function(t)
    local wf = yaml.decode(fs.read(root .. "/.github/workflows/acceptance.yaml"))
    local found = false
    t:expect_all(function()
      for _, job in pairs(wf.jobs) do
        for _, step in ipairs(job.steps or {}) do
          if step.uses and step.uses:find("^prova%-rs/run%-action@") then
            found = true
            t:expect(step.uses, "tracks the v1 tag"):equals("prova-rs/run-action@v1")
            t:expect(step["with"] and step["with"].version, "no local engine pin"):is_nil()
          end
        end
      end
      t:expect(found, "a prova-rs/run-action step"):is_true()
    end)
  end)
end

--- Everything that is a function of ONE answer set (E3–E6): invoke per variant.
---@param opts { source: string?, legacy: table<string,string>?, hygiene: table<string,string>?,
---              cd_spec: string? }?
--- retrofit-toolchain-answered (YP6M-3660): the languages whose overlay has GRADUATED — it
--- consumes a `toolchain_version` answer in both Dockerfiles. Implementing a language flips its
--- entry to true in the same commit (the kept promise fails the suite until it does — that is
--- the graduation mechanism working as designed).
local TOOLCHAIN_ANSWERED = {}

function p6m.empty.standards.rendering(g, project, s, opts)
  p6m.empty.standards.layout(g, project, s)
  p6m.empty.standards.manifests(g, project, s)
  p6m.empty.standards.cicd(g, project, s, opts)
  p6m.empty.standards.retrofit(g, s, opts)

  -- The render half of retrofit-toolchain-answered, probed E1b-style with a value unlike any
  -- default so it cannot pass by coincidence — and SELF-rendered (own render, extra answer)
  -- so the bar holds in every overlay suite before any suite passes the answer itself. The
  -- action half (setup actions honoring the repo's own toolchain declarations) is the action
  -- repos' and the e2e tier's to hold; a render cannot observe it.
  g:test("the toolchain version is answered, never assumed", {
    covers = "docs/standards.md#retrofit-toolchain-answered",
    promises = not TOOLCHAIN_ANSWERED[s.language]
        and "YP6M-3660: measured 2026-09-03 on the first external retrofits — .NET 9 pinned"
          .. " under a .NET 10 app (max-dotnet-app); Node 18 under a Next.js 16 app that"
          .. " requires >=20.9 (jose-next-app)"
      or nil,
  }, function(t)
    local answers = {}
    for k, v in pairs(s.answers) do
      answers[k] = v
    end
    answers.toolchain_version = "99.99-probe"
    local dest = t:tempdir(s.label .. ":toolchain")
    archetect.render({ source = (opts and opts.source) or ".", answers = answers, destination = dest })
    t:expect_all(function()
      for _, kind in ipairs({ "prd", "local" }) do
        local df = fs.read(dest .. "/.platform/docker/" .. kind .. "/Dockerfile")
        t:expect(df, kind .. " Dockerfile bakes the answered toolchain version"):contains("99.99-probe")
      end
    end)
  end)
end

--- Everything that is a property of the ARCHETYPE REPO rather than of a variant (E2, E7): invoke
--- once, whatever the variant count.
---@param opts { source: string?, root: string?, catalog: string[]? }?
function p6m.empty.standards.archetype(g, s, opts)
  p6m.empty.standards.prompt_surface(g, s, opts)
  p6m.empty.standards.hygiene(g, opts)
end

--- E7's released-tag bar, as a standing REMINDER — an obligation the world creates, not a defect
--- in the change under test: iterating the standards on `dev` is a sanctioned state while the
--- studio staging settles, so a moving pin owes ATTENTION, never a red run. DUE while
--- [dependencies] p6m rides a branch, path, or untagged git source; silent again the moment the
--- pin returns to a released tag — the repin IS the discharge. A lane that promises the bar
--- heeds it by name or tag (`--heed=p6m-pin`, or `heed = ["p6m-pin"]` on a profile).
---
--- A reminder registers at the FILE ROOT (never inside a group body): call this once, beside —
--- not within — the `prova.group` that holds the archetype's other repo-level standards.
---@param opts { root: string? }?
function p6m.pin_reminder(opts)
  local root = (opts or {}).root or "."
  prova.remind("the p6m standards return to a released tag", {
    tags = { "p6m-pin" },
    when = function()
      local pin = toml.decode(fs.read(root .. "/prova.toml")).dependencies.p6m
      if type(pin) == "string" then
        return not pin:match("@v%d") and ("the pin is `" .. pin .. "` — not a released @vN")
      end
      if type(pin) == "table" then
        if pin.tag then return false end
        local ref = pin.branch and ('branch = "' .. pin.branch .. '"')
          or pin.path and ('path = "' .. pin.path .. '"')
          or "an untagged git source"
        return "the pin rides " .. ref .. " — sanctioned while the studio staging settles (YP6M-3372)"
      end
      return "no [dependencies] p6m pin found"
    end,
  }, "repin [dependencies] p6m to the released tag (p6m-archetypes/prova-p6m-standards@vN)")
end

-- ── The standards suites ────────────────────────────────────────────────────────────────────────

p6m.standards = {}

-- ── R1–R9: the repository standard (YP6M-5205 / YP6M-5206) ──────────────────────────────────────
--
-- What every archetype, CI library, resource library and p6m action REPOSITORY carries, whatever
-- it renders (docs/standards.md §2c). Each rule is a pure function of a checked-out tree that
-- answers a list of findings (strings, each naming what to change); `p6m.standards.repository`
-- turns each rule into one test, so a repo adopts the whole bar with one call and its failures
-- name the rule they break. The values that move (the checkout major, the prova floor) are named
-- once, here.

p6m.repo = {}
p6m.repo.RUN_ACTION = "prova-rs/run-action@v1"
p6m.repo.CHECKOUT = "actions/checkout@v5"
p6m.repo.RELEASE = "p6m-actions/repository-release@v1"
p6m.repo.PROVA_FLOOR = { 0, 30 }
p6m.repo.ARCHETECT_MAJOR = 3
p6m.repo.KINDS = { archetype = true, library = true, action = true }

--- The suite's manifest: the repo root's prova.toml, or .prova/prova.toml where the root is the
--- product (an action's action.yml). nil when there is none.
function p6m.repo.manifest_path(root)
  for _, rel in ipairs({ "/prova.toml", "/.prova/prova.toml" }) do
    if fs.exists(root .. rel) then return root .. rel end
  end
  return nil
end

--- Every workflow under .github/workflows, as { name = <file name>, doc = <decoded yaml> }.
function p6m.repo.workflows(root)
  local out = {}
  for _, pattern in ipairs({ ".github/workflows/*.yaml", ".github/workflows/*.yml" }) do
    for _, path in ipairs(fs.glob(root, pattern)) do
      out[#out + 1] = { name = path:match("([^/]+)$"), doc = yaml.decode(fs.read(path)) }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

local function each_step(wfs, fn)
  for _, wf in ipairs(wfs) do
    local names = {}
    for name in pairs(wf.doc.jobs or {}) do names[#names + 1] = name end
    table.sort(names)
    for _, job in ipairs(names) do
      for _, step in ipairs(wf.doc.jobs[job].steps or {}) do fn(wf, job, step) end
    end
  end
end

local function version_at_least(req, floor)
  -- The lower bound of a `>= X.Y[.Z]` requirement; anything else names no floor.
  local major, minor = tostring(req or ""):match(">=%s*(%d+)%.(%d+)")
  if not major then return false end
  major, minor = tonumber(major), tonumber(minor)
  return major > floor[1] or (major == floor[1] and minor >= floor[2])
end

p6m.repo.rules = {}

--- R1: the suite floats on run-action@v1 and pins no engine version.
p6m.repo.rules["prova-floats"] = function(root)
  local findings, seen = {}, false
  each_step(p6m.repo.workflows(root), function(wf, job, step)
    if step.uses and step.uses:find("^prova%-rs/run%-action@") then
      seen = true
      if step.uses ~= p6m.repo.RUN_ACTION then
        findings[#findings + 1] = wf.name .. " (" .. job .. ") uses " .. step.uses
          .. "; use " .. p6m.repo.RUN_ACTION .. " so the suite follows the latest compatible Prova"
      end
      if step["with"] and step["with"].version then
        findings[#findings + 1] = wf.name .. " (" .. job .. ") pins `version: "
          .. tostring(step["with"].version) .. "`; remove it, run-action@v1 carries the engine"
      end
    end
  end)
  if not seen then
    findings[#findings + 1] = "no workflow runs the suite on " .. p6m.repo.RUN_ACTION
  end
  return findings
end

--- R2: the manifest requires a current Prova.
p6m.repo.rules["prova-floor"] = function(root)
  local path = p6m.repo.manifest_path(root)
  if not path then return { "no prova.toml (at the root or in .prova/)" } end
  local m = toml.decode(fs.read(path))
  local req = m.requires and m.requires.prova
  if not version_at_least(req, p6m.repo.PROVA_FLOOR) then
    return { "[requires] prova is " .. (req and ('"' .. req .. '"') or "unset") .. "; require \">= "
      .. p6m.repo.PROVA_FLOOR[1] .. "." .. p6m.repo.PROVA_FLOOR[2] .. "\"" }
  end
  return {}
end

--- R3: claims are declared and there is at least one.
p6m.repo.rules["claims-declared"] = function(root)
  local path = p6m.repo.manifest_path(root)
  if not path then return { "no prova.toml (at the root or in .prova/)" } end
  local m = toml.decode(fs.read(path))
  local sources = (m.specs and m.specs.source) or {}
  if #sources == 0 then
    return { "no [[specs.source]] in " .. path:sub(#root + 2) .. "; declare the claims in docs/design" }
  end
  -- Specs paths resolve against the repository root, also from the `.prova/` nook.
  local base = root
  local count = 0
  for _, src in ipairs(sources) do
    local dir = base .. "/" .. (src.path or "")
    local files = fs.exists(dir) and (dir:match("%.md$") and { dir } or fs.glob(dir, "**/*.md")) or {}
    for _, f in ipairs(files) do
      for _ in fs.read(f):gmatch("<!%-%- claim: [%w%-_]+") do count = count + 1 end
    end
  end
  if count == 0 then return { "the declared specs hold no `<!-- claim: id -->` anchor" } end
  return {}
end

--- R4: CI holds the claims both ways: every claim proven, every proof backed by a claim.
p6m.repo.rules["claims-held-in-ci"] = function(root)
  local attest, backfill = false, false
  each_step(p6m.repo.workflows(root), function(_, _, step)
    local run = step.run or ""
    if run:find("prova attest") then attest = true end
    if run:find("prova specs backfill") then backfill = true end
  end)
  local findings = {}
  if not attest then findings[#findings + 1] = "no CI step runs `prova attest` (every claim proven)" end
  if not backfill then
    findings[#findings + 1] = "no CI step runs `prova specs backfill` (every proof backed by a claim)"
  end
  return findings
end

--- R5: one release path.
p6m.repo.rules["one-release-path"] = function(root)
  local findings, seen = {}, false
  each_step(p6m.repo.workflows(root), function(wf, job, step)
    if step.uses and step.uses:find("/repository%-release@") then
      seen = true
      if step.uses ~= p6m.repo.RELEASE then
        findings[#findings + 1] = wf.name .. " (" .. job .. ") releases through " .. step.uses
          .. "; use " .. p6m.repo.RELEASE
      end
    end
  end)
  if not seen then findings[#findings + 1] = "no workflow releases through " .. p6m.repo.RELEASE end
  return findings
end

--- R6: one checkout major across the fleet.
p6m.repo.rules["checkout-major"] = function(root)
  local findings = {}
  each_step(p6m.repo.workflows(root), function(wf, job, step)
    if step.uses and step.uses:find("^actions/checkout@") and step.uses ~= p6m.repo.CHECKOUT then
      findings[#findings + 1] = wf.name .. " (" .. job .. ") uses " .. step.uses .. "; use "
        .. p6m.repo.CHECKOUT
    end
  end)
  return findings
end

--- R7: no trigger on a branch the org retired (`dev`, YP6M-4859).
p6m.repo.rules["no-dev-trigger"] = function(root)
  local findings = {}
  for _, wf in ipairs(p6m.repo.workflows(root)) do
    local on = wf.doc[true] or wf.doc["on"]
    for _, event in ipairs({ "push", "pull_request" }) do
      local branches = type(on) == "table" and type(on[event]) == "table" and on[event].branches
      for _, b in ipairs(branches or {}) do
        if b == "dev" then
          findings[#findings + 1] = wf.name .. " triggers " .. event .. " on `dev`, a retired branch"
        end
      end
    end
  end
  return findings
end

--- R8 (archetypes): the standards pin is enforced in CI, not only reminded.
p6m.repo.rules["pin-heeded"] = function(root)
  local path = p6m.repo.manifest_path(root)
  if not path then return { "no prova.toml (at the root or in .prova/)" } end
  local m = toml.decode(fs.read(path))
  local ci = m.profiles and m.profiles.ci
  for _, tag in ipairs((ci and ci.heed) or {}) do
    if tag == "p6m-pin" then return {} end
  end
  return { "[profiles.ci] doesn't heed p6m-pin; add heed = [\"p6m-pin\"] so CI fails on a branch pin" }
end

--- R9 (archetypes): Archetect 3 is the supported major.
p6m.repo.rules["archetect-3"] = function(root)
  local path = root .. "/archetype.yaml"
  if not fs.exists(path) then return { "no archetype.yaml" } end
  local doc = yaml.decode(fs.read(path))
  local req = doc.requires and doc.requires.archetect
  local major = req and tostring(req):match("(%d+)")
  if tonumber(major) ~= p6m.repo.ARCHETECT_MAJOR then
    return { "requires.archetect is " .. (req and ('"' .. tostring(req) .. '"') or "unset")
      .. "; require Archetect " .. p6m.repo.ARCHETECT_MAJOR }
  end
  return {}
end

p6m.repo.APPLIES = {
  archetype = { "prova-floats", "prova-floor", "claims-declared", "claims-held-in-ci",
    "one-release-path", "checkout-major", "no-dev-trigger", "pin-heeded", "archetect-3" },
  library = { "prova-floats", "prova-floor", "claims-declared", "claims-held-in-ci",
    "one-release-path", "checkout-major", "no-dev-trigger" },
  action = { "prova-floats", "prova-floor", "claims-declared", "claims-held-in-ci",
    "one-release-path", "checkout-major", "no-dev-trigger" },
}

--- Every finding for a repo of `kind`, as { rule = <id>, finding = <text> }.
function p6m.repo.check(root, kind)
  assert(p6m.repo.KINDS[kind], "kind must be archetype, library or action, not " .. tostring(kind))
  local out = {}
  for _, id in ipairs(p6m.repo.APPLIES[kind]) do
    for _, f in ipairs(p6m.repo.rules[id](root)) do out[#out + 1] = { rule = id, finding = f } end
  end
  return out
end

--- §2c as tests: one per rule that applies to `kind`, each covering its claim in this package's
--- docs/standards.md, so `prova attest` upstream can ask whether the repo met it.
---@param opts { root: string?, kind: "archetype"|"library"|"action" }
function p6m.standards.repository(g, opts)
  opts = opts or {}
  local root, kind = opts.root or ".", opts.kind
  assert(p6m.repo.KINDS[kind], "p6m.standards.repository: kind must be archetype, library or action")
  for _, id in ipairs(p6m.repo.APPLIES[kind]) do
    g:test("R: " .. id, { proves = "docs/standards.md §2c, " .. id }, function(t)
      local findings = p6m.repo.rules[id](root)
      t:expect_all(function()
        for _, f in ipairs(findings) do t:expect(f, "finding"):is_nil() end
      end)
    end)
  end
end


--- S2: the same semantic CRUD script, through whatever transport the sut speaks. `persisted` is an
--- optional hook `(t, display_name, expected_count)` the caller supplies to cross-check rows where
--- they land (schema naming is the service's own business; counting is the caller's).
function p6m.standards.api(g, sut_fixture, opts)
  opts = opts or {}

  g:test("CRUD round-trips through the standard API", {
    covers = "docs/standards.md#simplified-identity",
    proves = "S1: the entity answer is the CRUD subject the API exposes. The driver addresses the "
      .. "service by the names p6m.identity derives from the same spec the render was answered "
      .. "from, so a service that named its API from anything else fails here",
  }, function(t)
    local sut = t:use(sut_fixture)
    local d = p6m.driver(sut)

    local created = d.create("widget")
    t:expect(created.status_ok, "create accepted"):is_true()
    t:expect(created.display_name, "create echoes the entity"):equals("widget")
    t:expect(created.id, "create returns an id"):is_truthy()
    if opts.persisted then opts.persisted(t, "widget", 1) end

    t:expect(d.get(created.id).display_name, "read back"):equals("widget")

    local updated = d.update(created.id, "renamed")
    t:expect(updated.status_ok, "update accepted"):is_true()
    t:expect(d.get(created.id).display_name, "update visible"):equals("renamed")
    if opts.persisted then
      opts.persisted(t, "renamed", 1)
      opts.persisted(t, "widget", 0)
    end

    t:expect(d.delete(created.id).status_ok, "delete accepted"):is_true()
    t:expect(d.get_missing(created.id).not_found, "gone after delete"):is_true()
    if opts.persisted then opts.persisted(t, "renamed", 0) end
  end)
end

--- S4–S6: the runtime surface every service exposes identically — health on the management port,
--- real Prometheus metrics, structured JSON logs (the sut boots with LOGGING_STRUCTURED=true).
function p6m.standards.runtime(g, sut_fixture)
  g:test("liveness answers on the management port", function(t)
    local sut = t:use(sut_fixture)
    -- readiness already gated boot; liveness is the sibling the platform will probe next
    t:expect(sut.management:get("/health/liveness").status):equals(200)
    t:expect(sut.management:get("/health/readiness").status):equals(200)
  end)

  g:test("metrics exports real Prometheus content", function(t)
    local sut = t:use(sut_fixture)
    local res = sut.management:get("/metrics")
    t:expect(res.status):equals(200)
    t:expect(res.body, "at least one metric family"):matches("# TYPE%s+%S+")
  end)

  g:test("logs are structured JSON lines", function(t)
    local sut = t:use(sut_fixture)
    local logs = sut.container:logs()
    local structured = 0
    for line in logs:gmatch("[^\r\n]+") do
      if is_json_object(line) then structured = structured + 1 end
    end
    t:expect(structured > 0, "no JSON log lines despite LOGGING_STRUCTURED=true"):is_true()
  end)

  g:test("the LOGGING_STRUCTURED flag is read, not just defined", function(t)
    local sut = t:use(sut_fixture)
    if sut.plain_logs == nil then
      t:skip("toggle check disabled on this sut (check_logging_toggle = false)")
    end
    local non_json = 0
    for line in sut.plain_logs:gmatch("[^\r\n]+") do
      if not is_json_object(line) then non_json = non_json + 1 end
    end
    t:expect(
      non_json > 0,
      "every plain-mode (LOGGING_STRUCTURED=false) line still parsed as JSON — the flag is ignored"
    ):is_true()
  end)
end

--- S10: the rendered project's own CI command path, from a fresh clone, hermetically (docker is
--- still the only host requirement). One hollow render per archetype suffices — resource
--- variants change dependencies, not the command path. The main-only CI tail (publish, cut-tag,
--- manifest dispatch) is deliberately NOT here: that is the e2e harness's tier.
---@param spec { stack: string, project_dir: string, name: string, image: string? }
---   `stack`: a key of `p6m.ci.stacks`. `project_dir`: the project directory inside the render.
---   `name`: unique per suite (tags the image, so concurrent suites sharing a docker daemon
---   never trample each other's tag). `image`: toolchain override.
function p6m.standards.ci_parity(g, project_fixture, spec)
  local stack =
    assert(p6m.ci.stacks[spec.stack], "p6m.standards.ci_parity: unknown stack " .. tostring(spec.stack))
  g:test("CI commands succeed on a fresh clone (" .. spec.stack .. ")", function(t)
    local root = t:use(project_fixture):dir(spec.project_dir).path
    -- Written into the render because docker resolves the dockerfile against the context root;
    -- COPY . . picks it up, which is harmless — it is not part of what the commands build.
    local dockerfile = ".prova-s10-ci.Dockerfile"
    local f = assert(io.open(root .. "/" .. dockerfile, "w"))
    f:write(p6m.ci.dockerfile(stack, { image = spec.image }))
    f:close()
    local image = docker.build{
      context = root,
      dockerfile = dockerfile,
      tag = "prova-s10-" .. spec.name .. ":latest",
    }
    t:expect(image, "CI-parity image (each CI command is a RUN layer)"):never():is_nil()
  end)

  -- The same render carries the ci-library pipeline the empty shapes' overlay does: its claims
  -- hold here too, so a full-shape archetype attests them with no change of its own.
  ci_pipeline(g, function(t) return t:use(project_fixture):dir(spec.project_dir).path end)
end

-- ── The prompt surface: every archetype complies with one declared interface ─────────────────────

--- The prompt vocabulary a p6m service archetype may ask for. Anything outside it is an identity
--- opinion the fleet retired (S1) or a prompt whose answer nothing reads (E2's principle).
---
--- Held on the COMPOSED CATALOG rather than on a render, because the two halves of the bar are
--- visible in different places: a render exposes what is REQUIRED (an unanswered prompt with no
--- default is a hard error naming its key), while a DEFAULTED vestigial prompt — a suffix selector,
--- a debug port nothing publishes — renders perfectly and is invisible to it. The library a prompt
--- arrives through is the one place both are declarable.
p6m.PROMPT_LIBRARIES = {
  -- the identity surface: THE single implementation (S1)
  "p6m-identity",
  -- prompt nothing, or prompt only what the tactical key answers
  "ports", "editor-config", "gitignore", "scm", "archiver",
  "platform-application-manifests",
}

--- S1d: the switch a caller flips when IT owns source control.
---
--- Ybor Studio's generator-service creates the repository and packages the output itself, so the
--- archetype must be able to stand down — not merely answer `scm_provider = "None"`, which leaves
--- an empty "Source Control" step in the derived interface for Studio to render as a dead form
--- page. The switch removes the page; the CLI, which supplies no switches, keeps it.
---
--- Negative polarity is deliberate: switches are never prompted, so the DEFAULT must be the
--- interactive path and the programmatic caller opts out. Named for the effect rather than the
--- caller, so a CI run that wants no repo created can use it without pretending to be Studio.
p6m.SCM_SWITCH = "no-scm"

--- The libraries the fleet retired, named so the failure says WHY rather than "not in the list".
p6m.RETIRED_PROMPT_LIBRARIES = {
  ["author"] = "author identity reached four files fleet-wide and archetect pre-answers it from ~/.gitconfig",
  ["org"] = "org_name x solution_name were two prompts building one string; p6m-identity asks for the solution slug once",
  ["project"] = "prefix_name x suffix_name was one name doing two jobs; p6m-identity asks for the project and the entity separately",
}

--- E2, generalized off the overlays onto every service archetype: **the prompt surface IS the
--- declared interface.** Two halves, because a render can only observe one of them.
---
---@param s table a `p6m.spec` result
---@param opts { source: string?, root: string?, catalog: string[]?, resources: string[]? }?
function p6m.standards.prompt_surface(g, s, opts)
  opts = opts or {}
  local source = opts.source or "."
  local root = opts.root or "."

  g:test("renders from the declared answer key alone, with no defaults fallback", {
    covers = "docs/standards.md#prompt-surface-conformance",
    proves = "archetect makes an unanswered prompt that has no default a hard error naming the key,"
      .. " so a REQUIRED answer the archetype's output never reads cannot hide behind -D",
  }, function(t)
    local r = archetect.render{
      source = source,
      answers = s.required_answers,
      destination = t:tempdir(s.label .. ":e2"),
      defaults = false,
    }
    t:expect(#(r.writes or {}) > 0,
      "the archetype rendered its project from the declared key alone"):is_true()
  end)

  g:test("composes only libraries whose prompts survive the declared vocabulary", {
    covers = "docs/standards.md#prompt-surface-conformance",
    proves = "E2's other half: a DEFAULTED vestigial prompt renders perfectly and is invisible to"
      .. " the check above, so the bar is held on the declared composition surface instead",
  }, function(t)
    local allowed = {}
    for _, name in ipairs(opts.catalog or p6m.PROMPT_LIBRARIES) do allowed[name] = true end
    -- Resource and CI libraries render files and prompt nothing; they are per-language, so the
    -- consumer names its own rather than the plugin maintaining six lists.
    for _, name in ipairs(opts.resources or {}) do allowed[name] = true end
    allowed[s.language .. "-ci"] = true

    local manifest = yaml.decode(fs.read(root .. "/archetype.yaml"))
    t:expect_all(function()
      for name in pairs(manifest.catalog or {}) do
        local retired = p6m.RETIRED_PROMPT_LIBRARIES[name]
        if retired then
          t:expect(false, "composes retired prompt library `" .. name .. "` — " .. retired):is_true()
        else
          t:expect(allowed[name], "composed library `" .. name .. "` is outside the declared"
            .. " prompt vocabulary"):is_true()
        end
      end
    end)
  end)

  g:test("composes the one identity library, so the surface has a single implementation", {
    covers = "docs/standards.md#prompt-surface-conformance",
    proves = "S1: an archetype that asks for identity inline has its own copy of the contract, and"
      .. " the fleet's whole drift problem is copies of one contract",
  }, function(t)
    local manifest = yaml.decode(fs.read(root .. "/archetype.yaml"))
    t:expect((manifest.catalog or {})["p6m-identity"],
      "archetype.yaml composes p6m-identity"):never():is_nil()
  end)

  g:test("the SCM switch moves the prompt surface, never the output", {
    covers = "docs/standards.md#scm-handoff",
    proves = "S1d's negative control: a guard wired around content instead of around the page "
      .. "would quietly ship a second, smaller render shape to whoever passes the switch. The "
      .. "switch is allowed to remove a QUESTION and nothing else",
  }, function(t)
    local function tree(label, switches)
      return table.concat(written(archetect.render{
        source = source,
        answers = s.answers,
        destination = t:tempdir(s.label .. ":s1d:" .. label),
        switches = switches,
      }), "\n")
    end
    t:expect(tree("switched", { p6m.SCM_SWITCH }),
      "-s " .. p6m.SCM_SWITCH .. " renders exactly the files an unswitched run does")
      :equals(tree("plain", nil))
  end)
end


-- ── S1c: the layout vocabulary ───────────────────────────────────────────────────────────────────

--- The page and section keys every p6m archetype lays its prompts out in. One vocabulary, so a form
--- reads identically whatever the language or shape, and a wizard can route on keys it knows.
---
--- `sections` lists what MAY appear under a page; `shapes` limits a page to the shapes that have
--- prompts for it. A shape omits what it has no prompts for and never invents a key.
p6m.LAYOUT = {
  pages = {
    project         = { sections = { "platform", "service" },
                        shapes = { full = true, basic = true, overlay = true } },
    container_build = { sections = {},
                        shapes = { overlay = true } },
    -- the overlay carries this page without sections: its resource prompts sit on it directly
    resources       = { sections = { "persistence", "cache", "messaging", "object_storage" },
                        shapes = { full = true, overlay = true } },
    source_control  = { sections = {},
                        shapes = { full = true, basic = true, overlay = true } },
  },
  -- the pages a shape MUST declare (it may not omit these; it has prompts for them)
  required = {
    full    = { "project", "resources", "source_control" },
    basic   = { "project", "source_control" },
    overlay = { "project", "container_build", "resources", "source_control" },
  },
}

--- Delete every `if not <guard> then … end` block from the script, so what REMAINS is the code
--- that runs unconditionally. Indentation-matched rather than parsed: the fleet authors these
--- guards at one indent level and closes them with a bare `end` in the same column, which is what
--- lets a text check balance them without a Lua parser. A guard written some other way simply
--- isn't stripped, and the code inside it reads as unguarded — the check fails closed.
local function without_guarded_blocks(script, guard_local)
  local out, skip_indent = {}, nil
  for line in (script .. "\n"):gmatch("([^\n]*)\n") do
    if skip_indent then
      if line == skip_indent .. "end" then skip_indent = nil end
    else
      local indent = line:match("^(%s*)if not " .. guard_local .. " then%s*$")
      if indent then skip_indent = indent else out[#out + 1] = line end
    end
  end
  return table.concat(out, "\n")
end

--- S1c: the archetype declares the fleet's layout vocabulary, and pins its keys.
---
--- Read from the SCRIPT, not from a derived interface. That a declaration becomes a layout in the
--- derived interface is archetect's bar, held by its own suite — restating it here would be a
--- second statement of one thing. What only we can get wrong is which keys we declare, and whether
--- we pinned them; both are visible in the source and need no toolchain to check (S8b).
---@param shape string "full" | "basic" | "overlay"
---@param opts { root: string? }?
function p6m.standards.layout(g, shape, opts)
  opts = opts or {}
  local root = opts.root or "."
  local required = assert(p6m.LAYOUT.required[shape],
    "p6m.standards.layout: unknown shape " .. tostring(shape))

  local script = fs.read(root .. "/archetype.lua")

  -- Every page/section declaration, as { verb, key }. Two loops rather than one alternation:
  -- Lua patterns have no `|`, and a pattern that silently matches nothing would report a
  -- conforming archetype as declaring no layout at all.
  local declared = {}
  for _, verb in ipairs({ "page", "section" }) do
    for body in script:gmatch("[:%.]" .. verb .. "%(%s*{(.-)}%s*,") do
      declared[#declared + 1] = { verb = verb, key = body:match('key%s*=%s*"([%w_]+)"'), body = body }
    end
  end

  g:test("declares only the fleet's page and section keys", {
    covers = "docs/standards.md#layout-vocabulary",
    proves = "S1c: one vocabulary across thirty archetypes is what lets a wizard route on keys it "
      .. "knows; an archetype that invents `storage` where the fleet says `object_storage` renders "
      .. "a step no client recognises",
  }, function(t)
    local pages, sections = {}, {}
    for key, spec in pairs(p6m.LAYOUT.pages) do
      pages[key] = spec
      for _, sec in ipairs(spec.sections) do sections[sec] = true end
    end
    t:expect(#declared > 0, "the archetype declares a layout at all"):is_true()
    t:expect_all(function()
      for _, d in ipairs(declared) do
        if d.verb == "page" then
          t:expect(pages[d.key] ~= nil, "page key `" .. tostring(d.key) .. "`"):is_true()
          if pages[d.key] then
            t:expect(pages[d.key].shapes[shape] == true,
              "page `" .. d.key .. "` belongs to the " .. shape .. " shape"):is_true()
          end
        else
          t:expect(sections[d.key] ~= nil, "section key `" .. tostring(d.key) .. "`"):is_true()
        end
      end
    end)
  end)

  g:test("declares every page its shape has prompts for", {
    covers = "docs/standards.md#layout-vocabulary",
    proves = "S1c: a shape omits what it has no prompts for — but it may not drop a page it does "
      .. "have prompts for, which would bury those fields in whatever step came before",
  }, function(t)
    local seen = {}
    for _, d in ipairs(declared) do
      if d.verb == "page" then seen[d.key] = true end
    end
    t:expect_all(function()
      for _, key in ipairs(required) do
        t:expect(seen[key], "the " .. shape .. " shape declares page `" .. key .. "`"):is_true()
      end
    end)
  end)

  g:test("pins every key, so a wizard can route on it", {
    covers = "docs/standards.md#layout-vocabulary",
    proves = "S1c: the hybrid drive re-derives between rounds and pages appear and disappear as "
      .. "branches open, so a client routes on `key`. The bare-string form lets archetect derive "
      .. "one from the title — and titles are display text that changes",
  }, function(t)
    t:expect_all(function()
      for _, d in ipairs(declared) do
        t:expect(d.key ~= nil,
          "a " .. d.verb .. " declared without an explicit key: {" .. d.body:sub(1, 60) .. "…"):is_true()
      end
      -- the bare-string form takes a string literal where the table form takes `{`
      for verb in script:gmatch('[:%.](page)%(%s*"') do
        t:expect(false, "bare-string `" .. verb .. "(\"…\")` derives a key from the title"):is_true()
      end
      for verb in script:gmatch('[:%.](section)%(%s*"') do
        t:expect(false, "bare-string `" .. verb .. "(\"…\")` derives a key from the title"):is_true()
      end
    end)
  end)

  g:test("stands down from source control when the caller owns it", {
    covers = "docs/standards.md#scm-handoff",
    proves = "S1d: Ybor Studio's generator-service creates the repository itself, and answering "
      .. "`scm_provider = None` does not spare it the step — the page still derives, and Studio "
      .. "renders a form page that asks nothing. The `" .. p6m.SCM_SWITCH .. "` guard is what "
      .. "removes the page, so an archetype that drops it silently puts the dead step back",
  }, function(t)
    -- The switch name carries a hyphen, which is a Lua pattern quantifier — escape it, or the
    -- pattern silently matches `noscm` and reports every conforming archetype as unguarded.
    local switch_pat = p6m.SCM_SWITCH:gsub("%p", "%%%0")
    local guard = script:match(
      'local%s+([%w_]+)%s*=%s*archetype%.switches%.is_enabled%("' .. switch_pat .. '"%)')
    t:expect(guard, 'the script binds `archetype.switches.is_enabled("' .. p6m.SCM_SWITCH
      .. '")` to a local'):never():is_nil()
    if not guard then return end

    -- What survives the guard blocks is what runs on every render, switch or no switch.
    local always = without_guarded_blocks(script, guard)
    t:expect_all(function()
      for _, call in ipairs({ "scm.prompt", "scm.finalize" }) do
        t:expect(always:find(call, 1, true),
          "`" .. call .. "` runs outside the `" .. p6m.SCM_SWITCH .. "` guard"):is_nil()
      end
      t:expect(always:match('key%s*=%s*"source_control"'),
        'the `source_control` page is declared outside the guard, so it still derives under -s '
          .. p6m.SCM_SWITCH):is_nil()
    end)
  end)
end

--- The properties of the ARCHETYPE REPO (as opposed to its rendered output): the prompt surface it
--- declares and the suite/CI hygiene it keeps. The mirror of `p6m.empty.standards.archetype`.
---@param s table a `p6m.spec` result
function p6m.standards.archetype(g, s, opts)
  p6m.standards.prompt_surface(g, s, opts)
  p6m.empty.standards.hygiene(g, opts)
end

-- ── The transport-neutral service contract (YP6M-5208, extracted for YP6M-5209) ────────────────
--
-- Most of a transport contract is not about the transport. Where the service listens and how the
-- platform injects its ports, the readiness probe on the management port, a clean exit on SIGTERM,
-- the rendered CI's shape and the deploy loop hold the same way for a REST service and a gRPC one.
-- They are implemented once, here, and each transport's group calls them with its descriptor (its
-- claim prefix, its doc, the env var that carries its service port). The API probes, and any
-- runtime fact only one transport has, stay in that transport's own module (`p6m.rest`,
-- `p6m.grpc`). docs/design/transports/grpc.md ("The shared boundary") states the split.
--
-- Each rule is a function answering a list of findings (strings naming what is wrong), so this
-- package's own suite can drive it against fakes and an archetype's suite against its real render.

p6m.service = {}

--- The transports that run a contract. `name` prefixes every claim id (`rest-ci-build`), `doc` is
--- where the claims live, `port_env` is the variable the manifest injects for the service port,
--- `port_protocol` (when set) is the protocol the manifest must publish the service port with, and
--- `deploy_hour` is the UTC hour the weekly deploy loop starts (docs/design/transports/grpc.md,
--- "Decided"). REST leaves `port_protocol` unset, as its group never checked it.
p6m.service.TRANSPORTS = {
  rest = { name = "rest", label = "REST", doc = "docs/design/transports/rest.md", port_env = "SERVER_PORT",
    deploy_hour = 6 },
  grpc = { name = "grpc", label = "gRPC", doc = "docs/design/transports/grpc.md", port_env = "GRPC_PORT",
    port_protocol = "grpc", deploy_hour = 8 },
}

--- A transport's descriptor: a key of `p6m.service.TRANSPORTS`, or a descriptor passed through.
function p6m.service.transport(transport)
  if type(transport) == "table" then return transport end
  return assert(p6m.service.TRANSPORTS[transport],
    "p6m.service: no transport " .. tostring(transport) .. "; add it to p6m.service.TRANSPORTS")
end

--- The claim a transport's live deploy loop attests, as an adopting archetype names it.
function p6m.service.live_claim(transport)
  local T = p6m.service.transport(transport)
  return "p6m:" .. T.doc .. "#" .. T.name .. "-deploy-loop-live"
end

--- Per-language facts the groups need: the p6m-actions that set the toolchain up, cut the version
--- and build, and the build inputs that turn tests on. They depend on the language, not the
--- transport, so a language's REST and gRPC archetypes share one row. A language joins this table
--- when its first archetype adopts a contract; until then it can pass its own row as
--- `language = { ... }`.
p6m.service.LANGUAGES = {
  dotnet = {
    setup = "p6m-actions/dotnet-setup@v1",
    cut_tag = "p6m-actions/dotnet-cut-tag@v1",
    build = "p6m-actions/dotnet-build@v1",
    build_with = { ["run-tests"] = true },
    deploy_weekday = 1,
  },
}

--- The deploy loop's steps, in the order `prova-p6m-deploy-loop` runs them (its `deploy.order`).
--- A mirror: if that package changes its steps, this list changes with it.
p6m.service.DEPLOY_STEPS = { "preflight", "render", "push", "build", "release", "platform",
  "argo_appears", "argo_healthy", "deployment_healthy", "digest_deployed", "pods_stable" }
p6m.service.DEPLOY_PACKAGE = "p6m-archetypes/prova-p6m-deploy-loop@v1"

--- The deploy loop runs weekly, one language per night, so scheduled loops never meet on the shared
--- ArgoCD and .platform repository (decided 2026-12-30). Cron day-of-week: 1 = Monday. Six
--- languages and five weekdays, so rust takes Saturday. A language's REST and gRPC loops share its
--- night and start at their transport's `deploy_hour`.
p6m.service.DEPLOY_WEEKDAYS = { dotnet = 1, python = 2, typescript = 3, golang = 4, java = 5, rust = 6 }
p6m.service.DEPLOY_CONCURRENCY = "e2e-deploy-loop"
--- The switch that holds the live loop back from every run but the E2E Deploy Loop's own.
p6m.service.DEPLOY_SWITCH = "deploy-loop"
local WEEKDAY_NAMES = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }
local CRON_DAYS = { mon = 1, tue = 2, wed = 3, thu = 4, fri = 5, sat = 6, sun = 7, ["0"] = 7, ["7"] = 7 }

local function deploy_weekday(language)
  if type(language) == "table" then
    return assert(language.deploy_weekday, "p6m.service: this LANGUAGES row has no deploy_weekday")
  end
  return assert(p6m.service.DEPLOY_WEEKDAYS[language],
    "p6m.service: no deploy weekday for " .. tostring(language) .. "; add it to p6m.service.DEPLOY_WEEKDAYS")
end

--- A language's row: a key of `p6m.service.LANGUAGES`, or a row table passed through.
function p6m.service.language(language)
  if type(language) == "table" then return language end
  return assert(p6m.service.LANGUAGES[language],
    "p6m.service: no LANGUAGES row for " .. tostring(language)
      .. "; add one, or pass language = { setup, cut_tag, build, build_with }")
end

--- *-graceful-shutdown: boot a second container from the sut's image with the sut's env (on its
--- network, so a DB-backed service can start), wait for readiness on the management port, SIGTERM
--- it with `docker stop -t 10`, and read the exit code. `docker stop` kills at the deadline, so a
--- process that ignores the signal exits 137. Readiness is HTTP on the management port for every
--- transport (S5), which is why this is shared.
---@param t any test context (owns the container's removal)
---@param sut { image: string, env: table<string,string>, network: string? }
function p6m.service.graceful_stop(t, sut)
  local findings = {}
  -- Unique across concurrent runs sharing one docker daemon: the project, the clock and a random
  -- part. Only this container is ever removed, and only after this call started it.
  local name = "p6m-sigterm-" .. ((sut.id and sut.id.project_name) or "service") .. "-"
    .. tostring(os.time()) .. "-" .. tostring(math.random(1, 1e9))
  local argv = { "docker", "run", "-d", "--name", name,
    "-p", "127.0.0.1::" .. tostring(p6m.MANAGEMENT_PORT) }
  if sut.network then
    argv[#argv + 1] = "--network"
    argv[#argv + 1] = sut.network
  end
  local keys = {}
  for k in pairs(sut.env or {}) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    argv[#argv + 1] = "-e"
    argv[#argv + 1] = k .. "=" .. tostring(sut.env[k])
  end
  argv[#argv + 1] = sut.image
  local started = shell.run(argv, { timeout = "60s" })
  if started.code ~= 0 then
    return { "could not start the image: " .. tostring(started.stderr) }
  end
  t:defer(function() pcall(shell.run, { "docker", "rm", "-f", name }, { timeout = "30s" }) end)

  local port = shell.run({ "docker", "port", name, tostring(p6m.MANAGEMENT_PORT) .. "/tcp" }, { timeout = "30s" })
  local host_port = tostring(port.stdout or ""):match(":(%d+)")
  if not host_port then return { "the management port wasn't published: " .. tostring(port.stdout) } end
  local ready = pcall(http.wait_for, "http://127.0.0.1:" .. host_port .. "/health/readiness",
    { timeout = "120s" })
  if not ready then return { "the second boot never answered readiness" } end

  local stopped = shell.run({ "docker", "stop", "-t", "10", name }, { timeout = "60s" })
  if stopped.code ~= 0 then return { "docker stop failed: " .. tostring(stopped.stderr) } end
  local inspected = shell.run({ "docker", "inspect", name }, { timeout = "30s" })
  local state = inspected.code == 0 and json.decode(inspected.stdout)
  local code = state and state[1] and state[1].State and state[1].State.ExitCode
  if code == 137 then
    findings[#findings + 1] = "the service ignored SIGTERM: docker killed it after 10s (exit 137)"
  elseif code ~= 0 then
    findings[#findings + 1] = "on SIGTERM the service exited " .. tostring(code) .. ", not 0"
  end
  return findings
end

--- Probes over the HTTP management port, which every transport serves identically (S5). Each
--- takes a sut with a `management` http client and answers findings.
p6m.service.probes = {}

local function management_json(res)
  local ok, v = pcall(function() return res:json() end)
  return ok and v or nil
end

--- Readiness and liveness answer 200 with a JSON object carrying `status`.
p6m.service.probes.health = function(sut)
  local findings = {}
  for _, path in ipairs({ "/health/readiness", "/health/liveness" }) do
    local res = sut.management:get(path)
    local body = management_json(res)
    if res.status ~= 200 then
      findings[#findings + 1] = path .. " on the management port answered " .. res.status .. ", not 200"
    end
    if type(body) ~= "table" or body.status == nil then
      findings[#findings + 1] = path .. " answered no JSON object with a `status` field"
    end
  end
  return findings
end

--- The management half of *-ports-from-env: readiness answers on MANAGEMENT_PORT.
p6m.service.probes.management_port = function(sut)
  local mok, mres = pcall(function() return sut.management:get("/health/readiness") end)
  if not mok or mres.status ~= 200 then
    return { "nothing answered readiness on MANAGEMENT_PORT" }
  end
  return {}
end

--- *-deploy-loop-live has no hermetic subject. In an archetype the e2e flow covers it behind the
--- `deploy-loop` switch; in this package the covering proof sits behind the same switch and, if
--- someone throws it here, fails loud rather than pretend.
function p6m.service.deploy_loop_live(t)
  error("the deploy loop needs a live cluster: it runs only in the E2E Deploy Loop workflow"
    .. " (prova -p e2e), never in a hermetic suite")
end

-- ── Hermetic checks (rendered project, archetype repository) ─────────────────────────────────────

local function read_yaml(path)
  if not fs.exists(path) then return nil end
  return yaml.decode(fs.read(path))
end

local function triggers(doc)
  local on = doc[true] or doc["on"]
  if type(on) == "string" then return { [on] = {} } end
  if type(on) == "table" and on[1] ~= nil then
    local out = {}
    for _, e in ipairs(on) do out[e] = {} end
    return out
  end
  return on or {}
end

local function needs_of(job)
  local n = job and job.needs
  if type(n) == "string" then return { [n] = true } end
  local out = {}
  for _, x in ipairs(n or {}) do out[x] = true end
  return out
end

local function step_uses(job, pred)
  for i, step in ipairs((job and job.steps) or {}) do
    if step.uses and pred(step.uses) then return step, i end
  end
end

local function exact(ref) return function(u) return u == ref end end
local function prefix(p) return function(u) return u:sub(1, #p) == p end end

local MAIN_ONLY = "github.ref_name == 'main'"

--- The neutral rules, keyed without a transport prefix. Each takes the directory it reads (the
--- rendered project, or the archetype repository for the deploy loop) and
--- `o = { transport, spec, language }`; a transport's claim id is `<name>-<rule>`.
p6m.service.checks = {}

p6m.service.checks["manifest-env"] = function(root, o)
  local T, spec = p6m.service.transport(o.transport), o.spec
  local findings = {}
  local app = read_yaml(root .. "/.platform/kubernetes/base/application.yaml")
  if not app then return { "no .platform/kubernetes/base/application.yaml" } end
  local config = (app.spec and app.spec.config) or {}
  local want = {
    [T.port_env] = tostring(spec.service_port),
    MANAGEMENT_PORT = tostring(spec.management_port),
    LOGGING_STRUCTURED = "true",
  }
  for _, k in ipairs({ T.port_env, "MANAGEMENT_PORT", "LOGGING_STRUCTURED" }) do
    if tostring(config[k]) ~= want[k] then
      findings[#findings + 1] = "the PlatformApplication sets " .. k .. " to " .. tostring(config[k])
        .. ", not " .. want[k]
    end
  end
  local published = {}
  for _, p in ipairs((app.spec and app.spec.deployment and app.spec.deployment.ports) or {}) do
    published[tonumber(p.port) or -1] = p.protocol or "(none)"
  end
  if T.port_protocol and published[spec.service_port]
    and published[spec.service_port] ~= T.port_protocol then
    findings[#findings + 1] = "the PlatformApplication publishes port " .. spec.service_port .. " with protocol "
      .. tostring(published[spec.service_port]) .. ", not " .. T.port_protocol
  end
  local exposed = {}
  local dockerfile = root .. "/.platform/docker/prd/Dockerfile"
  for line in (fs.exists(dockerfile) and fs.read(dockerfile) or ""):gmatch("[^\n]+") do
    local rest = line:match("^%s*EXPOSE%s+(.+)$")
    for p in (rest or ""):gmatch("(%d+)") do exposed[tonumber(p)] = true end
  end
  for _, port in ipairs({ spec.service_port, spec.management_port }) do
    if not published[port] then
      findings[#findings + 1] = "the PlatformApplication publishes no port " .. port
    end
    if not exposed[port] then
      findings[#findings + 1] = "the production Dockerfile doesn't EXPOSE " .. port
    end
  end
  return findings
end

p6m.service.checks["readiness-probe"] = function(root, o)
  local spec = o.spec
  local app = read_yaml(root .. "/.platform/kubernetes/base/application.yaml")
  if not app then return { "no .platform/kubernetes/base/application.yaml" } end
  local probe = app.spec and app.spec.deployment and app.spec.deployment.readinessProbe
  if not probe then return { "the PlatformApplication has no readinessProbe" } end
  local findings = {}
  if tonumber(probe.port) ~= spec.management_port then
    findings[#findings + 1] = "the readinessProbe targets port " .. tostring(probe.port)
      .. ", not the management port " .. spec.management_port
  end
  if probe.path ~= "/health/readiness" then
    findings[#findings + 1] = "the readinessProbe path is " .. tostring(probe.path) .. ", not /health/readiness"
  end
  return findings
end

local function build_workflow(root)
  return read_yaml(root .. "/.github/workflows/build.yaml")
end

p6m.service.checks["ci-build"] = function(root, o)
  local lang = p6m.service.language(o.language)
  local wf = build_workflow(root)
  if not wf then return { "no .github/workflows/build.yaml" } end
  local job = wf.jobs and wf.jobs.build
  if not job then return { "build.yaml has no `build` job" } end
  local findings = {}
  local checkout = step_uses(job, prefix("actions/checkout@"))
  if not checkout or checkout.uses ~= p6m.repo.CHECKOUT then
    findings[#findings + 1] = "the build job's checkout is " .. tostring(checkout and checkout.uses)
      .. ", not " .. p6m.repo.CHECKOUT
  end
  local _, setup_at = step_uses(job, exact(lang.setup))
  if not setup_at then findings[#findings + 1] = "the build job doesn't set up with " .. lang.setup end
  local cut, cut_at = step_uses(job, exact(lang.cut_tag))
  if not cut then
    findings[#findings + 1] = "the build job doesn't cut a version with " .. lang.cut_tag
  else
    if cut["if"] ~= MAIN_ONLY then
      findings[#findings + 1] = "the cut step must run only on main (if: " .. MAIN_ONLY .. ")"
    end
    if cut.id ~= "cut-patch" then findings[#findings + 1] = "the cut step's id is not cut-patch" end
  end
  local build, build_at = step_uses(job, exact(lang.build))
  if not build then
    findings[#findings + 1] = "the build job doesn't build with " .. lang.build
  else
    for k, v in pairs(lang.build_with or {}) do
      local got = build["with"] and build["with"][k]
      if tostring(got) ~= tostring(v) then
        findings[#findings + 1] = "the build step sets " .. k .. " to " .. tostring(got) .. ", not " .. tostring(v)
      end
    end
    if (setup_at and setup_at > build_at) or (cut_at and cut_at > build_at) then
      findings[#findings + 1] = "the build step runs before setup or the cut"
    end
  end
  local outputs = job.outputs or {}
  for _, k in ipairs({ "version", "tag" }) do
    if outputs[k] ~= "${{ steps.cut-patch.outputs." .. k .. " }}" then
      findings[#findings + 1] = "the build job's `" .. k .. "` outputs aren't the cut step's"
    end
  end
  return findings
end

p6m.service.checks["ci-image"] = function(root)
  local wf = build_workflow(root)
  if not wf then return { "no .github/workflows/build.yaml" } end
  local job = wf.jobs and wf.jobs.image
  if not job then return { "build.yaml has no `image` job" } end
  local findings = {}
  local needs = needs_of(job)
  if not (needs.build and needs.platforms) then
    findings[#findings + 1] = "the image job needs build and platforms"
  end
  local step = step_uses(job, prefix("docker/build-push-action@"))
  if not step then
    findings[#findings + 1] = "the image job doesn't use docker/build-push-action"
    return findings
  end
  local with = step["with"] or {}
  if with.file ~= ".platform/docker/prd/Dockerfile" then
    findings[#findings + 1] = "the image builds " .. tostring(with.file) .. ", not .platform/docker/prd/Dockerfile"
  end
  local outputs = tostring(with.outputs or "")
  if not outputs:find("push-by-digest=true", 1, true) then
    findings[#findings + 1] = "the image doesn't push by digest"
  end
  if not outputs:find("push=${{ " .. MAIN_ONLY .. " }}", 1, true) then
    findings[#findings + 1] = "the image must push only on main (push=${{ " .. MAIN_ONLY .. " }})"
  end
  return findings
end

p6m.service.checks["ci-publish"] = function(root)
  local wf = build_workflow(root)
  if not wf then return { "no .github/workflows/build.yaml" } end
  local job = wf.jobs and wf.jobs.publish
  if not job then return { "build.yaml has no `publish` job" } end
  local findings = {}
  if job["if"] ~= MAIN_ONLY then
    findings[#findings + 1] = "the publish job must run only on main (if: " .. MAIN_ONLY .. ")"
  end
  local needs = needs_of(job)
  if not (needs.build and needs.image) then findings[#findings + 1] = "the publish job needs build and image" end
  local release = step_uses(job, prefix("ncipollo/release-action@"))
  if not release then
    findings[#findings + 1] = "the publish job creates no GitHub release"
  else
    local with = release["with"] or {}
    if with.tag ~= "${{ needs.build.outputs.tag }}" then
      findings[#findings + 1] = "the release isn't at the cut tag"
    end
    if not tostring(with.artifacts or ""):find("digest.txt", 1, true) then
      findings[#findings + 1] = "the release doesn't carry digest.txt"
    end
  end
  local dispatch = step_uses(job, exact("p6m-actions/platform-application-manifest-dispatch@v1"))
  if not dispatch then
    findings[#findings + 1] = "the publish job doesn't dispatch with p6m-actions/platform-application-manifest-dispatch@v1"
  else
    local with = dispatch["with"] or {}
    if with.environment ~= "dev" then
      findings[#findings + 1] = "the dispatch goes to " .. tostring(with.environment) .. ", not dev"
    end
    if not tostring(with.digest or ""):find("outputs%.digest") then
      findings[#findings + 1] = "the dispatch doesn't carry the new digest"
    end
  end
  return findings
end

p6m.service.checks["ci-promote"] = function(root)
  local wf = read_yaml(root .. "/.github/workflows/promote.yaml")
  if not wf then return { "no .github/workflows/promote.yaml" } end
  local findings = {}
  local on = triggers(wf)
  for event in pairs(on) do
    if event ~= "workflow_dispatch" then
      findings[#findings + 1] = "promote.yaml triggers on " .. tostring(event) .. "; it runs on workflow_dispatch only"
    end
  end
  local inputs = (type(on.workflow_dispatch) == "table" and on.workflow_dispatch.inputs) or {}
  if not on.workflow_dispatch then findings[#findings + 1] = "promote.yaml has no workflow_dispatch trigger" end
  local env = inputs.environment
  if table.concat((env and env.options) or {}, ",") ~= "stg,prd" then
    findings[#findings + 1] = "promote.yaml's environment input must offer stg and prd"
  end
  if not inputs.tag then findings[#findings + 1] = "promote.yaml takes no release tag input" end
  local found = false
  for _, job in pairs(wf.jobs or {}) do
    if step_uses(job, exact("p6m-actions/release-promote-to-environment@v1")) then found = true end
  end
  if not found then
    findings[#findings + 1] = "promote.yaml doesn't use p6m-actions/release-promote-to-environment@v1"
  end
  return findings
end

p6m.service.checks["deploy-loop-on-demand"] = function(root, o)
  local T = p6m.service.transport(o.transport)
  local live = p6m.service.live_claim(T)
  local wf = read_yaml(root .. "/.github/workflows/e2e.yaml")
  if not wf then return { "no .github/workflows/e2e.yaml (the E2E Deploy Loop workflow)" } end
  local findings = {}
  local on = triggers(wf)
  if not on.workflow_dispatch then
    findings[#findings + 1] = "e2e.yaml doesn't run on workflow_dispatch"
  else
    local keep = type(on.workflow_dispatch) == "table" and on.workflow_dispatch.inputs
      and on.workflow_dispatch.inputs.keep_resources
    if not keep or keep.type ~= "boolean" then
      findings[#findings + 1] = "e2e.yaml's workflow_dispatch has no boolean keep_resources input"
    end
  end
  for _, event in ipairs({ "push", "pull_request" }) do
    if on[event] ~= nil then findings[#findings + 1] = "e2e.yaml runs on " .. event .. "; it runs on demand only" end
  end
  local perms = wf.permissions
  local only_read = type(perms) == "table" and perms.contents == "read"
  for k in pairs(type(perms) == "table" and perms or {}) do
    if k ~= "contents" then only_read = false end
  end
  if not only_read then findings[#findings + 1] = "e2e.yaml's token must be read-only (permissions: contents: read)" end
  local run
  for _, job in pairs(wf.jobs or {}) do
    run = run or step_uses(job, exact(p6m.repo.RUN_ACTION))
  end
  if not run then
    findings[#findings + 1] = "e2e.yaml doesn't run the suite with " .. p6m.repo.RUN_ACTION
  elseif not (run["with"] and run["with"].profile == "e2e") then
    findings[#findings + 1] = "e2e.yaml's run-action step must use profile: e2e"
  end
  local attests = false
  for _, job in pairs(wf.jobs or {}) do
    for _, step in ipairs(job.steps or {}) do
      local cmd = tostring(step.run or "")
      if cmd:find("prova attest", 1, true) and cmd:find(T.name .. "-deploy-loop-live", 1, true) then attests = true end
    end
  end
  if not attests then
    findings[#findings + 1] = "e2e.yaml never runs `prova attest " .. live .. "` after the loop"
  end
  return findings
end

p6m.service.checks["deploy-loop-scheduled"] = function(root, o)
  local T = p6m.service.transport(o.transport)
  local day = deploy_weekday(o.language)
  local wf = read_yaml(root .. "/.github/workflows/e2e.yaml")
  if not wf then return { "no .github/workflows/e2e.yaml (the E2E Deploy Loop workflow)" } end
  local findings = {}
  local on = triggers(wf)
  local crons = {}
  for _, entry in ipairs(type(on.schedule) == "table" and on.schedule or {}) do
    if type(entry) == "table" and entry.cron then crons[#crons + 1] = tostring(entry.cron) end
  end
  if #crons ~= 1 then
    findings[#findings + 1] = "e2e.yaml must carry exactly one schedule cron, not " .. #crons
  else
    local minute, hour, dom, month, dow = crons[1]:match("^%s*(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s*$")
    if tonumber(hour) ~= T.deploy_hour or not tonumber(minute) then
      findings[#findings + 1] = "the loop runs at " .. tostring(hour) .. ":" .. tostring(minute)
        .. string.format(" UTC, not about %02d:00 UTC", T.deploy_hour)
    end
    if dom ~= "*" or month ~= "*" or not dow or not CRON_DAYS[dow:lower()] and not tonumber(dow) then
      findings[#findings + 1] = "the loop must run weekly on one day (cron `" .. crons[1] .. "`)"
    else
      local got = CRON_DAYS[dow:lower()] or tonumber(dow)
      if got ~= day then
        findings[#findings + 1] = "the loop runs on day " .. dow .. "; this language's night is "
          .. WEEKDAY_NAMES[day] .. " (cron day " .. day .. ")"
      end
    end
  end
  local c = wf.concurrency
  local group = type(c) == "table" and c.group or c
  if group == nil then
    findings[#findings + 1] = "e2e.yaml has no concurrency group"
  elseif group ~= p6m.service.DEPLOY_CONCURRENCY then
    findings[#findings + 1] = "e2e.yaml's concurrency group is " .. tostring(group) .. ", not "
      .. p6m.service.DEPLOY_CONCURRENCY
  end
  if type(c) == "table" and c["cancel-in-progress"] == true then
    findings[#findings + 1] = "cancel-in-progress must stay false: a cancelled loop skips its teardown"
  end
  return findings
end

p6m.service.checks["deploy-loop-suite"] = function(root)
  local path = p6m.repo.manifest_path(root)
  if not path then return { "no prova.toml" } end
  local m = toml.decode(fs.read(path))
  local findings = {}
  local dep = m.dependencies and m.dependencies.deploy
  if dep ~= p6m.service.DEPLOY_PACKAGE then
    findings[#findings + 1] = "prova.toml's `deploy` dependency is " .. tostring(dep) .. ", not "
      .. p6m.service.DEPLOY_PACKAGE
  end
  local e2e = m.profiles and m.profiles.e2e
  if not e2e or table.concat(e2e.proofs or {}, ",") ~= "e2e" then
    findings[#findings + 1] = "prova.toml has no e2e profile with proofs = [\"e2e\"]"
  end
  if not e2e or e2e.jobs ~= 1 then findings[#findings + 1] = "the e2e profile must run jobs = 1" end
  local files = fs.exists(root .. "/e2e") and fs.glob(root, "e2e/**/*.lua") or {}
  if #files == 0 then
    findings[#findings + 1] = "no e2e/ suite"
    return findings
  end
  local best
  for _, f in ipairs(files) do
    local src = fs.read(f)
    if src:find('require%(%s*"deploy"%s*%)') then
      if src:find("deploy%.flow%(") then
        best = p6m.service.DEPLOY_STEPS
      else
        local steps = {}
        for key in src:gmatch('deploy%.step%(%s*[%w_]+%s*,%s*[%w_]+%s*,%s*"([%w_]+)"') do
          steps[#steps + 1] = key
        end
        if not best or #steps > #best then best = steps end
      end
    end
  end
  if not best then
    findings[#findings + 1] = "no e2e/ suite requires the deploy package"
    return findings
  end
  local seen = {}
  for _, k in ipairs(best) do seen[k] = true end
  for _, k in ipairs(p6m.service.DEPLOY_STEPS) do
    if not seen[k] then findings[#findings + 1] = "the e2e suite never registers the " .. k .. " step" end
  end
  if #findings == 0 and table.concat(best, ",") ~= table.concat(p6m.service.DEPLOY_STEPS, ",") then
    findings[#findings + 1] = "the e2e suite registers the steps out of order: " .. table.concat(best, ", ")
  end
  return findings
end

--- *-deploy-loop-gated: the live claim's proof is the e2e flow, held back by the `deploy-loop`
--- switch. The default run can see it (so `prova attest` reports it GATED, not missing), only the
--- e2e profile throws the switch, and CI attests with `--gated=warn` so the gate stays visible
--- without failing the build.
p6m.service.checks["deploy-loop-gated"] = function(root, o)
  local live = p6m.service.live_claim(o.transport)
  local path = p6m.repo.manifest_path(root)
  if not path then return { "no prova.toml" } end
  local m = toml.decode(fs.read(path))
  local findings = {}
  local default_sees_e2e = false
  for _, p in ipairs((m.run and m.run.proofs) or {}) do
    if p == "e2e" then default_sees_e2e = true end
  end
  if not default_sees_e2e then
    findings[#findings + 1] = "the default proofs leave e2e/ out, so attest finds no proof for the live"
      .. " claim; add \"e2e\" to [run] proofs (the switch keeps the loop from running)"
  end
  local e2e = m.profiles and m.profiles.e2e
  local thrown = false
  for _, sw in ipairs((e2e and e2e.switches) or {}) do
    if sw == p6m.service.DEPLOY_SWITCH then thrown = true end
  end
  if not thrown then
    findings[#findings + 1] = "the e2e profile doesn't throw the switch: switches = [\"" .. p6m.service.DEPLOY_SWITCH .. "\"]"
  end
  local flow_src
  for _, f in ipairs(fs.exists(root .. "/e2e") and fs.glob(root, "e2e/**/*.lua") or {}) do
    local src = fs.read(f)
    if src:find('require%(%s*"deploy"%s*%)') then flow_src = src end
  end
  if not flow_src then
    findings[#findings + 1] = "no e2e/ suite requires the deploy package"
    return findings
  end
  if flow_src:find("deploy%.flow%(") then
    findings[#findings + 1] = "the e2e suite uses deploy.flow, which can't carry the switch or covers;"
      .. " register the steps on your own prova.flow"
    return findings
  end
  local opts = flow_src:match("prova%.flow%(%s*[^,]+,%s*(%b{})")
  if not opts then
    findings[#findings + 1] = "the e2e suite registers no prova.flow with options"
    return findings
  end
  local sw = opts:match('switch%s*=%s*"([^"]*)"')
  if not sw then
    findings[#findings + 1] = "the deploy-loop flow has no switch, so every run would start it"
  elseif sw ~= p6m.service.DEPLOY_SWITCH then
    findings[#findings + 1] = "the deploy-loop flow sits behind switch " .. sw .. ", not " .. p6m.service.DEPLOY_SWITCH
  end
  local covers = opts:match('covers%s*=%s*"([^"]*)"')
  if covers ~= live then
    findings[#findings + 1] = "the deploy-loop flow covers " .. tostring(covers) .. ", not " .. live
  end
  local gated_warn = false
  for _, wf in ipairs(p6m.repo.workflows(root)) do
    for _, job in pairs(wf.doc.jobs or {}) do
      for _, step in ipairs(job.steps or {}) do
        local cmd = tostring(step.run or "")
        if cmd:find("prova attest", 1, true) and cmd:find("--gated=warn", 1, true) then gated_warn = true end
      end
    end
  end
  if not gated_warn then
    findings[#findings + 1] = "no CI step runs `prova attest --gated=warn`, so the gated live claim is"
      .. " either unchecked or fails the build"
  end
  return findings
end

-- ── The shared groups ────────────────────────────────────────────────────────────────────────────

--- One test per claim: `<transport>-<rule>` in the transport's doc. One assertion over the whole
--- findings list, so a pass counts as one and a failure names every finding at once.
function p6m.service.test(g, transport, name, rule, fn)
  local T = p6m.service.transport(transport)
  g:test(name, { covers = T.doc .. "#" .. T.name .. "-" .. rule }, function(t)
    t:expect(table.concat(fn(t), "\n"), "findings"):equals("")
  end)
end

--- The neutral half of §2, the runtime contract: the rendered manifest and Dockerfile, and a clean
--- exit on SIGTERM. Each transport adds its own `*-ports-from-env` probe (it speaks the protocol).
function p6m.service.runtime(g, transport, sut_fixture, project_fixture, spec)
  local T = p6m.service.transport(transport)
  local function root(t) return t:use(project_fixture):dir(spec.project_dir).path end
  local o = { transport = T, spec = spec }
  p6m.service.test(g, T, T.label .. ": the manifest injects the ports and structured logging", "manifest-env",
    function(t) return p6m.service.checks["manifest-env"](root(t), o) end)
  p6m.service.test(g, T, T.label .. ": the readiness probe targets the management port", "readiness-probe",
    function(t) return p6m.service.checks["readiness-probe"](root(t), o) end)
  p6m.service.test(g, T, T.label .. ": SIGTERM stops the service cleanly", "graceful-shutdown",
    function(t) return p6m.service.graceful_stop(t, t:use(sut_fixture)) end)
end

--- §3, the rendered CI's shape.
function p6m.service.ci(g, transport, project_fixture, spec, language)
  local T = p6m.service.transport(transport)
  local o = { transport = T, spec = spec, language = p6m.service.language(language) }
  local function root(t) return t:use(project_fixture):dir(spec.project_dir).path end
  for _, c in ipairs({
    { "ci-build", "CI: the build job sets up, cuts on main, builds and tests" },
    { "ci-image", "CI: the image builds on every change and pushes only on main" },
    { "ci-publish", "CI: main releases the digest and dispatches it to dev" },
    { "ci-promote", "CI: promote moves a release to stg or prd on demand" },
  }) do
    p6m.service.test(g, T, T.label .. " " .. c[2], c[1], function(t) return p6m.service.checks[c[1]](root(t), o) end)
  end
end

--- §4, the deploy loop, on the archetype repository at `root`. The live claim itself is covered by
--- the archetype's own e2e flow (behind the `deploy-loop` switch), not here.
function p6m.service.deploy_loop(g, transport, root, language)
  local T = p6m.service.transport(transport)
  local o = { transport = T, language = language }
  root = root or "."
  for _, c in ipairs({
    { "deploy-loop-on-demand", "deploy loop: runs on demand, read-only, on the e2e profile, then attests" },
    { "deploy-loop-scheduled", "deploy loop: runs weekly on this language's night, in the shared group" },
    { "deploy-loop-suite", "deploy loop: the e2e suite registers every step in order" },
    { "deploy-loop-gated", "deploy loop: the live flow is gated by its switch and attested with --gated=warn" },
  }) do
    p6m.service.test(g, T, c[2], c[1], function() return p6m.service.checks[c[1]](root, o) end)
  end
end

-- ── The REST transport contract (YP6M-5208) ─────────────────────────────────────────────────────
--
-- One group every REST service archetype runs, whatever its language: API probes against the
-- booted service, the runtime contract, the rendered CI's shape, and the deploy loop. The claims
-- are docs/design/transports/rest.md. The API probes and the ports probe are REST's own; the rest
-- of the group is `p6m.service`, called with the REST descriptor. Every `p6m.rest.*` name that
-- existed before the extraction still answers, so existing callers are unaffected.

p6m.rest = {}

local REST = p6m.service.TRANSPORTS.rest

-- The shared tables, under their original names (the same tables, not copies).
p6m.rest.LANGUAGES = p6m.service.LANGUAGES
p6m.rest.DEPLOY_STEPS = p6m.service.DEPLOY_STEPS
p6m.rest.DEPLOY_PACKAGE = p6m.service.DEPLOY_PACKAGE
p6m.rest.DEPLOY_WEEKDAYS = p6m.service.DEPLOY_WEEKDAYS
p6m.rest.DEPLOY_HOUR = REST.deploy_hour
p6m.rest.DEPLOY_CONCURRENCY = p6m.service.DEPLOY_CONCURRENCY
p6m.rest.DEPLOY_SWITCH = p6m.service.DEPLOY_SWITCH
p6m.rest.LIVE_CLAIM = p6m.service.live_claim(REST)
p6m.rest.language = p6m.service.language
p6m.rest.graceful_stop = p6m.service.graceful_stop
p6m.rest.deploy_loop_live = p6m.service.deploy_loop_live

-- ── API probes (live, against a booted service) ─────────────────────────────────────────────────

local function rest_json(res)
  local ok, v = pcall(function() return res:json() end)
  return ok and v or nil
end

local function random_uuid()
  local hex = "0123456789abcdef"
  local function h(n)
    local out = {}
    for i = 1, n do
      local k = math.random(1, 16)
      out[i] = hex:sub(k, k)
    end
    return table.concat(out)
  end
  return h(8) .. "-" .. h(4) .. "-4" .. h(3) .. "-8" .. h(3) .. "-" .. h(12)
end

local function list_items(body)
  if type(body) ~= "table" then return nil end
  if type(body.items) == "table" then return body.items end
  if body[1] ~= nil or next(body) == nil then return body end
  return nil
end

-- Create one entity; answers (entity, findings-so-far).
local function rest_create(sut, name, findings)
  local base = p6m.api.rest_surface(sut.id).base
  local res = sut.api:post(base, { json = { displayName = name } })
  local body = rest_json(res)
  if res.status ~= 201 then
    findings[#findings + 1] = "POST " .. base .. " answered " .. res.status .. ", not 201"
  end
  if type(body) ~= "table" then
    findings[#findings + 1] = "POST " .. base .. " answered no JSON object"
    return nil
  end
  if body.id == nil or tostring(body.id) == "" then
    findings[#findings + 1] = "POST " .. base .. " answered no `id`"
  end
  if body.displayName ~= name then
    findings[#findings + 1] = "POST " .. base .. " echoed displayName " .. tostring(body.displayName)
      .. ", not " .. name
  end
  return body
end

p6m.rest.probes = {}

-- Readiness and liveness on the management port: the shared probe, under REST's claim.
p6m.rest.probes["rest-health"] = p6m.service.probes.health

p6m.rest.probes["rest-create"] = function(sut)
  local findings = {}
  rest_create(sut, "widget", findings)
  return findings
end

p6m.rest.probes["rest-read"] = function(sut)
  local findings = {}
  local e = rest_create(sut, "readable", findings)
  if not (e and e.id) then return findings end
  local path = p6m.api.rest_surface(sut.id).base .. "/" .. tostring(e.id)
  local res = sut.api:get(path)
  local body = rest_json(res)
  if res.status ~= 200 then findings[#findings + 1] = "GET " .. path .. " answered " .. res.status .. ", not 200" end
  if type(body) ~= "table" or tostring(body.id) ~= tostring(e.id) or body.displayName ~= "readable" then
    findings[#findings + 1] = "GET " .. path .. " answered a different entity (id or displayName)"
  end
  return findings
end

p6m.rest.probes["rest-list"] = function(sut)
  local findings = {}
  local a = rest_create(sut, "listed-a", findings)
  local b = rest_create(sut, "listed-b", findings)
  if not (a and a.id and b and b.id) then return findings end
  local base = p6m.api.rest_surface(sut.id).base
  local res = sut.api:get(base)
  if res.status ~= 200 then findings[#findings + 1] = "GET " .. base .. " answered " .. res.status .. ", not 200" end
  local items = list_items(rest_json(res))
  if not items then
    findings[#findings + 1] = "GET " .. base .. " answered no list (a bare array or { items = [...] })"
    return findings
  end
  for _, want in ipairs({ a, b }) do
    local found = false
    for _, it in ipairs(items) do
      if type(it) == "table" and tostring(it.id) == tostring(want.id) then found = true end
    end
    if not found then
      findings[#findings + 1] = "GET " .. base .. " list is missing created entity " .. tostring(want.id)
    end
  end
  return findings
end

p6m.rest.probes["rest-update"] = function(sut)
  local findings = {}
  local e = rest_create(sut, "before", findings)
  if not (e and e.id) then return findings end
  local path = p6m.api.rest_surface(sut.id).base .. "/" .. tostring(e.id)
  local res = sut.api:put(path, { json = { displayName = "after" } })
  local body = rest_json(res)
  if res.status ~= 200 then findings[#findings + 1] = "PUT " .. path .. " answered " .. res.status .. ", not 200" end
  if type(body) ~= "table" or body.displayName ~= "after" then
    findings[#findings + 1] = "PUT " .. path .. " didn't answer the entity with the new displayName"
  end
  local later = rest_json(sut.api:get(path))
  if type(later) ~= "table" or later.displayName ~= "after" then
    findings[#findings + 1] = "a later GET " .. path .. " doesn't show the update"
  end
  return findings
end

p6m.rest.probes["rest-delete"] = function(sut)
  local findings = {}
  local e = rest_create(sut, "doomed", findings)
  if not (e and e.id) then return findings end
  local path = p6m.api.rest_surface(sut.id).base .. "/" .. tostring(e.id)
  local res = sut.api:delete(path)
  if res.status ~= 204 then findings[#findings + 1] = "DELETE " .. path .. " answered " .. res.status .. ", not 204" end
  if res.body ~= nil and tostring(res.body) ~= "" then
    findings[#findings + 1] = "DELETE " .. path .. " answered a body; 204 carries none"
  end
  local later = sut.api:get(path)
  if later.status ~= 404 then
    findings[#findings + 1] = "a later GET " .. path .. " answered " .. later.status .. ", not 404"
  end
  return findings
end

p6m.rest.probes["rest-not-found"] = function(sut)
  local findings = {}
  local path = p6m.api.rest_surface(sut.id).base .. "/" .. random_uuid()
  local answers = {
    GET = sut.api:get(path),
    PUT = sut.api:put(path, { json = { displayName = "nobody" } }),
    DELETE = sut.api:delete(path),
  }
  for _, method in ipairs({ "GET", "PUT", "DELETE" }) do
    if answers[method].status ~= 404 then
      findings[#findings + 1] = method .. " of an unknown id answered " .. answers[method].status .. ", not 404"
    end
  end
  return findings
end

p6m.rest.probes["rest-ports-from-env"] = function(sut)
  local findings = {}
  local base = p6m.api.rest_surface(sut.id).base
  local ok, res = pcall(function() return sut.api:get(base) end)
  if not ok or res.status ~= 200 then
    findings[#findings + 1] = "nothing answered GET " .. base .. " on SERVER_PORT ("
      .. (ok and ("status " .. res.status) or tostring(res)) .. ")"
  end
  for _, f in ipairs(p6m.service.probes.management_port(sut)) do findings[#findings + 1] = f end
  return findings
end

-- ── The hermetic checks, under their REST claim ids ─────────────────────────────────────────────
-- `p6m.rest.checks[claim](root, spec, language)`, as before the extraction: each one is the shared
-- rule, called with the REST descriptor.

p6m.rest.checks = {}
for _, rule in ipairs({ "manifest-env", "readiness-probe", "ci-build", "ci-image", "ci-publish", "ci-promote",
  "deploy-loop-on-demand", "deploy-loop-scheduled", "deploy-loop-suite", "deploy-loop-gated" }) do
  p6m.rest.checks["rest-" .. rule] = function(root, spec, language)
    return p6m.service.checks[rule](root, { transport = REST, spec = spec, language = language })
  end
end

-- ── The group ────────────────────────────────────────────────────────────────────────────────────

local API_TESTS = {
  { "rest-health", "readiness and liveness answer on the management port" },
  { "rest-create", "POST creates an entity: 201, id, displayName echoed" },
  { "rest-read", "GET by id answers the entity" },
  { "rest-list", "GET the collection lists every created entity" },
  { "rest-update", "PUT updates the entity and a later GET shows it" },
  { "rest-delete", "DELETE answers 204 and the entity is gone" },
  { "rest-not-found", "an unknown id is 404 to GET, PUT and DELETE" },
}

--- §1, API probes, against a booted sut (`p6m.sut`, transport "rest", persistence selected).
function p6m.rest.api(g, sut_fixture)
  for _, c in ipairs(API_TESTS) do
    p6m.service.test(g, REST, "REST: " .. c[2], c[1]:sub(6),
      function(t) return p6m.rest.probes[c[1]](t:use(sut_fixture)) end)
  end
end

--- §2, the runtime contract: the live sut, plus the rendered project's manifest and Dockerfile.
function p6m.rest.runtime(g, sut_fixture, project_fixture, spec)
  p6m.service.test(g, REST, "REST: listens on SERVER_PORT and MANAGEMENT_PORT", "ports-from-env",
    function(t) return p6m.rest.probes["rest-ports-from-env"](t:use(sut_fixture)) end)
  p6m.service.runtime(g, REST, sut_fixture, project_fixture, spec)
end

--- §3, the rendered CI's shape.
function p6m.rest.ci(g, project_fixture, spec, language)
  p6m.service.ci(g, REST, project_fixture, spec, language)
end

--- §4, the deploy loop, on the archetype repository at `root`.
function p6m.rest.deploy_loop(g, root, language)
  p6m.service.deploy_loop(g, REST, root, language)
end

--- The whole REST contract in one call.
---@param o { language: string|table, spec: table, sut: any, project: any, root: string? }
function p6m.rest.contract(g, o)
  assert(o and o.spec and o.sut and o.project, "p6m.rest.contract needs { language, spec, sut, project }")
  local lang = p6m.rest.language(o.language)
  p6m.rest.api(g, o.sut)
  p6m.rest.runtime(g, o.sut, o.project, o.spec)
  p6m.rest.ci(g, o.project, o.spec, lang)
  p6m.rest.deploy_loop(g, o.root or ".", lang)
end

-- ── The gRPC transport contract (YP6M-5209) ─────────────────────────────────────────────────────
--
-- The REST contract for gRPC. The claims are docs/design/transports/grpc.md. Only what has to
-- speak gRPC is here: the rpc probes, grpc.health.v1, reflection and the GRPC_PORT half of
-- ports-from-env. Everything else is `p6m.service`, called with the gRPC descriptor.
--
-- The probes drive the service with Prova's `grpc` driver, which learns the schema from the
-- server by reflection: no `.proto` in the proof, no generated code. That is also why
-- `grpc-reflection` has to hold for the rest to be provable.

p6m.grpc = {}

local GRPC = p6m.service.TRANSPORTS.grpc

p6m.grpc.LANGUAGES = p6m.service.LANGUAGES
p6m.grpc.DEPLOY_STEPS = p6m.service.DEPLOY_STEPS
p6m.grpc.DEPLOY_PACKAGE = p6m.service.DEPLOY_PACKAGE
p6m.grpc.DEPLOY_WEEKDAYS = p6m.service.DEPLOY_WEEKDAYS
p6m.grpc.DEPLOY_HOUR = GRPC.deploy_hour
p6m.grpc.DEPLOY_CONCURRENCY = p6m.service.DEPLOY_CONCURRENCY
p6m.grpc.DEPLOY_SWITCH = p6m.service.DEPLOY_SWITCH
p6m.grpc.LIVE_CLAIM = p6m.service.live_claim(GRPC)
p6m.grpc.language = p6m.service.language
p6m.grpc.graceful_stop = p6m.service.graceful_stop
p6m.grpc.deploy_loop_live = p6m.service.deploy_loop_live

local HEALTH_CHECK = "grpc.health.v1.Health/Check"

-- A raised error's message, without the traceback Prova appends.
local function first_line(err) return (tostring(err):match("^[^\n]*")) end

-- One rpc, never raising: a method the server's reflection doesn't describe (or a port that
-- isn't a gRPC server at all) comes back as a non-OK status named `Unresolved`, so a probe
-- reports it as a finding instead of erroring out of the test.
local function rpc(client, method, request)
  local ok, st = pcall(function() return client:call_status(method, request or {}) end)
  if ok then return st end
  return { ok = false, code = "Unresolved", message = first_line(st) }
end

local function status_text(st)
  return tostring(st.code) .. (st.message and st.message ~= "" and (" (" .. tostring(st.message) .. ")") or "")
end

local function surface(sut)
  local s = p6m.api.grpc_surface(sut.id)
  local rpcs = {}
  for _, name in ipairs(s.rpcs) do rpcs[#rpcs + 1] = s.full_service .. "/" .. name end
  -- Create, Get, List, Update, Delete, in S2's order.
  return s, { create = rpcs[1], get = rpcs[2], list = rpcs[3], update = rpcs[4], delete = rpcs[5] }
end

local function short(method) return method:match("/(.+)$") or method end

-- Create one entity; answers (entity, findings-so-far).
local function grpc_create(sut, name, findings)
  local _, m = surface(sut)
  local st = rpc(sut.api, m.create, { display_name = name })
  if not st.ok then
    findings[#findings + 1] = short(m.create) .. " answered " .. status_text(st) .. ", not OK"
    return nil
  end
  local e = st.response
  if type(e) ~= "table" or e.id == nil or tostring(e.id) == "" then
    findings[#findings + 1] = short(m.create) .. " answered no `id` on the entity (is it wrapped?)"
    return nil
  end
  if e.display_name ~= name then
    findings[#findings + 1] = short(m.create) .. " echoed display_name " .. tostring(e.display_name)
      .. ", not " .. name
  end
  return e
end

local function random_uuid()
  local hex = "0123456789abcdef"
  local function h(n)
    local out = {}
    for i = 1, n do
      local k = math.random(1, 16)
      out[i] = hex:sub(k, k)
    end
    return table.concat(out)
  end
  return h(8) .. "-" .. h(4) .. "-4" .. h(3) .. "-8" .. h(3) .. "-" .. h(12)
end

p6m.grpc.probes = {}

p6m.grpc.probes["grpc-health"] = function(sut)
  local findings = {}
  local st = rpc(sut.api, HEALTH_CHECK, { service = "" })
  if not st.ok then
    findings[#findings + 1] = HEALTH_CHECK .. " answered " .. status_text(st)
      .. "; grpc.health.v1.Health must be served, and described by reflection"
  else
    local status = st.response and st.response.status
    if status ~= "SERVING" and status ~= 1 then
      findings[#findings + 1] = HEALTH_CHECK .. " reports " .. tostring(status) .. ", not SERVING"
    end
  end
  for _, f in ipairs(p6m.service.probes.health(sut)) do findings[#findings + 1] = f end
  return findings
end

p6m.grpc.probes["grpc-reflection"] = function(sut)
  local s, m = surface(sut)
  local ok, client = pcall(grpc.client, sut.service_url)
  if not ok then
    return { "no server reflection on the gRPC port: a client with no .proto can't connect ("
      .. first_line(client) .. ")" }
  end
  local findings = {}
  -- List changes nothing, so it is the rpc that shows reflection describes S2's service.
  local st = rpc(client, m.list, {})
  if st.code == "Unresolved" then
    findings[#findings + 1] = "reflection doesn't describe " .. s.full_service .. ": " .. tostring(st.message)
  end
  local h = rpc(client, HEALTH_CHECK, { service = "" })
  if h.code == "Unresolved" then
    findings[#findings + 1] = "reflection doesn't describe grpc.health.v1.Health: " .. tostring(h.message)
  end
  return findings
end

p6m.grpc.probes["grpc-create"] = function(sut)
  local findings = {}
  grpc_create(sut, "widget", findings)
  return findings
end

p6m.grpc.probes["grpc-read"] = function(sut)
  local findings = {}
  local e = grpc_create(sut, "readable", findings)
  if not e then return findings end
  local _, m = surface(sut)
  local st = rpc(sut.api, m.get, { id = e.id })
  if not st.ok then
    findings[#findings + 1] = short(m.get) .. " answered " .. status_text(st) .. ", not OK"
  elseif type(st.response) ~= "table" or tostring(st.response.id) ~= tostring(e.id)
    or st.response.display_name ~= "readable" then
    findings[#findings + 1] = short(m.get) .. " answered a different entity (id or display_name)"
  end
  return findings
end

p6m.grpc.probes["grpc-list"] = function(sut)
  local findings = {}
  local a = grpc_create(sut, "listed-a", findings)
  local b = grpc_create(sut, "listed-b", findings)
  if not (a and b) then return findings end
  local _, m = surface(sut)
  local st = rpc(sut.api, m.list, {})
  if not st.ok then
    findings[#findings + 1] = short(m.list) .. " answered " .. status_text(st) .. ", not OK"
    return findings
  end
  local items = type(st.response) == "table" and st.response.items
  if type(items) ~= "table" then
    findings[#findings + 1] = short(m.list) .. " answered no `items` list"
    return findings
  end
  -- No paging (decided 2027-01-01). The client decodes from the reflected schema, so a field the
  -- proto declares reaches this table even when the service never sets it ("" for a string): a
  -- paging field seen here is one the proto declares, filled or not.
  local paging = {}
  for k in pairs(st.response) do
    if type(k) == "string" and k:lower():find("page", 1, true) then paging[#paging + 1] = k end
  end
  table.sort(paging)
  for _, k in ipairs(paging) do
    findings[#findings + 1] = short(m.list) .. "'s response declares the paging field `" .. k
      .. "`; List returns every entity unpaged, so the proto declares no paging fields"
  end
  for _, want in ipairs({ a, b }) do
    local found = false
    for _, it in ipairs(items) do
      if type(it) == "table" and tostring(it.id) == tostring(want.id) then found = true end
    end
    if not found then
      findings[#findings + 1] = short(m.list) .. " `items` is missing created entity " .. tostring(want.id)
    end
  end
  return findings
end

p6m.grpc.probes["grpc-update"] = function(sut)
  local findings = {}
  local e = grpc_create(sut, "before", findings)
  if not e then return findings end
  local _, m = surface(sut)
  local st = rpc(sut.api, m.update, { id = e.id, display_name = "after" })
  if not st.ok then
    findings[#findings + 1] = short(m.update) .. " answered " .. status_text(st) .. ", not OK"
  elseif type(st.response) ~= "table" or st.response.display_name ~= "after" then
    findings[#findings + 1] = short(m.update) .. " didn't answer the entity with the new display_name"
  end
  local later = rpc(sut.api, m.get, { id = e.id })
  if not later.ok or type(later.response) ~= "table" or later.response.display_name ~= "after" then
    findings[#findings + 1] = "a later " .. short(m.get) .. " doesn't show the update"
  end
  return findings
end

p6m.grpc.probes["grpc-delete"] = function(sut)
  local findings = {}
  local e = grpc_create(sut, "doomed", findings)
  if not e then return findings end
  local _, m = surface(sut)
  local st = rpc(sut.api, m.delete, { id = e.id })
  if not st.ok then
    findings[#findings + 1] = short(m.delete) .. " answered " .. status_text(st) .. ", not OK"
  end
  local later = rpc(sut.api, m.get, { id = e.id })
  if later.code ~= "NotFound" then
    findings[#findings + 1] = "a later " .. short(m.get) .. " answered " .. status_text(later) .. ", not NotFound"
  end
  return findings
end

p6m.grpc.probes["grpc-not-found"] = function(sut)
  local findings = {}
  local _, m = surface(sut)
  local nobody = random_uuid()
  for _, c in ipairs({
    { m.get, { id = nobody } },
    { m.update, { id = nobody, display_name = "nobody" } },
    { m.delete, { id = nobody } },
  }) do
    local st = rpc(sut.api, c[1], c[2])
    if st.code ~= "NotFound" then
      findings[#findings + 1] = short(c[1]) .. " of an unknown id answered " .. status_text(st) .. ", not NotFound"
    end
  end
  return findings
end

p6m.grpc.probes["grpc-ports-from-env"] = function(sut)
  local findings = {}
  local _, m = surface(sut)
  local ok, client = pcall(grpc.client, sut.service_url)
  local st = ok and rpc(client, m.list, {}) or { ok = false, code = "Unavailable", message = first_line(client) }
  if not st.ok then
    findings[#findings + 1] = "nothing answered " .. short(m.list) .. " on GRPC_PORT (" .. status_text(st) .. ")"
  end
  for _, f in ipairs(p6m.service.probes.management_port(sut)) do findings[#findings + 1] = f end
  return findings
end

-- ── The hermetic checks, under their gRPC claim ids ─────────────────────────────────────────────

p6m.grpc.checks = {}
for _, rule in ipairs({ "manifest-env", "readiness-probe", "ci-build", "ci-image", "ci-publish", "ci-promote",
  "deploy-loop-on-demand", "deploy-loop-scheduled", "deploy-loop-suite", "deploy-loop-gated" }) do
  p6m.grpc.checks["grpc-" .. rule] = function(root, spec, language)
    return p6m.service.checks[rule](root, { transport = GRPC, spec = spec, language = language })
  end
end

-- ── The group ────────────────────────────────────────────────────────────────────────────────────

local GRPC_API_TESTS = {
  { "grpc-health", "grpc.health.v1 answers SERVING, and the management port answers health" },
  { "grpc-reflection", "reflection describes the service and grpc.health.v1" },
  { "grpc-create", "Create answers OK with the entity: id, display_name echoed" },
  { "grpc-read", "Get by id answers the entity" },
  { "grpc-list", "List holds every created entity, unpaged" },
  { "grpc-update", "Update changes the entity and a later Get shows it" },
  { "grpc-delete", "Delete answers OK and the entity is gone" },
  { "grpc-not-found", "an unknown id is NOT_FOUND to Get, Update and Delete" },
}

--- §1, API probes, against a booted sut (`p6m.sut`, transport "grpc", persistence selected).
function p6m.grpc.api(g, sut_fixture)
  for _, c in ipairs(GRPC_API_TESTS) do
    p6m.service.test(g, GRPC, "gRPC: " .. c[2], c[1]:sub(6),
      function(t) return p6m.grpc.probes[c[1]](t:use(sut_fixture)) end)
  end
end

--- §2, the runtime contract: the live sut, plus the rendered project's manifest and Dockerfile.
function p6m.grpc.runtime(g, sut_fixture, project_fixture, spec)
  p6m.service.test(g, GRPC, "gRPC: listens on GRPC_PORT and MANAGEMENT_PORT", "ports-from-env",
    function(t) return p6m.grpc.probes["grpc-ports-from-env"](t:use(sut_fixture)) end)
  p6m.service.runtime(g, GRPC, sut_fixture, project_fixture, spec)
end

--- §3, the rendered CI's shape.
function p6m.grpc.ci(g, project_fixture, spec, language)
  p6m.service.ci(g, GRPC, project_fixture, spec, language)
end

--- §4, the deploy loop, on the archetype repository at `root`.
function p6m.grpc.deploy_loop(g, root, language)
  p6m.service.deploy_loop(g, GRPC, root, language)
end

--- The whole gRPC contract in one call.
---@param o { language: string|table, spec: table, sut: any, project: any, root: string? }
function p6m.grpc.contract(g, o)
  assert(o and o.spec and o.sut and o.project, "p6m.grpc.contract needs { language, spec, sut, project }")
  local lang = p6m.grpc.language(o.language)
  p6m.grpc.api(g, o.sut)
  p6m.grpc.runtime(g, o.sut, o.project, o.spec)
  p6m.grpc.ci(g, o.project, o.spec, lang)
  p6m.grpc.deploy_loop(g, o.root or ".", lang)
end

return p6m
