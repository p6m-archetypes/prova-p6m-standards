-- Self-test for the repository standard (docs/standards.md §2c, R1–R9): each rule is driven
-- against a fixture repo written to a tempdir, compliant first, then broken one way at a time.
-- Hermetic: no network, no docker, no renders.
local p6m = require("p6m")

local MANIFEST = [==[
[requires]
prova = ">= 0.30"

[run]
proofs = ["proofs"]

[profiles.ci]
format = "json"
heed = ["p6m-pin"]

[[specs.source]]
type = "directory"
path = "docs/design"
]==]

local ACCEPTANCE = [[
name: Acceptance
on:
  push:
    branches: [main]
  pull_request:
jobs:
  acceptance:
    name: Prova
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - uses: prova-rs/run-action@v1
        with:
          profile: ci
      - run: prova attest
      - run: prova specs backfill
]]

local RELEASE = [[
name: Release
on:
  workflow_dispatch:
jobs:
  release:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - uses: p6m-actions/repository-release@v1
]]

local DESIGN = "# Design\n\n<!-- claim: renders -->\nIt renders.\n"
local ARCHETYPE_YAML = 'description: "x"\nrequires:\n  archetect: ">=3.4.3"\n'

-- A compliant repo of `kind`, with `edits` (relative path -> content, or false to delete) applied.
local function repo(t, kind, edits)
  local root = t:tempdir("repo-" .. kind)
  local files = {
    ["prova.toml"] = MANIFEST,
    [".github/workflows/acceptance.yaml"] = ACCEPTANCE,
    [".github/workflows/release.yaml"] = RELEASE,
    ["docs/design/design.md"] = DESIGN,
  }
  if kind == "archetype" then files["archetype.yaml"] = ARCHETYPE_YAML end
  for k, v in pairs(edits or {}) do files[k] = v or nil end
  for rel, body in pairs(files) do fs.write(root .. "/" .. rel, body) end
  return root
end

local function rules_hit(findings)
  local hit = {}
  for _, f in ipairs(findings) do hit[f.rule] = (hit[f.rule] or 0) + 1 end
  return hit
end

local COVERS = "docs/standards.md#repository-standard"

prova.describe("repository standard: a compliant repo passes", function()
  for _, kind in ipairs({ "archetype", "library", "action" }) do
    prova.test(kind .. " with every rule met has no findings", { covers = COVERS }, function(t)
      local findings = p6m.repo.check(repo(t, kind), kind)
      t:expect(#findings, findings[1] and findings[1].finding):equals(0)
    end)
  end

  prova.test("an action's manifest may live in .prova/", { covers = COVERS }, function(t)
    -- Its paths still resolve against the repository root, as prova reads them.
    local root = repo(t, "action", { ["prova.toml"] = false, [".prova/prova.toml"] = MANIFEST })
    t:expect(#p6m.repo.check(root, "action")):equals(0)
  end)
end)

prova.describe("repository standard: each rule fails on its own breach", function()
  local cases = {
    { "prova-floats", "a pinned run-action SHA",
      { [".github/workflows/acceptance.yaml"] = ACCEPTANCE:gsub("run%-action@v1", "run-action@6ebf6901cdee6b5a17402893b618dfc7a4fc27b7") } },
    { "prova-floats", "a local engine version",
      { [".github/workflows/acceptance.yaml"] = ACCEPTANCE:gsub("profile: ci", "profile: ci\n          version: v0.30.24") } },
    { "prova-floats", "no run-action at all",
      { [".github/workflows/acceptance.yaml"] = ACCEPTANCE:gsub("      %- uses: prova%-rs/run%-action@v1\n        with:\n          profile: ci\n", "") } },
    { "prova-floor", "an old floor", { ["prova.toml"] = MANIFEST:gsub(">= 0.30", ">= 0.16") } },
    { "claims-declared", "no specs source",
      { ["prova.toml"] = MANIFEST:gsub("%[%[specs%.source%]%].*$", "") } },
    { "claims-declared", "a specs source with no claim", { ["docs/design/design.md"] = "# Design\n" } },
    { "claims-held-in-ci", "no attest step",
      { [".github/workflows/acceptance.yaml"] = ACCEPTANCE:gsub("      %- run: prova attest\n", "") } },
    { "claims-held-in-ci", "no backfill step",
      { [".github/workflows/acceptance.yaml"] = ACCEPTANCE:gsub("      %- run: prova specs backfill\n", "") } },
    { "one-release-path", "the archetect-actions release",
      { [".github/workflows/release.yaml"] = RELEASE:gsub("p6m%-actions/", "archetect-actions/") } },
    { "one-release-path", "no release workflow", { [".github/workflows/release.yaml"] = false } },
    { "checkout-major", "checkout@v4",
      { [".github/workflows/release.yaml"] = RELEASE:gsub("checkout@v5", "checkout@v4") } },
    { "no-dev-trigger", "a push trigger on dev",
      { [".github/workflows/acceptance.yaml"] = ACCEPTANCE:gsub("branches: %[main%]", "branches: [main, dev]") } },
  }
  for _, c in ipairs(cases) do
    local rule, what, edits = c[1], c[2], c[3]
    for _, kind in ipairs({ "archetype", "library", "action" }) do
      prova.test(rule .. " catches " .. what .. " (" .. kind .. ")", { covers = COVERS }, function(t)
        local hit = rules_hit(p6m.repo.check(repo(t, kind, edits), kind))
        t:expect(hit[rule], rule .. " fires"):never():is_nil()
        for other in pairs(hit) do t:expect(other, "only " .. rule .. " fires"):equals(rule) end
      end)
    end
  end
end)

prova.describe("repository standard: the archetype-only rules", function()
  prova.test("pin-heeded catches a CI profile that only reminds", { covers = COVERS }, function(t)
    local root = repo(t, "archetype", { ["prova.toml"] = MANIFEST:gsub('heed = %["p6m%-pin"%]\n', "") })
    local hit = rules_hit(p6m.repo.check(root, "archetype"))
    t:expect(hit["pin-heeded"]):equals(1)
  end)

  prova.test("pin-heeded catches a CI profile that heeds other tags only", { covers = COVERS }, function(t)
    local root = repo(t, "archetype", { ["prova.toml"] = MANIFEST:gsub('heed = %["p6m%-pin"%]', 'heed = ["flaky"]') })
    t:expect(rules_hit(p6m.repo.check(root, "archetype"))["pin-heeded"]):equals(1)
  end)

  prova.test("archetect-3 catches an Archetect 2 requirement", { covers = COVERS }, function(t)
    local root = repo(t, "archetype", { ["archetype.yaml"] = 'requires:\n  archetect: "2.0.0"\n' })
    t:expect(rules_hit(p6m.repo.check(root, "archetype"))["archetect-3"]):equals(1)
  end)

  prova.test("archetect-3 accepts the caret-style exact form archetect reads as ^3", { covers = COVERS }, function(t)
    local root = repo(t, "archetype", { ["archetype.yaml"] = 'requires:\n  archetect: "3.4.3"\n' })
    t:expect(rules_hit(p6m.repo.check(root, "archetype"))["archetect-3"]):is_nil()
  end)

  prova.test("libraries and actions aren't held to the archetype-only rules", { covers = COVERS }, function(t)
    local root = repo(t, "library", { ["prova.toml"] = MANIFEST:gsub('heed = %["p6m%-pin"%]\n', "") })
    t:expect(#p6m.repo.check(root, "library")):equals(0)
  end)

  prova.test("an unknown kind is refused by name", { covers = COVERS }, function(t)
    local ok, err = pcall(p6m.repo.check, ".", "service")
    t:expect(ok):is_false()
    t:expect(tostring(err)):contains("archetype, library or action")
  end)
end)
