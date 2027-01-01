-- Self-test for the shared boundary (YP6M-5209): the transport-neutral rules live once, in
-- `p6m.service`, and both transport groups call them. Two things are proven here.
--
--   * REST stays as it was. `p6m.rest.contract` registers the same 19 tests, with the same names
--     and the same claim ids, as before the extraction, and every `p6m.rest.*` name an adopting
--     archetype uses still answers (dotnet-rest-service-archetype calls `contract`, `api` and
--     `runtime`). The per-rule behaviour is proven by proofs/rest_contract_test.lua, unchanged.
--   * gRPC registers the claims docs/design/transports/grpc.md states, through the same shared
--     groups: the neutral tests are the same functions, under the gRPC prefix and doc.
local p6m = require("p6m")

-- A stand-in for a prova group that records what would be registered, without running it.
local function recorder()
  local r = { tests = {} }
  function r:test(name, opts, fn)
    self.tests[#self.tests + 1] = { name = name, covers = opts and opts.covers, fn = fn }
  end
  return r
end

local function registered(r)
  local out = {}
  for _, t in ipairs(r.tests) do out[#out + 1] = t.covers .. " | " .. t.name end
  return table.concat(out, "\n")
end

local spec = p6m.spec{
  language = "dotnet", shape = "full", transport = "rest",
  project = "example-service", entity = "example", solution = "acme-platform",
}

local REST_DOC = "docs/design/transports/rest.md#"

-- Set `tbl[key] = value` for this test only: a falsifier's mutation must not leak into the tests
-- that run after it, because the package tables are shared by the whole run.
local function for_this_test(t, tbl, key, value)
  local old = tbl[key]
  tbl[key] = value
  t:defer(function() tbl[key] = old end)
end

-- Exactly what p6m.rest.contract registered before the extraction (YP6M-5208's init.lua), in order.
local REST_BEFORE = {
  { "rest-health", "REST: readiness and liveness answer on the management port" },
  { "rest-create", "REST: POST creates an entity: 201, id, displayName echoed" },
  { "rest-read", "REST: GET by id answers the entity" },
  { "rest-list", "REST: GET the collection lists every created entity" },
  { "rest-update", "REST: PUT updates the entity and a later GET shows it" },
  { "rest-delete", "REST: DELETE answers 204 and the entity is gone" },
  { "rest-not-found", "REST: an unknown id is 404 to GET, PUT and DELETE" },
  { "rest-ports-from-env", "REST: listens on SERVER_PORT and MANAGEMENT_PORT" },
  { "rest-manifest-env", "REST: the manifest injects the ports and structured logging" },
  { "rest-readiness-probe", "REST: the readiness probe targets the management port" },
  { "rest-graceful-shutdown", "REST: SIGTERM stops the service cleanly" },
  { "rest-ci-build", "REST CI: the build job sets up, cuts on main, builds and tests" },
  { "rest-ci-image", "REST CI: the image builds on every change and pushes only on main" },
  { "rest-ci-publish", "REST CI: main releases the digest and dispatches it to dev" },
  { "rest-ci-promote", "REST CI: promote moves a release to stg or prd on demand" },
  { "rest-deploy-loop-on-demand", "deploy loop: runs on demand, read-only, on the e2e profile, then attests" },
  { "rest-deploy-loop-scheduled", "deploy loop: runs weekly on this language's night, in the shared group" },
  { "rest-deploy-loop-suite", "deploy loop: the e2e suite registers every step in order" },
  { "rest-deploy-loop-gated", "deploy loop: the live flow is gated by its switch and attested with --gated=warn" },
}

prova.describe("the shared boundary: REST is unchanged", function()
  prova.test("p6m.rest.contract registers the same 19 tests, names and claims as before", {
    falsified_by = function(t) for_this_test(t, p6m.service.TRANSPORTS.rest, "label", "Rest") end,
  }, function(t)
    local r = recorder()
    p6m.rest.contract(r, { language = "dotnet", spec = spec, sut = {}, project = {}, root = "." })
    local want = {}
    for _, c in ipairs(REST_BEFORE) do want[#want + 1] = REST_DOC .. c[1] .. " | " .. c[2] end
    t:expect(registered(r)):equals(table.concat(want, "\n"))
  end)

  prova.test("api and runtime, which the dotnet REST archetype calls on its own, register their parts", {
    falsified_by = function(t) for_this_test(t, p6m.service.TRANSPORTS.rest, "name", "rst") end,
  }, function(t)
    local r = recorder()
    p6m.rest.api(r, {})
    p6m.rest.runtime(r, {}, {}, spec)
    t:expect(#r.tests):equals(11)
    t:expect(r.tests[8].covers):equals(REST_DOC .. "rest-ports-from-env")
  end)

  prova.test("the REST tables are the shared tables, not copies", {
    falsified_by = function(t) for_this_test(t, p6m.rest, "LANGUAGES", { dotnet = p6m.service.LANGUAGES.dotnet }) end,
  }, function(t)
    t:expect(rawequal(p6m.rest.LANGUAGES, p6m.service.LANGUAGES)):is_true()
    t:expect(rawequal(p6m.rest.DEPLOY_STEPS, p6m.service.DEPLOY_STEPS)):is_true()
    t:expect(rawequal(p6m.rest.DEPLOY_WEEKDAYS, p6m.service.DEPLOY_WEEKDAYS)):is_true()
    t:expect(p6m.rest.DEPLOY_HOUR):equals(6)
    t:expect(p6m.rest.LIVE_CLAIM):equals("p6m:docs/design/transports/rest.md#rest-deploy-loop-live")
    t:expect(rawequal(p6m.rest.graceful_stop, p6m.service.graceful_stop)):is_true()
    t:expect(rawequal(p6m.rest.language, p6m.service.language)):is_true()
  end)

  prova.test("every p6m.rest.checks claim is the shared rule under the REST prefix", {
    falsified_by = function(t) for_this_test(t, p6m.rest.checks, "rest-extra", function() return {} end) end,
  }, function(t)
    local names = {}
    for k in pairs(p6m.rest.checks) do names[#names + 1] = k end
    table.sort(names)
    t:expect(table.concat(names, ",")):equals(table.concat({
      "rest-ci-build", "rest-ci-image", "rest-ci-promote", "rest-ci-publish",
      "rest-deploy-loop-gated", "rest-deploy-loop-on-demand", "rest-deploy-loop-scheduled",
      "rest-deploy-loop-suite", "rest-manifest-env", "rest-readiness-probe",
    }, ","))
  end)
end)

local GRPC_DOC = "docs/design/transports/grpc.md#"

-- What p6m.grpc.contract registers: its own API probes, then the shared groups under its prefix.
local GRPC_CLAIMS = {
  "grpc-health", "grpc-reflection", "grpc-create", "grpc-read", "grpc-list", "grpc-update", "grpc-delete",
  "grpc-not-found",
  "grpc-ports-from-env", "grpc-manifest-env", "grpc-readiness-probe", "grpc-graceful-shutdown",
  "grpc-ci-build", "grpc-ci-image", "grpc-ci-publish", "grpc-ci-promote",
  "grpc-deploy-loop-on-demand", "grpc-deploy-loop-scheduled", "grpc-deploy-loop-suite", "grpc-deploy-loop-gated",
}

prova.describe("the shared boundary: gRPC runs the same shared groups", function()
  prova.test("p6m.grpc.contract registers one test per hermetic-or-live claim, in the gRPC doc", function(t)
    local r = recorder()
    local gspec = p6m.spec{ language = "dotnet", shape = "full", transport = "grpc",
      project = "example-service", entity = "example", solution = "acme-platform" }
    p6m.grpc.contract(r, { language = "dotnet", spec = gspec, sut = {}, project = {}, root = "." })
    local got = {}
    for _, x in ipairs(r.tests) do got[#got + 1] = x.covers end
    local want = {}
    for _, c in ipairs(GRPC_CLAIMS) do want[#want + 1] = GRPC_DOC .. c end
    t:expect(table.concat(got, "\n")):equals(table.concat(want, "\n"))
  end)

  prova.test("gRPC shares the language rows and the deploy-loop tables", function(t)
    t:expect(rawequal(p6m.grpc.LANGUAGES, p6m.service.LANGUAGES)):is_true()
    t:expect(rawequal(p6m.grpc.DEPLOY_STEPS, p6m.service.DEPLOY_STEPS)):is_true()
    t:expect(rawequal(p6m.grpc.DEPLOY_WEEKDAYS, p6m.service.DEPLOY_WEEKDAYS)):is_true()
    t:expect(p6m.grpc.LIVE_CLAIM):equals("p6m:docs/design/transports/grpc.md#grpc-deploy-loop-live")
  end)

  prova.test("an unknown transport is refused by name", {
    falsified_by = function(t) for_this_test(t, p6m.service.TRANSPORTS, "soap", { name = "soap" }) end,
  }, function(t)
    local ok, err = pcall(p6m.service.transport, "soap")
    t:expect(ok):is_false()
    t:expect(tostring(err)):contains("soap")
  end)
end)
