-- Self-test for the REST transport contract (docs/design/transports/rest.md, YP6M-5208).
--
-- Every claim is driven against a fake: a compliant fake first, then broken one rule at a time,
-- so each check is shown to catch the break it names.
--   * API probes: a stateful http.mock playing the rendered service.
--   * Runtime, CI shape, deploy loop (hermetic parts): fixture trees written to a tempdir.
--   * Graceful shutdown: a tiny busybox image that answers readiness and handles SIGTERM, with a
--     sibling that ignores it. This one needs docker.
local p6m = require("p6m")

local DOC = "docs/design/transports/rest.md#"

local function no_findings(t, findings)
  t:expect(table.concat(findings, "\n"), "findings"):equals("")
end

-- Some finding names `pattern` (a plain substring): the check caught the break it should.
local function caught(t, findings, pattern)
  local joined = table.concat(findings, "\n")
  t:expect(#findings > 0, "the break is caught"):is_true()
  t:expect(joined:find(pattern, 1, true) ~= nil, "a finding names `" .. pattern .. "`:\n" .. joined)
    :is_true()
end

-- ── API probes: a fake REST service ──────────────────────────────────────────────────────────────

local id = p6m.identity{ project = "customer-service", entity = "customer" }
local BASE = p6m.api.rest_surface(id).base

-- A compliant in-memory service, with `breaks` naming one rule to violate.
local function fake_service(t, breaks)
  breaks = breaks or {}
  local store, order, seq = {}, {}, 0
  local svc = http.mock(t)
  local mgmt = http.mock(t)

  local health = breaks.health and { status = 503, json = { status = "down" } }
    or { status = 200, json = { status = "ok" } }
  mgmt:on{ method = "GET", path = "/health/readiness" }:reply(health)
  mgmt:on{ method = "GET", path = "/health/liveness" }:reply({ status = 200, json = { status = "ok" } })

  svc:on{ method = "POST", path = BASE }:reply(function(req)
    seq = seq + 1
    local rid = string.format("00000000-0000-4000-8000-%012d", seq)
    local e = { id = rid, displayName = req.json and req.json.displayName }
    if breaks.create_echo then e.displayName = "something else" end
    store[rid] = e
    order[#order + 1] = rid
    return { status = breaks.create_status or 201, json = e }
  end)

  svc:on{ method = "GET", path = BASE }:reply(function()
    local items = {}
    for _, rid in ipairs(order) do
      if store[rid] then items[#items + 1] = store[rid] end
    end
    if breaks.list_empty then items = {} end
    if breaks.list_wrapped then return { status = 200, json = { items = items } } end
    return { status = 200, json = items }
  end)

  svc:on{ method = "GET", route = BASE .. "/:id" }:reply(function(req)
    local e = store[req.params.id]
    if not e then return { status = breaks.missing_status or 404 } end
    if breaks.read_wrong then return { status = 200, json = { id = e.id, displayName = "stale" } } end
    return { status = 200, json = e }
  end)

  svc:on{ method = "PUT", route = BASE .. "/:id" }:reply(function(req)
    local e = store[req.params.id]
    if not e then return { status = breaks.missing_put_status or 404 } end
    if not breaks.update_lost then e.displayName = req.json and req.json.displayName end
    return { status = 200, json = e }
  end)

  svc:on{ method = "DELETE", route = BASE .. "/:id" }:reply(function(req)
    local e = store[req.params.id]
    if not e then return { status = 404 } end
    if not breaks.delete_kept then store[req.params.id] = nil end
    if breaks.delete_status then return { status = breaks.delete_status, json = e } end
    return { status = 204 }
  end)

  return {
    id = id,
    transport = "rest",
    api = http.client{ base_url = svc.url },
    management = http.client{ base_url = mgmt.url },
  }
end

local API_CASES = {
  { claim = "rest-health", breaks = { health = true }, says = "readiness" },
  { claim = "rest-create", breaks = { create_status = 200 }, says = "201" },
  { claim = "rest-create", breaks = { create_echo = true }, says = "displayName" },
  { claim = "rest-read", breaks = { read_wrong = true }, says = "displayName" },
  { claim = "rest-list", breaks = { list_empty = true }, says = "list" },
  { claim = "rest-update", breaks = { update_lost = true }, says = "later GET" },
  { claim = "rest-delete", breaks = { delete_status = 200 }, says = "204" },
  { claim = "rest-delete", breaks = { delete_kept = true }, says = "404" },
  { claim = "rest-not-found", breaks = { missing_status = 200 }, says = "GET" },
  { claim = "rest-not-found", breaks = { missing_put_status = 400 }, says = "PUT" },
}

prova.describe("REST contract: API probes", function()
  for _, claim in ipairs({ "rest-health", "rest-create", "rest-read", "rest-list", "rest-update",
    "rest-delete", "rest-not-found" }) do
    prova.test(claim .. ": a compliant service passes", { covers = DOC .. claim }, function(t)
      no_findings(t, p6m.rest.probes[claim](fake_service(t)))
    end)
  end

  for _, c in ipairs(API_CASES) do
    local label = next(c.breaks)
    prova.test(c.claim .. " catches " .. label, { covers = DOC .. c.claim }, function(t)
      caught(t, p6m.rest.probes[c.claim](fake_service(t, c.breaks)), c.says)
    end)
  end

  prova.test("rest-list accepts an { items = [...] } wrapper", { covers = DOC .. "rest-list" }, function(t)
    no_findings(t, p6m.rest.probes["rest-list"](fake_service(t, { list_wrapped = true })))
  end)

  prova.test("rest-ports-from-env: a service answering on both ports passes", {
    covers = DOC .. "rest-ports-from-env",
  }, function(t)
    no_findings(t, p6m.rest.probes["rest-ports-from-env"](fake_service(t)))
  end)

  prova.test("rest-ports-from-env catches a service port that never answers", {
    covers = DOC .. "rest-ports-from-env",
  }, function(t)
    local sut = fake_service(t)
    sut.api = http.client{ base_url = "http://127.0.0.1:" .. net.free_port() }
    caught(t, p6m.rest.probes["rest-ports-from-env"](sut), "SERVER_PORT")
  end)
end)

-- ── Rendered project: manifests and workflows ────────────────────────────────────────────────────

local APPLICATION = [[
apiVersion: meta.p6m.dev/v1alpha1
kind: PlatformApplication
metadata:
  name: example-service
spec:
  config:
    SERVER_PORT: "8080"
    MANAGEMENT_PORT: "8081"
    LOGGING_STRUCTURED: "true"
  deployment:
    image: ghcr.io/acme/acme-platform/example-service:latest
    ports:
      - protocol: http
        port: 8080
      - protocol: http
        port: 8081
    readinessProbe:
      port: 8081
      path: /health/readiness
]]

local DOCKERFILE = "FROM scratch AS runtime\nEXPOSE 8080\nEXPOSE 8081\nENTRYPOINT [\"/app\"]\n"

local BUILD = [[
name: Build
on:
  push:
    branches: [main]
  pull_request: {}
  workflow_dispatch: {}
jobs:
  build:
    runs-on: ubuntu-latest
    outputs:
      version: ${{ steps.cut-patch.outputs.version }}
      tag: ${{ steps.cut-patch.outputs.tag }}
    steps:
      - uses: actions/checkout@v5
      - uses: p6m-actions/dotnet-setup@v1
      - name: Cut Version
        if: github.ref_name == 'main'
        id: cut-patch
        uses: p6m-actions/dotnet-cut-tag@v1
        with:
          version-level: ${{ inputs.version-level || 'patch' }}
      - name: Build .NET Application
        uses: p6m-actions/dotnet-build@v1
        with:
          run-tests: true
          publish-artifacts: ${{ github.ref_name == 'main' }}
  platforms:
    runs-on: ubuntu-latest
    steps:
      - id: resolve
        run: echo
  image:
    needs: [build, platforms]
    runs-on: ${{ matrix.runner }}
    steps:
      - uses: actions/checkout@v5
      - name: Build and push by digest
        id: build
        uses: docker/build-push-action@v7
        with:
          context: .
          file: .platform/docker/prd/Dockerfile
          outputs: type=image,name=r/x,push-by-digest=true,name-canonical=true,push=${{ github.ref_name == 'main' }}
  publish:
    if: github.ref_name == 'main'
    needs: [build, image]
    runs-on: ubuntu-latest
    steps:
      - name: Assemble the multi-arch manifest
        id: manifest
        run: echo
      - name: Make Artifacts
        run: echo x | tee digest.txt
      - name: Create Github release
        uses: ncipollo/release-action@v1
        with:
          tag: ${{ needs.build.outputs.tag }}
          artifacts: "digest.txt"
      - name: Update Application Manifest
        uses: p6m-actions/platform-application-manifest-dispatch@v1
        with:
          environment: "dev"
          digest: ${{ steps.manifest.outputs.digest }}
]]

local PROMOTE = [[
name: Promote
on:
  workflow_dispatch:
    inputs:
      environment:
        required: true
        type: choice
        options:
          - stg
          - prd
      tag:
        required: true
        type: string
jobs:
  promote:
    runs-on: ubuntu-latest
    steps:
      - uses: p6m-actions/release-promote-to-environment@v1
        with:
          tag: ${{ inputs.tag }}
          environment: ${{ inputs.environment }}
]]

local spec = p6m.spec{
  language = "dotnet", shape = "full", transport = "rest",
  project = "example-service", entity = "example", solution = "acme-platform",
}

-- A compliant rendered project, with `edits` applied: path -> content, or a function of the
-- compliant content, or false to delete.
local function project(t, name, edits)
  local root = t:tempdir("rest-project-" .. name)
  local files = {
    [".platform/kubernetes/base/application.yaml"] = APPLICATION,
    [".platform/docker/prd/Dockerfile"] = DOCKERFILE,
    [".github/workflows/build.yaml"] = BUILD,
    [".github/workflows/promote.yaml"] = PROMOTE,
  }
  for k, v in pairs(edits or {}) do
    if type(v) == "function" then files[k] = v(files[k]) else files[k] = v or nil end
  end
  for rel, body in pairs(files) do fs.write(root .. "/" .. rel, body) end
  return root
end

local function sub(pattern, repl)
  return function(s)
    local out, n = s:gsub(pattern, repl)
    assert(n > 0, "fixture edit matched nothing: " .. pattern)
    return out
  end
end

local APP = ".platform/kubernetes/base/application.yaml"
local WF = ".github/workflows/build.yaml"
local PR = ".github/workflows/promote.yaml"
local lang = p6m.rest.LANGUAGES.dotnet

local PROJECT_CASES = {
  { claim = "rest-manifest-env", edits = { [APP] = sub('SERVER_PORT: "8080"', 'SERVER_PORT: "9090"') },
    says = "SERVER_PORT", label = "a SERVER_PORT the render wasn't answered with" },
  { claim = "rest-manifest-env", edits = { [APP] = sub('LOGGING_STRUCTURED: "true"', 'LOGGING_STRUCTURED: "false"') },
    says = "LOGGING_STRUCTURED", label = "unstructured logging" },
  { claim = "rest-manifest-env", edits = { [APP] = sub("        port: 8081\n", "        port: 9091\n") },
    says = "publishes", label = "an unpublished management port" },
  { claim = "rest-manifest-env", edits = { [".platform/docker/prd/Dockerfile"] = sub("EXPOSE 8081\n", "") },
    says = "EXPOSE", label = "a Dockerfile that doesn't expose the management port" },
  { claim = "rest-readiness-probe", edits = { [APP] = sub("path: /health/readiness", "path: /healthz") },
    says = "/health/readiness", label = "a probe on another path" },
  { claim = "rest-readiness-probe", edits = { [APP] = sub("      port: 8081\n      path", "      port: 8080\n      path") },
    says = "management port", label = "a probe on the service port" },
  { claim = "rest-ci-build", edits = { [WF] = sub("dotnet%-setup@v1", "dotnet-setup@v0") },
    says = "dotnet-setup", label = "a different setup action" },
  { claim = "rest-ci-build", edits = { [WF] = sub("        if: github.ref_name == 'main'\n        id: cut", "        id: cut") },
    says = "only on main", label = "a cut on every branch" },
  { claim = "rest-ci-build", edits = { [WF] = sub("run%-tests: true", "run-tests: false") },
    says = "run-tests", label = "tests turned off" },
  { claim = "rest-ci-build", edits = { [WF] = sub("actions/checkout@v5\n      %- uses: p6m", "actions/checkout@v4\n      - uses: p6m") },
    says = "checkout", label = "an old checkout major" },
  { claim = "rest-ci-build", edits = { [WF] = sub("tag: %${{ steps%.cut%-patch%.outputs%.tag }}", "tag: v0") },
    says = "outputs", label = "a tag output not from the cut" },
  { claim = "rest-ci-image", edits = { [WF] = sub("push=%${{ github%.ref_name == 'main' }}", "push=true") },
    says = "push", label = "a push from every branch" },
  { claim = "rest-ci-image", edits = { [WF] = sub("file: %.platform/docker/prd/Dockerfile", "file: .platform/docker/local/Dockerfile") },
    says = "prd/Dockerfile", label = "the local Dockerfile" },
  { claim = "rest-ci-image", edits = { [WF] = sub("needs: %[build, platforms%]", "needs: [platforms]") },
    says = "needs", label = "an image job that doesn't wait for build" },
  { claim = "rest-ci-publish", edits = { [WF] = sub("    if: github.ref_name == 'main'\n    needs: %[build, image%]", "    needs: [build, image]") },
    says = "only on main", label = "a publish from every branch" },
  { claim = "rest-ci-publish", edits = { [WF] = sub('artifacts: "digest.txt"', 'artifacts: "notes.txt"') },
    says = "digest.txt", label = "a release without the digest" },
  { claim = "rest-ci-publish", edits = { [WF] = sub('environment: "dev"', 'environment: "prd"') },
    says = "dev", label = "a dispatch straight to prd" },
  { claim = "rest-ci-promote", edits = { [PR] = sub("          %- prd\n", "") },
    says = "stg", label = "a promote that can't reach prd" },
  { claim = "rest-ci-promote", edits = { [PR] = sub("on:\n", "on:\n  push: {}\n") },
    says = "workflow_dispatch", label = "a promote on push" },
  { claim = "rest-ci-promote", edits = { [PR] = sub("release%-promote%-to%-environment@v1", "release-promote@v1") },
    says = "release-promote-to-environment", label = "another promote action" },
}

prova.describe("REST contract: the rendered project", function()
  for _, claim in ipairs({ "rest-manifest-env", "rest-readiness-probe", "rest-ci-build", "rest-ci-image",
    "rest-ci-publish", "rest-ci-promote" }) do
    prova.test(claim .. ": a compliant render passes", { covers = DOC .. claim }, function(t)
      no_findings(t, p6m.rest.checks[claim](project(t, "ok-" .. claim), spec, lang))
    end)
  end

  for i, c in ipairs(PROJECT_CASES) do
    prova.test(c.claim .. " catches " .. c.label, { covers = DOC .. c.claim }, function(t)
      caught(t, p6m.rest.checks[c.claim](project(t, "case-" .. i, c.edits), spec, lang), c.says)
    end)
  end

  prova.test("a language missing from the table is refused by name", {
    covers = DOC .. "rest-ci-build",
  }, function(t)
    local ok, err = pcall(p6m.rest.language, "cobol")
    t:expect(ok):is_false()
    t:expect(tostring(err)):contains("cobol")
  end)
end)

-- ── The archetype repository: the deploy loop ────────────────────────────────────────────────────

local E2E = [[
name: E2E Deploy Loop
on:
  workflow_dispatch:
    inputs:
      keep_resources:
        description: "Skip teardown."
        type: boolean
        default: false
  schedule:
    - cron: "0 6 * * 1"
concurrency:
  group: e2e-deploy-loop
  cancel-in-progress: false
permissions:
  contents: read
jobs:
  e2e:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - uses: prova-rs/run-action@v1
        with:
          profile: e2e
          args: "-U"
      - name: Attest the live deploy-loop claim
        run: prova attest p6m:docs/design/transports/rest.md#rest-deploy-loop-live
]]

local MANIFEST = [[
[requires]
prova = ">= 0.30"

[run]
proofs = ["proofs", "e2e"]

[profiles.e2e]
proofs = ["e2e"]
jobs = 1
switches = ["deploy-loop"]

[dependencies]
deploy   = "p6m-archetypes/prova-p6m-deploy-loop@v1"
]]

local ACCEPTANCE = [[
name: Acceptance
on:
  push:
    branches: [main]
  pull_request:
permissions:
  contents: read
jobs:
  acceptance:
    name: Prova
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - uses: prova-rs/run-action@v1
        with:
          profile: ci
      - name: Attest every claim (the live deploy loop reports GATED)
        run: prova attest --gated=warn
]]

local STEPS = { "preflight", "render", "push", "build", "release", "platform", "argo_appears",
  "argo_healthy", "deployment_healthy", "digest_deployed", "pods_stable" }

local LIVE = "p6m:docs/design/transports/rest.md#rest-deploy-loop-live"

-- An e2e suite registering `steps`; `opts` overrides the flow's switch and covers (false drops one).
local function suite_with(steps, opts)
  opts = opts or {}
  local switch = opts.switch == nil and "deploy-loop" or opts.switch
  local covers = opts.covers == nil and LIVE or opts.covers
  local flow_opts = { "serial = true" }
  if switch then flow_opts[#flow_opts + 1] = 'switch = "' .. switch .. '"' end
  if covers then flow_opts[#flow_opts + 1] = 'covers = "' .. covers .. '"' end
  local lines = { 'local deploy = require("deploy")', "local run = deploy.new_run(cfg, \"deploy-loop\")",
    'prova.flow("deploy-loop", { ' .. table.concat(flow_opts, ", ") .. " }, function(f)" }
  for _, s in ipairs(steps) do lines[#lines + 1] = '  deploy.step(f, run, "' .. s .. '")' end
  lines[#lines + 1] = "end)"
  return table.concat(lines, "\n") .. "\n"
end

local function archetype_repo(t, name, edits)
  local root = t:tempdir("rest-archetype-" .. name)
  local files = {
    ["prova.toml"] = MANIFEST,
    [".github/workflows/e2e.yaml"] = E2E,
    [".github/workflows/acceptance.yaml"] = ACCEPTANCE,
    ["e2e/deploy_loop_test.lua"] = suite_with(STEPS),
  }
  for k, v in pairs(edits or {}) do
    if type(v) == "function" then files[k] = v(files[k]) else files[k] = v or nil end
  end
  for rel, body in pairs(files) do fs.write(root .. "/" .. rel, body) end
  return root
end

local E2E_WF = ".github/workflows/e2e.yaml"
local SKIPPED = {}
for _, s in ipairs(STEPS) do if s ~= "digest_deployed" then SKIPPED[#SKIPPED + 1] = s end end
local SWAPPED = {}
for i, s in ipairs(STEPS) do SWAPPED[i] = s end
SWAPPED[4], SWAPPED[5] = SWAPPED[5], SWAPPED[4]

local LOOP_CASES = {
  { claim = "rest-deploy-loop-on-demand", edits = { [E2E_WF] = sub("on:\n", "on:\n  push:\n    branches: [main]\n") },
    says = "push", label = "a loop on every push" },
  { claim = "rest-deploy-loop-on-demand", edits = { [E2E_WF] = sub("  workflow_dispatch:\n    inputs:\n      keep_resources:\n        description: \"Skip teardown.\"\n        type: boolean\n        default: false\n", "") },
    says = "workflow_dispatch", label = "a loop nobody can start by hand" },
  { claim = "rest-deploy-loop-on-demand", edits = { [E2E_WF] = sub("type: boolean", "type: string") },
    says = "keep_resources", label = "a keep_resources input that isn't boolean" },
  { claim = "rest-deploy-loop-on-demand", edits = { [E2E_WF] = sub("contents: read", "contents: write") },
    says = "contents: read", label = "a write token" },
  { claim = "rest-deploy-loop-on-demand", edits = { [E2E_WF] = sub("profile: e2e", "profile: ci") },
    says = "profile: e2e", label = "the wrong profile" },
  { claim = "rest-deploy-loop-on-demand", edits = { [E2E_WF] = sub("      %- name: Attest the live deploy%-loop claim\n.-\n$", "") },
    says = "attest", label = "a loop whose run never attests the live claim" },
  { claim = "rest-deploy-loop-on-demand", edits = { [E2E_WF] = false },
    says = "e2e.yaml", label = "no e2e workflow" },
  { claim = "rest-deploy-loop-scheduled", edits = { [E2E_WF] = sub("  schedule:\n    %- cron: \"0 6 %* %* 1\"\n", "") },
    says = "schedule", label = "a loop that never runs by itself" },
  { claim = "rest-deploy-loop-scheduled", edits = { [E2E_WF] = sub("%* %* 1\"", "* * 3\"") },
    says = "Monday", label = "another language's weekday" },
  { claim = "rest-deploy-loop-scheduled", edits = { [E2E_WF] = sub("\"0 6 ", "\"0 14 ") },
    says = "06:00", label = "a daytime run" },
  { claim = "rest-deploy-loop-scheduled", edits = { [E2E_WF] = sub("%* %* 1\"", "* * *\"") },
    says = "weekly", label = "a daily run" },
  { claim = "rest-deploy-loop-scheduled", edits = { [E2E_WF] = sub("    %- cron: \"0 6 %* %* 1\"\n", "    - cron: \"0 6 * * 1\"\n    - cron: \"0 6 * * 4\"\n") },
    says = "one", label = "two runs a week" },
  { claim = "rest-deploy-loop-scheduled", edits = { [E2E_WF] = sub("concurrency:\n  group: e2e%-deploy%-loop\n  cancel%-in%-progress: false\n", "") },
    says = "concurrency", label = "no concurrency group" },
  { claim = "rest-deploy-loop-scheduled", edits = { [E2E_WF] = sub("group: e2e%-deploy%-loop", "group: ${{ github.workflow }}") },
    says = "e2e-deploy-loop", label = "a group of its own" },
  { claim = "rest-deploy-loop-scheduled", edits = { [E2E_WF] = sub("cancel%-in%-progress: false", "cancel-in-progress: true") },
    says = "cancel-in-progress", label = "a group that cancels a running loop" },
  { claim = "rest-deploy-loop-suite", edits = { ["prova.toml"] = sub("prova%-p6m%-deploy%-loop@v1", "prova-p6m-deploy-loop@main") },
    says = "deploy", label = "a deploy package on a branch" },
  { claim = "rest-deploy-loop-suite", edits = { ["prova.toml"] = sub("jobs = 1", "jobs = 4") },
    says = "jobs = 1", label = "a parallel e2e profile" },
  { claim = "rest-deploy-loop-suite", edits = { ["e2e/deploy_loop_test.lua"] = suite_with(SKIPPED) },
    says = "digest_deployed", label = "a skipped step" },
  { claim = "rest-deploy-loop-suite", edits = { ["e2e/deploy_loop_test.lua"] = suite_with(SWAPPED) },
    says = "order", label = "steps out of order" },
  { claim = "rest-deploy-loop-suite", edits = { ["e2e/deploy_loop_test.lua"] = false },
    says = "e2e/", label = "no e2e suite" },
  { claim = "rest-deploy-loop-gated", edits = { ["e2e/deploy_loop_test.lua"] = suite_with(STEPS, { switch = false }) },
    says = "switch", label = "a loop flow no switch holds back" },
  { claim = "rest-deploy-loop-gated", edits = { ["e2e/deploy_loop_test.lua"] = suite_with(STEPS, { switch = "e2e" }) },
    says = "deploy-loop", label = "a loop flow behind another switch" },
  { claim = "rest-deploy-loop-gated", edits = { ["e2e/deploy_loop_test.lua"] = suite_with(STEPS, { covers = false }) },
    says = "covers", label = "a loop flow that covers nothing" },
  { claim = "rest-deploy-loop-gated", edits = { ["prova.toml"] = sub('switches = %["deploy%-loop"%]\n', "") },
    says = "switches", label = "an e2e profile that never throws the switch" },
  { claim = "rest-deploy-loop-gated", edits = { ["prova.toml"] = sub('proofs = %["proofs", "e2e"%]', 'proofs = ["proofs"]') },
    says = "default proofs", label = "a loop the default run can't see (attest finds no proof)" },
  { claim = "rest-deploy-loop-gated", edits = { ["e2e/deploy_loop_test.lua"] = 'local deploy = require("deploy")\ndeploy.flow(deploy.from_env{})\n' },
    says = "deploy.flow", label = "the one-call deploy.flow form, which can't carry the switch" },
  { claim = "rest-deploy-loop-gated", edits = { [".github/workflows/acceptance.yaml"] = sub("prova attest %-%-gated=warn", "prova attest") },
    says = "--gated=warn", label = "a CI attest that fails on the gated claim" },
  { claim = "rest-deploy-loop-gated", edits = { [".github/workflows/acceptance.yaml"] = sub("      %- name: Attest every claim.-\n.-\n$", "") },
    says = "--gated=warn", label = "a CI that never attests" },
}

prova.describe("REST contract: the deploy loop", function()
  for _, claim in ipairs({ "rest-deploy-loop-on-demand", "rest-deploy-loop-scheduled", "rest-deploy-loop-suite",
    "rest-deploy-loop-gated" }) do
    prova.test(claim .. ": a compliant archetype passes", { covers = DOC .. claim }, function(t)
      no_findings(t, p6m.rest.checks[claim](archetype_repo(t, "ok-" .. claim), nil, "dotnet"))
    end)
  end

  for i, c in ipairs(LOOP_CASES) do
    prova.test(c.claim .. " catches " .. c.label, { covers = DOC .. c.claim }, function(t)
      caught(t, p6m.rest.checks[c.claim](archetype_repo(t, "case-" .. i, c.edits), nil, "dotnet"), c.says)
    end)
  end

  prova.test("rest-deploy-loop-scheduled reads each language's weekday from the table", {
    covers = DOC .. "rest-deploy-loop-scheduled",
  }, function(t)
    local root = archetype_repo(t, "python-day", { [E2E_WF] = sub("%* %* 1\"", "* * 2\"") })
    no_findings(t, p6m.rest.checks["rest-deploy-loop-scheduled"](root, nil, "python"))
    caught(t, p6m.rest.checks["rest-deploy-loop-scheduled"](root, nil, "dotnet"), "Monday")
  end)

  prova.test("rest-deploy-loop-scheduled accepts a day name for the weekday", {
    covers = DOC .. "rest-deploy-loop-scheduled",
  }, function(t)
    local root = archetype_repo(t, "day-name", { [E2E_WF] = sub("%* %* 1\"", "* * MON\"") })
    no_findings(t, p6m.rest.checks["rest-deploy-loop-scheduled"](root, nil, "dotnet"))
  end)
end)

-- ── Graceful shutdown: a real container, real SIGTERM ────────────────────────────────────────────

-- Busybox httpd answers readiness on the management port. The compliant image traps SIGTERM and
-- exits 0; the broken one ignores it, so `docker stop -t 10` kills it (137).
local function shutdown_image(t, name, on_term)
  local dir = t:tempdir("rest-shutdown-" .. name)
  fs.write(dir .. "/www/health/readiness", '{"status":"ok"}\n')
  fs.write(dir .. "/run.sh", table.concat({
    "#!/bin/sh",
    "httpd -f -p \"$MANAGEMENT_PORT\" -h /www &",
    "child=$!",
    "trap '" .. on_term .. "' TERM",
    "while :; do wait \"$child\"; done",
  }, "\n") .. "\n")
  fs.write(dir .. "/Dockerfile", table.concat({
    "FROM busybox:1.37",
    "COPY www /www",
    "COPY run.sh /run.sh",
    "RUN chmod +x /run.sh",
    'ENTRYPOINT ["/run.sh"]',
  }, "\n") .. "\n")
  return docker.build{ context = dir, tag = "prova-p6m-rest-shutdown-" .. name .. ":latest" }
end

local function shutdown_sut(image)
  return {
    id = id,
    image = image,
    env = { MANAGEMENT_PORT = tostring(p6m.MANAGEMENT_PORT), SERVER_PORT = tostring(p6m.SERVICE_PORT) },
  }
end

prova.group("REST contract: graceful shutdown", { requires = { "docker" } }, function(g)
  g:test("rest-graceful-shutdown: a service that stops on SIGTERM passes", {
    covers = DOC .. "rest-graceful-shutdown",
  }, function(t)
    local image = shutdown_image(t, "graceful", 'kill "$child"; exit 0')
    no_findings(t, p6m.rest.graceful_stop(t, shutdown_sut(image)))
  end)

  g:test("rest-graceful-shutdown catches a service that ignores SIGTERM", {
    covers = DOC .. "rest-graceful-shutdown",
  }, function(t)
    local image = shutdown_image(t, "stubborn", ":")
    caught(t, p6m.rest.graceful_stop(t, shutdown_sut(image)), "137")
  end)

  g:test("rest-graceful-shutdown catches a service that exits non-zero", {
    covers = DOC .. "rest-graceful-shutdown",
  }, function(t)
    local image = shutdown_image(t, "crashy", 'kill "$child"; exit 3')
    caught(t, p6m.rest.graceful_stop(t, shutdown_sut(image)), "exited 3")
  end)
end)

-- ── The deploy loop's live half: gated, by design ───────────────────────────────────────────────
-- In an archetype the e2e flow covers this claim behind the `deploy-loop` switch, so a hermetic run
-- reports it GATED and the E2E Deploy Loop run attests it. Here there is no live subject at all: the
-- same switch holds the proof back, and thrown, it fails loud rather than pretend.

prova.test("rest-deploy-loop-live: a fresh render reaches a running deployment", {
  covers = DOC .. "rest-deploy-loop-live",
  switch = "deploy-loop",
}, function(t)
  p6m.rest.deploy_loop_live(t)
end)
