-- Self-test for the gRPC transport contract (docs/design/transports/grpc.md, YP6M-5209).
--
-- Every claim is driven against a fake: a compliant fake first, then broken one rule at a time,
-- so each check is shown to catch the break it names.
--   * API probes: a stateful grpc.mock playing the rendered service. The mock is a real gRPC
--     server that serves reflection for the protos it is given, so the probes drive it exactly as
--     they drive a rendered service: with Prova's `grpc` client and no `.proto` of their own.
--   * Runtime, CI shape, deploy loop (hermetic parts): fixture trees written to a tempdir. These
--     rules are the shared `p6m.service` ones; proofs/rest_contract_test.lua drives every break
--     of them, and this file shows each is wired under the gRPC claim with gRPC's facts.
--   * Graceful shutdown: the busybox images the REST test uses. This one needs docker.
local p6m = require("p6m")

local DOC = "docs/design/transports/grpc.md#"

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

-- ── API probes: a fake gRPC service ──────────────────────────────────────────────────────────────

local id = p6m.identity{ project = "customer-service", entity = "customer" }
local SURFACE = p6m.api.grpc_surface(id)
local SVC = SURFACE.full_service -- customer_service.CustomerService

-- S2's service as the contract states it: the entity returned directly, an empty Delete response,
-- `items` and nothing else in the List response (no paging, decided 2027-01-01). `package` is a
-- parameter so a case can serve a service reflection describes under another name; `paging` adds
-- a `next_page_token` to the List response, as three archetypes' protos declared it.
local function service_proto(package, paging)
  return table.concat({
    'syntax = "proto3";',
    "package " .. package .. ";",
    "service CustomerService {",
    "  rpc CreateCustomer(CreateCustomerRequest) returns (Customer);",
    "  rpc GetCustomer(GetCustomerRequest) returns (Customer);",
    "  rpc ListCustomers(ListCustomersRequest) returns (ListCustomersResponse);",
    "  rpc UpdateCustomer(UpdateCustomerRequest) returns (Customer);",
    "  rpc DeleteCustomer(DeleteCustomerRequest) returns (DeleteCustomerResponse);",
    "}",
    "message Customer { string id = 1; string display_name = 2; }",
    "message CreateCustomerRequest { string display_name = 1; }",
    "message GetCustomerRequest { string id = 1; }",
    "message ListCustomersRequest {}",
    "message ListCustomersResponse { repeated Customer items = 1;"
      .. (paging and " string next_page_token = 2;" or "") .. " }",
    "message UpdateCustomerRequest { string id = 1; string display_name = 2; }",
    "message DeleteCustomerRequest { string id = 1; }",
    "message DeleteCustomerResponse {}",
  }, "\n") .. "\n"
end

local HEALTH_PROTO = [[
syntax = "proto3";
package grpc.health.v1;
message HealthCheckRequest { string service = 1; }
message HealthCheckResponse {
  enum ServingStatus { UNKNOWN = 0; SERVING = 1; NOT_SERVING = 2; SERVICE_UNKNOWN = 3; }
  ServingStatus status = 1;
}
service Health { rpc Check(HealthCheckRequest) returns (HealthCheckResponse); }
]]

-- A compliant in-memory service, with `breaks` naming one rule to violate.
local function fake_service(t, breaks)
  breaks = breaks or {}
  local dir = t:tempdir("grpc-fake-protos")
  local package = breaks.other_package and "someone_else" or SURFACE.package
  local protos = { dir .. "/service.proto" }
  fs.write(protos[1], service_proto(package, breaks.paging_declared or breaks.paging_filled))
  if not breaks.health_undescribed then
    protos[2] = dir .. "/health.proto"
    fs.write(protos[2], HEALTH_PROTO)
  end
  local m = grpc.mock(t, { proto = protos })
  local S = package .. ".CustomerService"
  local store, order, seq = {}, {}, 0

  if not breaks.health_undescribed then
    m:on{ method = "grpc.health.v1.Health/Check" }:reply({
      response = { status = breaks.not_serving and "NOT_SERVING" or "SERVING" },
    })
  end

  m:on{ method = S .. "/CreateCustomer" }:reply(function(call)
    if breaks.create_code then return { code = breaks.create_code, message = "broken" } end
    seq = seq + 1
    local rid = string.format("00000000-0000-4000-8000-%012d", seq)
    local e = { id = rid, display_name = call.request.display_name }
    store[rid] = e
    order[#order + 1] = rid
    local answer = { id = breaks.create_no_id and "" or rid, display_name = e.display_name }
    if breaks.create_echo then answer.display_name = "something else" end
    return { response = answer }
  end)

  m:on{ method = S .. "/GetCustomer" }:reply(function(call)
    local e = store[call.request.id]
    if not e then return { code = breaks.missing_get_code or "NotFound", message = "no such customer" } end
    if breaks.read_wrong then return { response = { id = e.id, display_name = "stale" } } end
    return { response = { id = e.id, display_name = e.display_name } }
  end)

  m:on{ method = S .. "/ListCustomers" }:reply(function()
    local items = {}
    for _, rid in ipairs(order) do
      if store[rid] then items[#items + 1] = { id = rid, display_name = store[rid].display_name } end
    end
    local answer = {}
    if not breaks.list_empty and #items > 0 then answer.items = items end
    -- Declared and left unset, the field still reaches the caller: the client decodes from the
    -- reflected schema, so a declared string field arrives as "".
    if breaks.paging_filled then answer.next_page_token = "page-2" end
    return { response = answer }
  end)

  m:on{ method = S .. "/UpdateCustomer" }:reply(function(call)
    local e = store[call.request.id]
    if not e then return { code = breaks.missing_update_code or "NotFound", message = "no such customer" } end
    if not breaks.update_lost then e.display_name = call.request.display_name end
    return { response = { id = e.id, display_name = call.request.display_name } }
  end)

  m:on{ method = S .. "/DeleteCustomer" }:reply(function(call)
    local e = store[call.request.id]
    if not e then
      if breaks.missing_delete_ok then return {} end
      return { code = "NotFound", message = "no such customer" }
    end
    if breaks.delete_code then return { code = breaks.delete_code, message = "broken" } end
    if not breaks.delete_kept then store[call.request.id] = nil end
    return {}
  end)

  local mgmt = http.mock(t)
  local health = breaks.management_down and { status = 503, json = { status = "down" } }
    or { status = 200, json = { status = "ok" } }
  mgmt:on{ method = "GET", path = "/health/readiness" }:reply(health)
  mgmt:on{ method = "GET", path = "/health/liveness" }:reply({ status = 200, json = { status = "ok" } })

  local service_url = m.endpoint
  if breaks.no_reflection then
    -- Something answers on the port, but it is not a gRPC server with reflection.
    service_url = http.mock(t).url:gsub("^http://", "")
  end
  return {
    id = id,
    transport = "grpc",
    api = grpc.client(m.endpoint),
    service_url = service_url,
    management = http.client{ base_url = mgmt.url },
  }
end

local API_CLAIMS = { "grpc-health", "grpc-reflection", "grpc-create", "grpc-read", "grpc-list", "grpc-update",
  "grpc-delete", "grpc-not-found" }

local API_CASES = {
  { claim = "grpc-health", breaks = { not_serving = true }, says = "SERVING" },
  { claim = "grpc-health", breaks = { health_undescribed = true }, says = "grpc.health.v1.Health" },
  { claim = "grpc-health", breaks = { management_down = true }, says = "readiness" },
  { claim = "grpc-reflection", breaks = { no_reflection = true }, says = "reflection" },
  { claim = "grpc-reflection", breaks = { other_package = true }, says = SVC },
  { claim = "grpc-reflection", breaks = { health_undescribed = true }, says = "grpc.health.v1.Health" },
  { claim = "grpc-create", breaks = { create_code = "Internal" }, says = "Internal" },
  { claim = "grpc-create", breaks = { create_no_id = true }, says = "id" },
  { claim = "grpc-create", breaks = { create_echo = true }, says = "display_name" },
  { claim = "grpc-create", breaks = { other_package = true }, says = "CreateCustomer" },
  { claim = "grpc-read", breaks = { read_wrong = true }, says = "display_name" },
  { claim = "grpc-list", breaks = { list_empty = true }, says = "items" },
  { claim = "grpc-list", breaks = { paging_declared = true }, says = "next_page_token" },
  { claim = "grpc-list", breaks = { paging_filled = true }, says = "next_page_token" },
  { claim = "grpc-update", breaks = { update_lost = true }, says = "later GetCustomer" },
  { claim = "grpc-delete", breaks = { delete_code = "Internal" }, says = "Internal" },
  { claim = "grpc-delete", breaks = { delete_kept = true }, says = "NotFound" },
  { claim = "grpc-not-found", breaks = { missing_get_code = "Internal" }, says = "GetCustomer" },
  { claim = "grpc-not-found", breaks = { missing_update_code = "InvalidArgument" }, says = "UpdateCustomer" },
  { claim = "grpc-not-found", breaks = { missing_delete_ok = true }, says = "DeleteCustomer" },
}

prova.describe("gRPC contract: API probes", function()
  for _, claim in ipairs(API_CLAIMS) do
    prova.test(claim .. ": a compliant service passes", { covers = DOC .. claim }, function(t)
      no_findings(t, p6m.grpc.probes[claim](fake_service(t)))
    end)
  end

  for _, c in ipairs(API_CASES) do
    local label = next(c.breaks)
    prova.test(c.claim .. " catches " .. label, { covers = DOC .. c.claim }, function(t)
      caught(t, p6m.grpc.probes[c.claim](fake_service(t, c.breaks)), c.says)
    end)
  end

  prova.test("grpc-ports-from-env: a service answering on both ports passes", {
    covers = DOC .. "grpc-ports-from-env",
  }, function(t)
    no_findings(t, p6m.grpc.probes["grpc-ports-from-env"](fake_service(t)))
  end)

  prova.test("grpc-ports-from-env catches a gRPC port that never answers", {
    covers = DOC .. "grpc-ports-from-env",
  }, function(t)
    local sut = fake_service(t)
    sut.service_url = "127.0.0.1:" .. net.free_port()
    caught(t, p6m.grpc.probes["grpc-ports-from-env"](sut), "GRPC_PORT")
  end)

  prova.test("grpc-ports-from-env catches a management port that never answers", {
    covers = DOC .. "grpc-ports-from-env",
  }, function(t)
    local sut = fake_service(t)
    sut.management = http.client{ base_url = "http://127.0.0.1:" .. net.free_port() }
    caught(t, p6m.grpc.probes["grpc-ports-from-env"](sut), "MANAGEMENT_PORT")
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
    GRPC_PORT: "50051"
    MANAGEMENT_PORT: "50052"
    LOGGING_STRUCTURED: "true"
  deployment:
    image: ghcr.io/acme/acme-platform/example-service:latest
    ports:
      - protocol: grpc
        port: 50051
      - protocol: http
        port: 50052
    readinessProbe:
      port: 50052
      path: /health/readiness
]]

local DOCKERFILE = "FROM scratch AS runtime\nEXPOSE 50051\nEXPOSE 50052\nENTRYPOINT [\"/app\"]\n"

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
      - name: Build .NET Application
        uses: p6m-actions/dotnet-build@v1
        with:
          run-tests: true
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
]]

local spec = p6m.spec{
  language = "dotnet", shape = "full", transport = "grpc",
  project = "example-service", entity = "example", solution = "acme-platform",
}

local function project(t, name, edits)
  local root = t:tempdir("grpc-project-" .. name)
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
local lang = p6m.grpc.LANGUAGES.dotnet

local PROJECT_CASES = {
  { claim = "grpc-manifest-env", edits = { [APP] = sub('GRPC_PORT: "50051"', 'SERVER_PORT: "50051"') },
    says = "GRPC_PORT", label = "the REST port variable instead of GRPC_PORT" },
  { claim = "grpc-manifest-env", edits = { [APP] = sub('GRPC_PORT: "50051"', 'GRPC_PORT: "8080"') },
    says = "GRPC_PORT", label = "a GRPC_PORT the render wasn't answered with" },
  { claim = "grpc-manifest-env", edits = { [APP] = sub("      %- protocol: grpc\n", "      - protocol: http\n") },
    says = "protocol", label = "a service port published as http" },
  { claim = "grpc-manifest-env", edits = { [APP] = sub("      %- protocol: grpc\n        port: 50051", "      - port: 50051") },
    says = "protocol (none)", label = "a service port published with no protocol" },
  { claim = "grpc-manifest-env", edits = { [APP] = sub('LOGGING_STRUCTURED: "true"', 'LOGGING_STRUCTURED: "false"') },
    says = "LOGGING_STRUCTURED", label = "unstructured logging" },
  { claim = "grpc-manifest-env", edits = { [".platform/docker/prd/Dockerfile"] = sub("EXPOSE 50051\n", "") },
    says = "EXPOSE", label = "a Dockerfile that doesn't expose the gRPC port" },
  { claim = "grpc-readiness-probe", edits = { [APP] = sub("      port: 50052\n      path", "      port: 50051\n      path") },
    says = "management port", label = "a probe on the gRPC port" },
  { claim = "grpc-readiness-probe", edits = { [APP] = sub("path: /health/readiness", "path: /healthz") },
    says = "/health/readiness", label = "a probe on another path" },
  { claim = "grpc-ci-build", edits = { [WF] = sub("        if: github.ref_name == 'main'\n        id: cut", "        id: cut") },
    says = "only on main", label = "a cut on every branch" },
  { claim = "grpc-ci-build", edits = { [WF] = sub("run%-tests: true", "run-tests: false") },
    says = "run-tests", label = "tests turned off" },
  { claim = "grpc-ci-image", edits = { [WF] = sub("push=%${{ github%.ref_name == 'main' }}", "push=true") },
    says = "push", label = "a push from every branch" },
  { claim = "grpc-ci-publish", edits = { [WF] = sub('environment: "dev"', 'environment: "prd"') },
    says = "dev", label = "a dispatch straight to prd" },
  { claim = "grpc-ci-promote", edits = { [PR] = sub("on:\n", "on:\n  push: {}\n") },
    says = "workflow_dispatch", label = "a promote on push" },
}

prova.describe("gRPC contract: the rendered project", function()
  for _, claim in ipairs({ "grpc-manifest-env", "grpc-readiness-probe", "grpc-ci-build", "grpc-ci-image",
    "grpc-ci-publish", "grpc-ci-promote" }) do
    prova.test(claim .. ": a compliant render passes", { covers = DOC .. claim }, function(t)
      no_findings(t, p6m.grpc.checks[claim](project(t, "ok-" .. claim), spec, lang))
    end)
  end

  for i, c in ipairs(PROJECT_CASES) do
    prova.test(c.claim .. " catches " .. c.label, { covers = DOC .. c.claim }, function(t)
      caught(t, p6m.grpc.checks[c.claim](project(t, "case-" .. i, c.edits), spec, lang), c.says)
    end)
  end
end)

-- ── The archetype repository: the deploy loop ────────────────────────────────────────────────────

local LIVE = "p6m:docs/design/transports/grpc.md#grpc-deploy-loop-live"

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
    - cron: "0 8 * * 1"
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
      - name: Attest the live deploy-loop claim
        run: prova attest p6m:docs/design/transports/grpc.md#grpc-deploy-loop-live
]]

local MANIFEST = [[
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
  pull_request:
permissions:
  contents: read
jobs:
  acceptance:
    runs-on: ubuntu-latest
    steps:
      - uses: prova-rs/run-action@v1
      - name: Attest every claim (the live deploy loop reports GATED)
        run: prova attest --gated=warn
]]

local STEPS = { "preflight", "render", "push", "build", "release", "platform", "argo_appears",
  "argo_healthy", "deployment_healthy", "digest_deployed", "pods_stable" }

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
  local root = t:tempdir("grpc-archetype-" .. name)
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
local REST_LIVE = "p6m:docs/design/transports/rest.md#rest-deploy-loop-live"
local SWAPPED = {}
for i, s in ipairs(STEPS) do SWAPPED[i] = s end
SWAPPED[4], SWAPPED[5] = SWAPPED[5], SWAPPED[4]

local LOOP_CASES = {
  { claim = "grpc-deploy-loop-on-demand", edits = { [E2E_WF] = sub("grpc%.md#grpc%-deploy%-loop%-live", "rest.md#rest-deploy-loop-live") },
    says = "grpc-deploy-loop-live", label = "a loop that attests the REST claim instead" },
  { claim = "grpc-deploy-loop-on-demand", edits = { [E2E_WF] = sub("contents: read", "contents: write") },
    says = "contents: read", label = "a write token" },
  { claim = "grpc-deploy-loop-scheduled", edits = { [E2E_WF] = sub("\"0 8 ", "\"0 6 ") },
    says = "08:00", label = "REST's hour, the same night as the language's REST loop" },
  { claim = "grpc-deploy-loop-scheduled", edits = { [E2E_WF] = sub("%* %* 1\"", "* * 2\"") },
    says = "Monday", label = "another language's night" },
  { claim = "grpc-deploy-loop-scheduled", edits = { [E2E_WF] = sub("cancel%-in%-progress: false", "cancel-in-progress: true") },
    says = "cancel-in-progress", label = "a group that cancels a running loop" },
  { claim = "grpc-deploy-loop-suite", edits = { ["e2e/deploy_loop_test.lua"] = suite_with(SWAPPED) },
    says = "order", label = "steps out of order" },
  { claim = "grpc-deploy-loop-gated", edits = { ["e2e/deploy_loop_test.lua"] = suite_with(STEPS, { covers = REST_LIVE }) },
    says = LIVE, label = "a loop flow that covers the REST claim" },
  { claim = "grpc-deploy-loop-gated", edits = { ["e2e/deploy_loop_test.lua"] = suite_with(STEPS, { switch = false }) },
    says = "switch", label = "a loop flow no switch holds back" },
}

prova.describe("gRPC contract: the deploy loop", function()
  for _, claim in ipairs({ "grpc-deploy-loop-on-demand", "grpc-deploy-loop-scheduled", "grpc-deploy-loop-suite",
    "grpc-deploy-loop-gated" }) do
    prova.test(claim .. ": a compliant archetype passes", { covers = DOC .. claim }, function(t)
      no_findings(t, p6m.grpc.checks[claim](archetype_repo(t, "ok-" .. claim), nil, "dotnet"))
    end)
  end

  for i, c in ipairs(LOOP_CASES) do
    prova.test(c.claim .. " catches " .. c.label, { covers = DOC .. c.claim }, function(t)
      caught(t, p6m.grpc.checks[c.claim](archetype_repo(t, "case-" .. i, c.edits), nil, "dotnet"), c.says)
    end)
  end
end)

-- ── Graceful shutdown: a real container, real SIGTERM ────────────────────────────────────────────

local function shutdown_image(t, name, on_term)
  local dir = t:tempdir("grpc-shutdown-" .. name)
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
  return docker.build{ context = dir, tag = "prova-p6m-grpc-shutdown-" .. name .. ":latest" }
end

local function shutdown_sut(image)
  return {
    id = id,
    image = image,
    env = { MANAGEMENT_PORT = tostring(p6m.MANAGEMENT_PORT), GRPC_PORT = tostring(p6m.SERVICE_PORT) },
  }
end

prova.group("gRPC contract: graceful shutdown", { requires = { "docker" } }, function(g)
  g:test("grpc-graceful-shutdown: a service that stops on SIGTERM passes", {
    covers = DOC .. "grpc-graceful-shutdown",
  }, function(t)
    local image = shutdown_image(t, "graceful", 'kill "$child"; exit 0')
    no_findings(t, p6m.grpc.graceful_stop(t, shutdown_sut(image)))
  end)

  g:test("grpc-graceful-shutdown catches a service that ignores SIGTERM", {
    covers = DOC .. "grpc-graceful-shutdown",
  }, function(t)
    local image = shutdown_image(t, "stubborn", ":")
    caught(t, p6m.grpc.graceful_stop(t, shutdown_sut(image)), "137")
  end)
end)

-- ── The deploy loop's live half: gated, by design ───────────────────────────────────────────────

prova.test("grpc-deploy-loop-live: a fresh render reaches a running deployment", {
  covers = DOC .. "grpc-deploy-loop-live",
  switch = "deploy-loop",
}, function(t)
  p6m.grpc.deploy_loop_live(t)
end)
