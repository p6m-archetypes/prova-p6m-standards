-- Self-test for the repository standard (docs/standards.md §2c, R1–R12): each rule is driven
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

-- R11: a p6m action other than the release, which R5 holds to `@v1` exactly.
local BUILD = "on: push\njobs:\n  b:\n    runs-on: x\n    steps:\n      - uses: p6m-actions/rust-build@v1\n"

local DESIGN = "# Design\n\n<!-- claim: renders -->\nIt renders.\n"
local ARCHETYPE_YAML = 'description: "x"\nrequires:\n  archetect: ">=3.4.3"\n'
  .. 'catalog:\n  rust-ci:\n    source: "https://github.com/p6m-archetypes/rust-ci-library.git#v1"\n'
  .. '  gitignore:\n    source: "https://github.com/archetect-common/gitignore-library.git"\n'
-- R10: words a README may use that only look like the retired branch.
local README = "# repo\n\nChanges land on `main` through a reviewed pull request, and a release moves the `v1`"
  .. " tag. Render it with `archetect render https://github.com/p6m-archetypes/x.git#v1`. See the"
  .. " development guide, the devcontainer, the dev-tools page, [DevOps](#devops) and https://x.dev.\n"
-- R12: the scaffold's ignore file, which `prova init project` writes too.
local GITIGNORE = "# Prova: machine-local state.\n.last-failed.json\n/.luarc.json\n"

-- A compliant repo of `kind`, with `edits` (relative path -> content, or false to delete) applied.
local function repo(t, kind, edits)
  local root = t:tempdir("repo-" .. kind)
  local files = {
    ["prova.toml"] = MANIFEST,
    [".github/workflows/acceptance.yaml"] = ACCEPTANCE,
    [".github/workflows/release.yaml"] = RELEASE,
    [".github/workflows/build.yaml"] = BUILD,
    ["docs/design/design.md"] = DESIGN,
    ["README.md"] = README,
    [".gitignore"] = GITIGNORE,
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
    { "no-dev-docs", "a README describing the dev branch",
      { ["README.md"] = "# repo\n\nAll implementation lives on the long-running `dev` branch.\n" } },
    { "no-dev-docs", "a doc rendering from #dev",
      { ["docs/usage.md"] = "archetect render https://github.com/p6m-archetypes/x.git#dev\n" } },
    { "no-dev-docs", "a rendered README linking the dev tree",
      { ["contents/base/README.md"] = "See https://github.com/p6m-archetypes/x/tree/dev for more.\n" } },
    { "floating-majors", "a p6m action on a full version",
      { [".github/workflows/build.yaml"] = BUILD:gsub("rust%-build@v1", "rust-build@v1.4.2") } },
    { "floating-majors", "a p6m action on a SHA",
      { [".github/workflows/build.yaml"] = BUILD:gsub("rust%-build@v1", "rust-build@0123456789abcdef0123456789abcdef01234567") } },
    { "floating-majors", "a p6m action on a branch, in a rendered workflow template",
      { ["contents/base/.github/workflows/build.yaml"] = "name: {{ project-name }}\njobs:\n  b:\n"
        .. "    steps:\n      - uses: 'p6m-actions/rust-build@main'\n" } },
    { "floating-majors", "a composite action calling a p6m action on a branch",
      { ["action.yml"] = "runs:\n  using: composite\n  steps:\n    - uses: p6m-actions/token-exchange@main\n" } },
    { "floating-majors", "a p6m library on a full version",
      { ["archetype.yaml"] = ARCHETYPE_YAML:gsub("library%.git#v1", "library.git#v1.2.3") } },
    { "floating-majors", "a p6m library on its default branch",
      { ["archetype.yaml"] = ARCHETYPE_YAML:gsub("library%.git#v1", "library.git") } },
    { "floating-majors", "a p6m library on #dev",
      { ["archetype.yaml"] = ARCHETYPE_YAML:gsub("library%.git#v1", "library.git#dev") } },
    { "floating-majors", "a short-form component with no ref, as java-project-attributes has",
      { ["archetype.yaml"] = ARCHETYPE_YAML .. "components:\n  org-prompts: https://github.com/p6m-archetypes/org-prompts.archetype.git\n" } },
    { "floating-majors", "a short-form component over SSH with no ref, as kuberay has",
      { ["archetype.yaml"] = ARCHETYPE_YAML .. "components:\n  org-prompts: git@github.com:p6m-archetypes/org-prompts.archetype.git\n" } },
    { "floating-majors", "a source listed as a sequence item on a branch",
      { ["archetype.yaml"] = ARCHETYPE_YAML .. "includes:\n  - 'https://github.com/p6m-archetypes/org-prompts.archetype.git#main'\n" } },
    { "floating-majors", "a source over SSH on a branch",
      { ["archetype.yaml"] = ARCHETYPE_YAML:gsub("https://github%.com/p6m%-archetypes/rust%-ci%-library%.git#v1", "git@github.com:p6m-archetypes/rust-ci-library.git#main") } },
    { "floating-majors", "a Prova package on a full version",
      { ["prova.toml"] = MANIFEST .. '\n[dependencies]\np6m = { git = "https://github.com/p6m-archetypes/prova-p6m-standards", tag = "v1.2.3" }\n' } },
    { "floating-majors", "a Prova package on a branch",
      { ["prova.toml"] = MANIFEST .. '\n[dependencies]\np6m = { git = "https://github.com/p6m-archetypes/prova-p6m-standards", branch = "dev" }\n' } },
    { "floating-majors", "a Prova package on a rev",
      { ["prova.toml"] = MANIFEST .. '\n[dependencies]\np6m = { git = "https://github.com/p6m-archetypes/prova-p6m-standards", rev = "0123abc" }\n' } },
    { "floating-majors", "a Prova package by string on a branch",
      { ["prova.toml"] = MANIFEST .. '\n[dependencies]\np6m = "p6m-archetypes/prova-p6m-standards@dev"\n' } },
    { "editor-state-untracked", "no .gitignore", { [".gitignore"] = false } },
    { "editor-state-untracked", "a .gitignore that only mentions it in a comment",
      { [".gitignore"] = "# .luarc.json holds machine-local paths\n.last-failed.json\n" } },
    { "editor-state-untracked", "a .gitignore that re-includes it",
      { [".gitignore"] = GITIGNORE .. "!/.luarc.json\n" } },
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

-- R11's accepted forms, and what it leaves to others: a minor pin is a deliberate hold, a path
-- dependency is local, and third-party actions (actions/*, docker/*) are outside the rule.
prova.describe("repository standard: no-dev-docs accepts what isn't the retired branch", function()
  local accepted = {
    { "a vX-dev maintenance branch, as repository-release documents",
      { ["README.md"] = "# repo\n\n- Created from the current branch (`main` or a `vX-dev` branch)\n" } },
    { "a v1-dev branch named without backticks",
      { ["docs/release.md"] = "Cut the fix on the v1-dev branch, then release.\n" } },
    { "a word that starts with dev",
      { ["README.md"] = "# repo\n\nOpen the devcontainer branch picker, or see #devops and @devtools.\n" } },
  }
  for _, c in ipairs(accepted) do
    prova.test("no-dev-docs accepts " .. c[1], { covers = COVERS }, function(t)
      local hit = rules_hit(p6m.repo.check(repo(t, "archetype", c[2]), "archetype"))
      t:expect(hit["no-dev-docs"]):is_nil()
    end)
  end
end)

prova.describe("repository standard: floating-majors accepts what floats", function()
  local accepted = {
    { "a minor pin on a p6m action",
      { [".github/workflows/build.yaml"] = BUILD:gsub("rust%-build@v1", "rust-build@v1.4") } },
    { "a minor pin on a p6m library", { ["archetype.yaml"] = ARCHETYPE_YAML:gsub("library%.git#v1", "library.git#v1.4") } },
    { "a short-form component on a major tag, over HTTPS and over SSH",
      { ["archetype.yaml"] = ARCHETYPE_YAML .. "components:\n  org-prompts: https://github.com/p6m-archetypes/org-prompts.archetype.git#v1\n"
        .. "  manifests: 'git@github.com:p6m-archetypes/platform-application-manifests.archetype.git#v1'\n" } },
    { "prose in a block scalar that ends in a repo URL",
      { ["archetype.yaml"] = ARCHETYPE_YAML .. "notes: |\n  Prompts come from\n  see https://github.com/p6m-archetypes/org-prompts.archetype.git\n" } },
    { "a commented-out source, as grpc-services-integration has",
      { ["archetype.yaml"] = ARCHETYPE_YAML .. "components:\n#   org-prompts: git@github.com:p6m-archetypes/org-prompts.archetype.git\n" } },
    { "a p6m-archetypes link that sources nothing",
      { ["chart/Chart.yaml"] = "apiVersion: v2\nname: x\nhome: https://github.com/p6m-archetypes/x\n"
        .. "sources:\n  - https://github.com/p6m-archetypes/x/tree/main/chart\n",
        [".github/workflows/build.yaml"] = "# See https://github.com/p6m-archetypes/x/issues/3\n" .. BUILD } },
    { "a Prova package on a major tag and one on a minor",
      { ["prova.toml"] = MANIFEST .. '\n[dependencies]\np6m = { git = "https://github.com/p6m-archetypes/prova-p6m-standards", tag = "v1" }\n'
        .. 'deploy = { git = "https://github.com/p6m-archetypes/prova-p6m-deploy-loop", tag = "v2.3" }\n'
        .. 'redis = "prova-rs/prova-redis@v1"\n' } },
    { "a local path package", { ["prova.toml"] = MANIFEST .. '\n[dependencies]\np6m = { path = "." }\n' } },
    { "a third-party action on a SHA",
      { [".github/workflows/build.yaml"] = "on: push\njobs:\n  b:\n    runs-on: x\n    steps:\n"
        .. "      - uses: actions/checkout@v5\n"
        .. "      - uses: docker/setup-buildx-action@0123456789abcdef0123456789abcdef01234567\n" } },
  }
  for _, c in ipairs(accepted) do
    prova.test("floating-majors accepts " .. c[1], { covers = COVERS }, function(t)
      local hit = rules_hit(p6m.repo.check(repo(t, "archetype", c[2]), "archetype"))
      t:expect(hit["floating-majors"]):is_nil()
    end)
  end
end)

-- R12 asks git, where there is one, whether the pointer is tracked: an ignore entry added after
-- the file was committed leaves it tracked. Locally the file exists untracked after any run, and
-- that is the healthy state.
prova.describe("repository standard: editor state is ignored and untracked", function()
  prova.test("editor-state-untracked catches a tracked .luarc.json despite the ignore entry", { covers = COVERS }, function(t)
    local root = repo(t, "library", { [".luarc.json"] = '{"workspace.library":["/somewhere"]}' })
    t:expect(shell.run("git init -q && git add -f .luarc.json", { cwd = root }).code):equals(0)
    t:expect(rules_hit(p6m.repo.check(root, "library"))["editor-state-untracked"]):equals(1)
  end)

  prova.test("editor-state-untracked accepts an untracked, ignored .luarc.json", { covers = COVERS }, function(t)
    local root = repo(t, "library", { [".luarc.json"] = '{"workspace.library":["/somewhere"]}' })
    t:expect(shell.run("git init -q && git add .", { cwd = root }).code):equals(0)
    t:expect(#p6m.repo.check(root, "library")):equals(0)
  end)

  prova.test("editor-state-untracked accepts the unanchored spelling", { covers = COVERS }, function(t)
    local root = repo(t, "action", { [".gitignore"] = ".luarc.json\n" })
    t:expect(#p6m.repo.check(root, "action")):equals(0)
  end)

  prova.test("editor-state-untracked says so when git can't answer", { covers = COVERS }, function(t)
    -- A broken checkout must not read as an untracked file.
    local root = repo(t, "library", { [".git"] = "not a gitdir\n" })
    t:expect(rules_hit(p6m.repo.check(root, "library"))["editor-state-untracked"]):equals(1)
  end)
end)

-- The render half: an archetype that renders Prova files renders the ignore entry with them.
local RENDER_COVERS = "docs/standards.md#render-ignores-editor-state"

local function render(t, files)
  local root = t:tempdir("render")
  for rel, body in pairs(files) do fs.write(root .. "/" .. rel, body) end
  return root
end

prova.describe("render: Prova files come with their ignore entry", function()
  prova.test("a render with .prova/ and the entry passes", { covers = RENDER_COVERS }, function(t)
    local root = render(t, { [".prova/prova.toml"] = "[run]\n", [".gitignore"] = "/target\n/.luarc.json\n" })
    t:expect(#p6m.repo.render_findings(root)):equals(0)
  end)

  prova.test("a render with .prova/ and no .gitignore fails", { covers = RENDER_COVERS }, function(t)
    local root = render(t, { [".prova/prova.toml"] = "[run]\n" })
    t:expect(#p6m.repo.render_findings(root)):equals(1)
  end)

  prova.test("a render with .prova/ whose .gitignore lacks the entry fails", { covers = RENDER_COVERS }, function(t)
    -- `.prova/var/` self-ignores, so listing it is no substitute.
    local root = render(t, { [".prova/prova.toml"] = "[run]\n", [".gitignore"] = "/target\n.prova/var/\n" })
    local findings = p6m.repo.render_findings(root)
    t:expect(#findings):equals(1)
    t:expect(findings[1]):contains("/.luarc.json")
  end)

  prova.test("a render with a root prova.toml is held to it too", { covers = RENDER_COVERS }, function(t)
    local root = render(t, { ["prova.toml"] = "[run]\n", [".gitignore"] = "/target\n" })
    t:expect(#p6m.repo.render_findings(root)):equals(1)
  end)

  prova.test("a render that ships a .luarc.json fails", { covers = RENDER_COVERS }, function(t)
    local root = render(t, { [".prova/prova.toml"] = "[run]\n", [".gitignore"] = "/.luarc.json\n", [".luarc.json"] = "{}" })
    t:expect(#p6m.repo.render_findings(root)):equals(1)
  end)

  prova.test("a render with no Prova files owes nothing", { covers = RENDER_COVERS }, function(t)
    local root = render(t, { ["Cargo.toml"] = "[package]\n", [".gitignore"] = "/target\n" })
    t:expect(#p6m.repo.render_findings(root)):equals(0)
  end)
end)

-- The helper an archetype calls on its render fixture: a string path or a rendered tree.
local good_render = prova.fixture("hygiene:good-render", function(ctx)
  local root = ctx:tempdir("good-render")
  fs.write(root .. "/app/.prova/prova.toml", "[run]\n")
  fs.write(root .. "/app/.gitignore", "/.luarc.json\n")
  return root
end)

prova.group("render: the helper archetypes call", function(g)
  p6m.standards.render_ignores_editor_state(g, good_render, { project_dir = "app", covers = RENDER_COVERS })
end)

prova.describe("repository standard: what the hygiene rules don't read", function()
  prova.test("vendored and generated trees are not the repo's docs or workflows", { covers = COVERS }, function(t)
    local root = repo(t, "library", {
      ["node_modules/pkg/README.md"] = "Lives on the `dev` branch.\n",
      ["target/doc/x.yaml"] = "uses: p6m-actions/rust-build@main\n",
      [".prova/var/notes.md"] = "see #dev\n",
    })
    t:expect(#p6m.repo.check(root, "library")):equals(0)
  end)
end)
