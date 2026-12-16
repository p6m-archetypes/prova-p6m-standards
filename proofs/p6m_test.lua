-- Self-test for the hermetic core: the identity oracle and the per-transport API surfaces.
-- Always two name shapes — single-word ("Customer") and multi-word ("User Details") — because
-- casing bugs only show on the second. Hermetic: no docker, no renders; this is the bar the
-- oracle itself must always clear before any archetype is held to it.
--
-- S1 (YP6M-3424): the oracle TAKES `project` and `entity` and derives neither from the other.
-- p6m-identity-library owns the rule that defaults an entity off a project name, and holds it in
-- its own suite; re-deriving it here would be the second implementation that drifts. So every
-- identity below passes both names explicitly — which is exactly what a suite must do.
local p6m = require("p6m")

prova.describe("identity: single-word (customer-service)", function()
	local id = p6m.identity{ project = "customer-service", entity = "customer" }

	prova.test("cases both names, and keeps them separate", {
		covers = "docs/standards.md#simplified-identity",
	}, function(t)
		t:expect(id.project_name):equals("customer-service")
		t:expect(id.project_snake):equals("customer_service")
		t:expect(id.ProjectName):equals("CustomerService")
		t:expect(id.projectName):equals("customerService")
		t:expect(id.entity_name):equals("customer")
		t:expect(id.entity_snake):equals("customer")
		t:expect(id.EntityName):equals("Customer")
		t:expect(id.entityName):equals("customer")
	end)
end)

prova.describe("identity: multi-word (user-details-service)", function()
	local id = p6m.identity{ project = "user-details-service", entity = "user-details",
		solution = "acme-platform" }

	prova.test("cases both names, and keeps them separate", {
		covers = "docs/standards.md#simplified-identity",
	}, function(t)
		t:expect(id.project_name):equals("user-details-service")
		t:expect(id.project_snake):equals("user_details_service")
		t:expect(id.ProjectName):equals("UserDetailsService")
		t:expect(id.entity_name):equals("user-details")
		t:expect(id.entity_snake):equals("user_details")
		t:expect(id.EntityName):equals("UserDetails")
		t:expect(id.entityName):equals("userDetails")
		t:expect(id.solution):equals("acme-platform")
	end)

	prova.test("tolerates every input shape", function(t)
		for _, shape in ipairs({ "User Details", "user-details", "user_details", "UserDetails" }) do
			t:expect(p6m.identity{ project = "x", entity = shape }.EntityName, shape)
				:equals("UserDetails")
		end
	end)

	prova.test("an omitted entity means the shape has none — never a guessed strip", {
		covers = "docs/standards.md#simplified-identity",
		proves = "the derivation lives in p6m-identity-library and nowhere else; an oracle that "
			.. "quietly re-implemented it would disagree with the library the day the vocabulary moved",
	}, function(t)
		local bare = p6m.identity{ project = "billing-service" }
		t:expect(bare.EntityName, "no strip is attempted"):equals("BillingService")
	end)

	prova.test("the retired prefix/suffix vocabulary is refused, with the migration in the message", {
		covers = "docs/standards.md#simplified-identity",
		proves = "a silent nil would surface as an empty class name three layers downstream; the "
			.. "assert names the replacement instead",
	}, function(t)
		local ok, err = pcall(p6m.identity, { prefix = "User Details", suffix = "Service" })
		t:expect(ok, "prefix/suffix is rejected"):is_false()
		t:expect(tostring(err), "the error names the new shape"):contains("project =")
	end)

	prova.test("the retiring aliases still answer, so unconverted suites stay green", {
		proves = "21 hand-rolled suites read the old names; they are aliases of one derivation, not "
			.. "a second one, and they go with the last suite that reads them",
	}, function(t)
		t:expect(id.PrefixName):equals(id.EntityName)
		t:expect(id.prefixName):equals(id.entityName)
		t:expect(id.prefix_kebab):equals(id.entity_name)
		t:expect(id.prefix_name):equals(id.entity_snake)
		t:expect(id.PascalFull):equals(id.ProjectName)
		t:expect(id.snake_full):equals(id.project_snake)
		t:expect(id.org_solution):equals(id.solution)
	end)
end)

prova.describe("api surfaces (User Details)", function()
	local id = p6m.identity{ project = "user-details-service", entity = "user-details" }

	prova.test("grpc: flat package, service-named service, entity-named CRUD rpcs", function(t)
		local g = p6m.api.grpc_surface(id)
		t:expect(g.package):equals("user_details_service")
		t:expect(g.service):equals("UserDetailsService")
		t:expect(g.full_service):equals("user_details_service.UserDetailsService")
		t:expect(g.rpcs):has_length(5)
		t:expect(g.rpcs[1]):equals("CreateUserDetails")
		t:expect(g.rpcs[3]):equals("ListUserDetailss") -- naive plural, by design (see standards.md)
		t:expect(g.rpcs[5]):equals("DeleteUserDetails")
	end)

	prova.test("rest: versioned, name-derived, five routes", function(t)
		local r = p6m.api.rest_surface(id)
		t:expect(r.base):equals("/api/v1/user-detailss")
		t:expect(r.routes):has_length(5)
		t:expect(r.routes[1].method):equals("POST")
		t:expect(r.routes[1].status):equals(201)
		t:expect(r.routes[5].method):equals("DELETE")
		t:expect(r.routes[5].status):equals(204)
	end)

	prova.test("graphql: entity-named type, prefix-free queries, camel fields", function(t)
		local q = p6m.api.graphql_surface(id)
		t:expect(q.type_name):equals("UserDetails")
		t:expect(q.queries[1]):equals("userDetails")
		t:expect(q.queries[2]):equals("userDetailss")
		t:expect(q.mutations[1]):equals("createUserDetails")
		t:expect(q.entity_fields[2]):equals("displayName")
	end)
end)

prova.describe("s10 ci parity", function()
	prova.test("pnpm stack mirrors js-pnpm-setup + js-pnpm-build", function(t)
		local df = p6m.ci.dockerfile(p6m.ci.stacks.pnpm)
		t:expect(df):matches("^FROM %-%-platform=linux/amd64 node:22\n")
		t:expect(df, "context lands before any command runs"):matches("WORKDIR /ci\nCOPY %. %.\n")
		t:expect(df):matches("RUN npm install %-g pnpm\n")
		t:expect(df):matches("RUN pnpm install\n")
		-- Conditional steps keep the action's own guard verbatim — parity means skipping
		-- exactly where CI would skip, failing exactly where CI would fail.
		for _, script in ipairs({ "lint", "test", "build" }) do
			t:expect(df, script .. " guarded as the action guards it")
				:matches([[RUN if grep %-q '"]] .. script .. [[":' package%.json; then pnpm ]] .. script)
		end
	end)

	prova.test("dotnet stack mirrors dotnet-setup + dotnet-build", function(t)
		local df = p6m.ci.dockerfile(p6m.ci.stacks.dotnet)
		t:expect(df):matches("^FROM %-%-platform=linux/amd64 mcr%.microsoft%.com/dotnet/sdk:9%.0\n")
		t:expect(df, "restore, then build without re-restore, then test without re-build")
			:matches("RUN dotnet restore.*RUN dotnet build.*%-%-no%-restore.*RUN dotnet test.*%-%-no%-build")
	end)

	prova.test("a caller's toolchain override lands in FROM", function(t)
		local df = p6m.ci.dockerfile(p6m.ci.stacks.pnpm, { image = "node:24" })
		t:expect(df):matches("^FROM %-%-platform=linux/amd64 node:24\n")
	end)

	prova.test("every stack pins linux/amd64 — the proof builds the arch CI runs", function(t)
		for name, stack in pairs(p6m.ci.stacks) do
			t:expect(p6m.ci.dockerfile(stack), name .. " pins amd64")
				:matches("^FROM %-%-platform=linux/amd64 ")
		end
	end)

	prova.test("python stack mirrors python-uv-setup + python-uv-build", function(t)
		local df = p6m.ci.dockerfile(p6m.ci.stacks.python)
		t:expect(df):matches("^FROM %-%-platform=linux/amd64 ghcr%.io/astral%-sh/uv:python3%.12%-bookworm\n")
		t:expect(df, "sync, guarded ruff, guarded pytest, then build — the action's own order")
			:matches("RUN uv sync\n.*ruff.*pytest.*RUN uv build\n")
		t:expect(df, "pytest gate keeps BOTH action conditions (config section OR test files)")
			:matches([[grep %-q '\%[tool\%.pytest\%]' pyproject%.toml || find]])
	end)

	prova.test("java stack mirrors the rendered build.yaml's maven verify override", function(t)
		local df = p6m.ci.dockerfile(p6m.ci.stacks.java)
		t:expect(df):matches("^FROM %-%-platform=linux/amd64 maven:3%-eclipse%-temurin%-21\n")
		t:expect(df):matches("RUN mvn verify %-%-no%-transfer%-progress\n")
	end)

	prova.test("golang stack generates guarded gRPC + GraphQL code around tidy, then builds", function(t)
		local go = p6m.ci.dockerfile(p6m.ci.stacks.golang)
		t:expect(go):matches("^FROM %-%-platform=linux/amd64 golang:1%.23\n")
		t:expect(go, "protoc codegen guarded on proto/ and pinned to the Dockerfile's plugin versions")
			:matches("RUN if %[ %-d proto %]; then.*protoc%-gen%-go@v1%.36%.5.*protoc%-gen%-go%-grpc@v1%.5%.1.*; fi\n")
		t:expect(go, "protoc before tidy (standalone, and tidy must see gen/); gqlgen after (a Go tool)")
			:matches("; fi\nRUN go mod tidy\nRUN if %[ %-f gqlgen%.yml %]; then go run github%.com/99designs/gqlgen generate")
		t:expect(go, "gofmt and vet gate before the build — golang-build's defaults since 2026-07-27")
			:matches("RUN go vet %./%.%.%.\nRUN go build %./%.%.%.\nRUN go test %./%.%.%.\n")
	end)

	prova.test("golang's gofmt gate fails on output, not on exit status", {
		proves = "`gofmt -l` prints misformatted files and still exits 0, so a bare `gofmt -l .` as a"
			.. " RUN layer always passes and proves nothing — the guard is the whole assertion",
	}, function(t)
		local go = p6m.ci.dockerfile(p6m.ci.stacks.golang)
		t:expect(go):matches('RUN if %[ %-n "%$%(gofmt %-l %.%)" %]; then.*exit 1; fi\n')
		t:expect(go, "and never as a bare command"):never():matches("RUN gofmt %-l %.\n")
	end)

	prova.test("rust stack mirrors rust-setup + rust-build defaults, protoc first", function(t)
		local rust = p6m.ci.dockerfile(p6m.ci.stacks.rust)
		t:expect(rust):matches("^FROM %-%-platform=linux/amd64 rust:1\n")
		t:expect(rust, "runner-parity setup first: fmt/clippy components, then protoc")
			:matches("RUN rustup component add rustfmt clippy\nRUN apt%-get update && apt%-get install %-y protobuf%-compiler\nRUN cargo fmt")
		t:expect(rust, "format-check, lint, test, build — rust-build@v1's default order")
			:matches("RUN cargo fmt %-%- %-%-check\nRUN cargo clippy %-%- %-D warnings\nRUN cargo test\nRUN cargo build\n")
	end)

	prova.test("an action ref's existence is judged by the host, both ways", {
		covers = "docs/standards.md#rendered-actions-resolve",
		proves = "the judgment must be able to say NO: promote.yaml shipped fleet-wide against"
			.. " p6m-actions/release-promote-to-environment@v1 while that repo had zero tags"
			.. " (2026-09-03), and a check that cannot refute a ref would have stayed green through"
			.. " it. The very ref that was missing is the positive case now — it exists because the"
			.. " incident forced its release",
	}, function(t)
		if not p6m.ci.actions_host_reachable() then
			t:skip("github.com is unreachable from this environment")
		end
		t:expect(p6m.ci.action_ref_resolves("p6m-actions/release-promote-to-environment", "v1"),
			"the once-missing tag resolves today"):is_true()
		t:expect(p6m.ci.action_ref_resolves("p6m-actions/release-promote-to-environment", "v999"),
			"a tag that does not exist is refused"):is_false()
		t:expect(p6m.ci.action_ref_resolves("p6m-actions/this-repo-does-not-exist", "v1"),
			"a repo that does not exist is refused"):is_false()
	end)
end)

prova.describe("env contract", function()
	local id = p6m.identity{ project = "customer-service", entity = "customer" }

	prova.test("names the platform-injected vars per transport", function(t)
		local grpc = p6m.env_contract(id, "grpc", { GRPC_PORT = "50051", MANAGEMENT_PORT = "8081" })
		t:expect(grpc.GRPC_PORT):equals("50051")
		t:expect(grpc.SERVER_PORT):is_nil()
		t:expect(grpc.LOGGING_STRUCTURED):equals("true")
		t:expect(grpc.OTEL_SERVICE_NAME):equals("customer-service")

		local rest = p6m.env_contract(id, "rest", { SERVER_PORT = "8080" })
		t:expect(rest.SERVER_PORT):equals("8080")
		t:expect(rest.GRPC_PORT):is_nil()
	end)
end)

-- ── E1–E3: the overlay oracle ───────────────────────────────────────────────────────────────────
-- Hermetic, like the identity oracle above: pure functions of the tactical answer key. The suites
-- that consume these (p6m.empty.standards.*) are proven where they are used — in the six
-- *-service-empty-archetype repos, against real renders.

prova.describe("overlay spec: multi-word application (Example Service)", function()
	local s = p6m.empty.spec{
		language = "rust",
		application = "Example Service",
		solution = "Acme Platform",
		registry = "ghcr.io/acme",
		persistence = "PostgreSQL",
		extras = { "Tiltfile" },
	}

	prova.test("derives every deployment name from the one application answer", function(t)
		t:expect(s.application):equals("example-service")
		t:expect(s.application_snake):equals("example_service")
		t:expect(s.ApplicationName):equals("ExampleService")
		t:expect(s.solution):equals("acme-platform")
		t:expect(s.image_repository):equals("ghcr.io/acme/acme-platform/example-service")
		t:expect(s.image):equals("ghcr.io/acme/acme-platform/example-service:latest")
	end)

	prova.test("namespaces every environment {solution}-{application}-{env}", function(t)
		t:expect(p6m.empty.namespace(s, "dev")):equals("acme-platform-example-service-dev")
		t:expect(p6m.empty.namespace(s, "stg")):equals("acme-platform-example-service-stg")
		t:expect(p6m.empty.namespace(s, "prd")):equals("acme-platform-example-service-prd")
	end)

	prova.test("tolerates every input shape for the application name", function(t)
		for _, shape in ipairs({ "Example Service", "example-service", "example_service", "ExampleService" }) do
			local v = p6m.empty.spec{ language = "rust", application = shape, solution = "acme", registry = "r" }
			t:expect(v.application, shape):equals("example-service")
		end
	end)

	prova.test("E2: the required answer key is exactly the three facts with no sane default", function(t)
		local keys = {}
		for k in pairs(s.required_answers) do
			keys[#keys + 1] = k
		end
		table.sort(keys)
		-- `solution_name` since YP6M-3424: the slug is asked for by its own name across every shape,
		-- where it used to arrive as `org_solution_name` — a name for a decomposition the fleet no
		-- longer has. The archetypes still SET the old key as a transitional alias for the manifests
		-- library and their Tiltfiles; nothing ASKS for it.
		t:expect(table.concat(keys, ",")):equals("image_registry,project_name,solution_name")
	end)

	prova.test("E2: the answer key names no identity opinion", function(t)
		-- `solution_name` is NOT on this list any more: it names the solution slug now, which is a
		-- deployment fact the namespace is built from, not the identity opinion it used to be as half
		-- of an org x solution split.
		for _, forbidden in ipairs({
			"author_name", "author_email", "org_name", "org_solution_name",
			"prefix_name", "suffix_name", "entity_name", "debug_port",
		}) do
			t:expect(s.answers[forbidden], forbidden .. " must not be asked"):is_nil()
		end
	end)

	prova.test("E3: the allowlist is the platform layer plus the declared extras", function(t)
		t:expect(#s.allowed):equals(#p6m.empty.PLATFORM_LAYER + 1)
		local has_tiltfile = false
		for _, f in ipairs(s.allowed) do
			if f == "Tiltfile" then
				has_tiltfile = true
			end
		end
		t:expect(has_tiltfile, "declared extras are allowed"):is_true()
	end)

	prova.test("E3: the platform layer is dotfiles at the root, nothing else", function(t)
		for _, f in ipairs(p6m.empty.PLATFORM_LAYER) do
			if not f:find("/") then
				t:expect(f:sub(1, 1) == ".", f .. " at the repo root"):is_true()
			end
		end
	end)
end)

prova.describe("overlay spec: the transport decides the env contract", function()
	local function spec(protocol)
		return p6m.empty.spec{
			language = "golang", application = "billing", solution = "acme",
			registry = "r", protocol = protocol,
		}
	end

	prova.test("REST binds SERVER_PORT on 8080/8081 over http", function(t)
		local s = spec("REST")
		t:expect(s.port_env_key):equals("SERVER_PORT")
		t:expect(s.port_protocol):equals("http")
		t:expect(s.service_port):equals(8080)
		t:expect(s.management_port):equals(8081)
	end)

	prova.test("GraphQL is an HTTP transport — same contract as REST", function(t)
		local s = spec("GraphQL")
		t:expect(s.port_env_key):equals("SERVER_PORT")
		t:expect(s.port_protocol):equals("http")
	end)

	prova.test("gRPC binds GRPC_PORT on 50051/50052 over grpc", function(t)
		local s = spec("gRPC")
		t:expect(s.port_env_key):equals("GRPC_PORT")
		t:expect(s.port_protocol):equals("grpc")
		t:expect(s.service_port):equals(50051)
		t:expect(s.management_port):equals(50052)
	end)
end)

prova.describe("overlay spec: resourceRequirements", function()
	local function reqs(o)
		o.language, o.application, o.solution, o.registry = "java", "billing", "acme", "r"
		return p6m.empty.resource_requirements(p6m.empty.spec(o))
	end

	prova.test("a hollow overlay declares none", function(t)
		t:expect(#reqs{}):equals(0)
	end)

	prova.test("each selection maps to its platform resource type", function(t)
		t:expect(reqs{ persistence = "PostgreSQL" }[1].resourceType):equals("postgresql")
		t:expect(reqs{ persistence = "MySQL" }[1].resourceType):equals("mysql")
		t:expect(reqs{ cache = "Redis" }[1].resourceType):equals("redis")
		t:expect(reqs{ messaging = "Kafka" }[1].resourceType):equals("kafka")
		t:expect(reqs{ messaging = "Pulsar" }[1].resourceType):equals("pulsar-topic")
	end)

	prova.test("messaging is Shared and carries the chosen access", function(t)
		local m = reqs{ messaging = "Kafka", messaging_access = "consume" }[1]
		t:expect(m.resourceName):equals("messaging")
		t:expect(m.scope):equals("Shared")
		t:expect(m.access):equals("consume")
	end)

	prova.test("all three selections come in manifest order: db, cache, messaging", function(t)
		local r = reqs{ persistence = "PostgreSQL", cache = "Redis", messaging = "Pulsar" }
		t:expect(#r):equals(3)
		t:expect(r[1].resourceName):equals("db")
		t:expect(r[2].resourceName):equals("cache")
		t:expect(r[3].resourceName):equals("messaging")
	end)
end)

-- ── S4: the JSON-line judgment itself ───────────────────────────────────────────────────────────
-- This exists because the original spelling (`prova.parse.json`) does not exist on ANY engine and
-- was called through `pcall`, which swallowed the nil and answered "not JSON" for every line ever
-- inspected. That is the worst shape a bug can take here: it broke S4 in both directions at once —
-- "logs are structured JSON lines" could never pass, and "the flag is read" passed vacuously — and
-- both looked like verdicts about the SERVICE rather than about the oracle. A live suite could not
-- tell the difference; only a hermetic proof of the judgment can.

prova.describe("S4: the JSON-line judgment", function()
	prova.test("recognizes a real structured log line", function(t)
		t:expect(p6m.is_json_object('{"time":"2026-07-27T21:19:20Z","level":"INFO","msg":"started"}'))
			:is_true()
	end)

	prova.test("rejects human-readable output", function(t)
		for _, line in ipairs({
			"2026-07-27T21:19:20.557Z INFO service server starting port=18080",
			"INFO  [main] com.example.Service - started",
			"",
			"not json at all",
		}) do
			t:expect(p6m.is_json_object(line), "plain: " .. line):is_false()
		end
	end)

	prova.test("rejects JSON that is not an object", {
		proves = "a bare scalar or array is valid JSON but not a log RECORD, and counting it would"
			.. " let a service emitting stray numbers look structured",
	}, function(t)
		for _, line in ipairs({ "42", '"a string"' }) do
			t:expect(p6m.is_json_object(line), "scalar: " .. line):is_false()
		end
	end)

	prova.test("the judgment is a real function, not a nil reached through pcall", {
		proves = "the original bug: pcall(prova.parse.json, line) is indistinguishable from"
			.. " 'this line is not JSON' when the function does not exist",
	}, function(t)
		t:expect(type(p6m.is_json_object)):equals("function")
		t:expect(type(json.decode), "the decoder it delegates to"):equals("function")
	end)
end)

-- ── The service shapes: one spec answers the render AND states the expectation ───────────────────
--
-- Hermetic, like the identity oracle above. The point of `p6m.spec` is structural: a suite that
-- builds its identity, its render answers and its SQL oracle from ONE object cannot answer the
-- archetype one thing and assert another. These proofs hold that they really do come from one
-- input — which is the property that would have caught the four-way persistence-table drift.

prova.describe("service spec: full shape", function()
	local s = p6m.spec{
		language = "java", shape = "full", transport = "rest",
		project = "user-details-service", entity = "user-details",
		solution = "acme-platform", persistence = "PostgreSQL",
	}

	prova.test("the identity and the render answers are the same two names", {
		covers = "docs/standards.md#prompt-surface-conformance",
		proves = "the drift this shape harness exists to kill: 21 suites rendered with one answer "
			.. "key and asserted against a separately-built identity, and nothing held them equal",
	}, function(t)
		t:expect(s.answers.project_name):equals(s.id.project_name)
		t:expect(s.answers.entity_name):equals(s.id.entity_name)
		t:expect(s.answers.solution_name):equals(s.id.solution)
	end)

	prova.test("the persistence table is name-derived, stated once", {
		covers = "docs/standards.md#prompt-surface-conformance",
		proves = "S2 says the entity is name-derived; a suite hardcoding `items` cannot fail when "
			.. "the rendered service hardcodes `items` too, so the drift survived where it was checked",
	}, function(t)
		t:expect(s.table_name):equals("user_detailss")
		t:expect(s.display_name_column):equals("display_name")
	end)

	prova.test("dotnet stores in its own idiom, and only dotnet", {
		covers = "docs/standards.md#prompt-surface-conformance",
		proves = "idiomatic inside, identical at the boundary: EF Core names storage after the CLR "
			.. "properties. Stated once here so a seventh language cannot invent a third convention",
	}, function(t)
		local net = p6m.spec{ language = "dotnet", shape = "full", transport = "grpc",
			project = "user-details-service", entity = "user-details", solution = "acme" }
		t:expect(net.table_name):equals("UserDetailss")
		t:expect(net.display_name_column):equals("DisplayName")
		-- and the API surface is untouched by it
		t:expect(p6m.api.rest_surface(net.id).base):equals("/api/v1/user-detailss")
	end)

	prova.test("the declared key carries the identity facts with no sane default", {
		covers = "docs/standards.md#prompt-surface-conformance",
	}, function(t)
		t:expect(s.required_answers.project_name):equals("user-details-service")
		t:expect(s.required_answers.entity_name):equals("user-details")
		t:expect(s.required_answers.solution_name):equals("acme-platform")
		-- Not an identity fact, but still REQUIRED: nothing in the composition defaults a registry
		-- hostname, so a defaults=false render demands it. Discovered by running the E2 check against
		-- java-rest for the first time — the bar corrected the spec, not the other way round.
		t:expect(s.required_answers.image_registry):equals("ghcr.io/acme")
	end)

	prova.test("language answers join the key, and are required unless declared otherwise", function(t)
		local j = p6m.spec{
			language = "java", shape = "full", transport = "grpc",
			project = "billing-service", entity = "billing", solution = "acme",
			answers = { group_id = "acme.platform", artifactory_host = "acme.jfrog.io" },
		}
		t:expect(j.answers.group_id):equals("acme.platform")
		t:expect(j.required_answers.artifactory_host):equals("acme.jfrog.io")

		local g = p6m.spec{
			language = "golang", shape = "full", transport = "rest",
			project = "billing-service", solution = "acme",
			answers = { module_path = "github.com/acme/billing-service" },
			required = {},
		}
		t:expect(g.required_answers.module_path, "declared not-required"):is_nil()
		t:expect(g.answers.module_path):equals("github.com/acme/billing-service")
	end)
end)

prova.describe("service spec: basic shape", function()
	local s = p6m.spec{
		language = "rust", shape = "basic",
		project = "billing-service", solution = "acme-platform",
	}

	prova.test("a shape with no domain has no entity, and says so", {
		covers = "docs/standards.md#prompt-surface-conformance",
		proves = "S1: an omitted entity means this shape has none, never a guessed strip — a basic "
			.. "archetype generates no CRUD, so an entity answer would be a prompt nothing reads",
	}, function(t)
		t:expect(s.table_name, "no persistence oracle"):is_nil()
		t:expect(s.answers.entity_name, "no entity answer"):is_nil()
		t:expect(s.required_answers.entity_name):is_nil()
		t:expect(s.id.EntityName, "the oracle cases the project, not a guess"):equals("BillingService")
	end)

	prova.test("a full shape must name its transport; a basic one must not need to", function(t)
		local ok = pcall(p6m.spec, {
			language = "java", shape = "full", project = "billing-service", solution = "acme",
		})
		t:expect(ok, "full without a transport is rejected"):is_false()
		t:expect(s.transport, "basic has none"):is_nil()
	end)
end)

prova.describe("the declared prompt vocabulary", function()
	prova.test("the retired identity libraries are named, with the reason", {
		covers = "docs/standards.md#prompt-surface-conformance",
		proves = "a failure that says `author is not in the list` teaches nothing; one that says "
			.. "author reached four files fleet-wide tells the reader what to do instead",
	}, function(t)
		for _, name in ipairs({ "author", "org", "project" }) do
			t:expect(p6m.RETIRED_PROMPT_LIBRARIES[name], name):never():is_nil()
		end
	end)

	prova.test("p6m-identity is in the vocabulary and the retired three are not", {
		covers = "docs/standards.md#prompt-surface-conformance",
	}, function(t)
		local declared = {}
		for _, n in ipairs(p6m.PROMPT_LIBRARIES) do declared[n] = true end
		t:expect(declared["p6m-identity"], "the identity surface"):is_true()
		t:expect_all(function()
			for _, n in ipairs({ "author", "org", "project" }) do
				t:expect(declared[n], "retired: " .. n):never():is_true()
			end
		end)
	end)
end)

-- ── S1c: the layout vocabulary ───────────────────────────────────────────────────────────────────
--
-- Hermetic, like the identity oracle: the vocabulary is data, and these hold its shape. Whether a
-- given archetype conforms is asserted in that archetype's own suite via
-- `p6m.standards.layout(g, shape)` — one statement per archetype, one vocabulary here.

prova.describe("layout vocabulary", function()
	prova.test("every required page exists in the vocabulary it is required from", {
		covers = "docs/standards.md#layout-vocabulary",
		proves = "a shape cannot be required to declare a page the vocabulary does not define — "
			.. "that would be an unsatisfiable bar, green nowhere and explicable nowhere",
	}, function(t)
		t:expect_all(function()
			for shape, keys in pairs(p6m.LAYOUT.required) do
				for _, key in ipairs(keys) do
					local page = p6m.LAYOUT.pages[key]
					t:expect(page ~= nil, shape .. " requires page `" .. key .. "`"):never():is_nil()
					if page then
						t:expect(page.shapes[shape], "page `" .. key .. "` admits the " .. shape
							.. " shape it is required from"):is_true()
					end
				end
			end
		end)
	end)

	prova.test("section keys are unique across pages", {
		covers = "docs/standards.md#layout-vocabulary",
		proves = "a wizard routes on the section key alone; the same key under two pages would make "
			.. "that route ambiguous",
	}, function(t)
		local owner = {}
		t:expect_all(function()
			for page, spec in pairs(p6m.LAYOUT.pages) do
				for _, sec in ipairs(spec.sections) do
					t:expect(owner[sec], "section `" .. sec .. "` is claimed by `"
						.. tostring(owner[sec]) .. "` and `" .. page .. "`"):is_nil()
					owner[sec] = page
				end
			end
		end)
	end)

	prova.test("the shapes are exactly the three the fleet has", {
		covers = "docs/standards.md#layout-vocabulary",
	}, function(t)
		local shapes = {}
		for shape in pairs(p6m.LAYOUT.required) do shapes[#shapes + 1] = shape end
		table.sort(shapes)
		t:expect(table.concat(shapes, ",")):equals("basic,full,overlay")
	end)

	prova.test("the SCM hand-off switch is named, and the name does not drift", {
		covers = "docs/standards.md#scm-handoff",
		proves = "S1d: the switch is a contract Ybor Studio passes from its own codebase. Renaming "
			.. "it here would keep all thirty archetype suites green and silently stop removing "
			.. "the page for the one caller the switch exists for",
	}, function(t)
		t:expect(p6m.SCM_SWITCH, "the fleet's SCM switch"):equals("no-scm")
	end)
end)

-- E8 (YP6M-4395): an overlay's container build must not reach into paths the application's own
-- build never promised to write. These hold the pure helper the E8 static bar uses, and the
-- fixture catalog its build-and-boot bar renders over — hermetic, no docker.
prova.describe("E8: the container build copies only what the build produced", function()
	prova.test("flags a runtime stage that copies out of the builder's /usr/local", {
		covers = "docs/standards.md#overlay-container-build",
	}, function(t)
		local df = table.concat({
			"FROM python:3.12-slim AS builder",
			"RUN uv pip install --system --no-cache .",
			"FROM python:3.12-slim",
			"COPY --from=builder /usr/local/lib/python3.12 /usr/local/lib/python3.12",
			"COPY --from=builder --chown=app:app /usr/local/bin/billing /usr/local/bin/billing",
		}, "\n")
		local hits = p6m.copies_from_usr_local(df)
		t:expect(#hits, "both offending COPY lines"):equals(2)
		t:expect(hits[1]):contains("/usr/local/lib/python3.12")
		t:expect(hits[2]):contains("--chown=app:app /usr/local/bin/billing")
	end)

	prova.test("does not flag a copy INTO /usr/local, or one from a published image", {
		covers = "docs/standards.md#overlay-container-build",
		proves = "the bar is about where the BUILD put its output, not where the runtime stage puts"
			.. " it: installing a staged binary onto PATH, or taking a tool from its own image, is fine",
	}, function(t)
		local df = table.concat({
			"FROM rust:1.89-bookworm AS builder",
			"COPY --from=ghcr.io/astral-sh/uv:0.8 /uv /usr/local/bin/uv",
			"FROM debian:bookworm-slim",
			"COPY --from=builder /out/billing /usr/local/bin/billing",
		}, "\n")
		t:expect(#p6m.copies_from_usr_local(df)):equals(0)
	end)

	prova.test("every overlay language has a default-shaped and a divergent fixture", {
		covers = "docs/standards.md#overlay-container-build",
		proves = "AC: a service whose layout differs from the archetype's must build and start —"
			.. " a catalog with only the default shape would let the /usr/local bug pass again",
	}, function(t)
		local languages = {}
		for lang in pairs(p6m.empty.FIXTURES) do languages[#languages + 1] = lang end
		table.sort(languages)
		t:expect(#languages >= 1, "the catalog holds at least one language"):is_true()
		t:expect_all(function()
			-- the overlays that have adopted E8 so far: dropping one from the catalog is a regression
			for _, lang in ipairs({ "python", "rust" }) do
				t:expect(p6m.empty.FIXTURES[lang], lang .. " is in the catalog"):never():is_nil()
			end
			for _, lang in ipairs(languages) do
				local fixtures = p6m.empty.fixtures(lang)
				local default, divergent = 0, 0
				for _, f in ipairs(fixtures) do
					t:expect(fs.exists(f.dir), lang .. "/" .. f.name .. " fixture dir"):is_true()
					if f.divergent then divergent = divergent + 1 else default = default + 1 end
				end
				t:expect(default, lang .. " default-shaped fixtures"):equals(1)
				t:expect(divergent >= 1, lang .. " has a divergent fixture"):is_true()
			end
		end)
	end)

	-- container_build only REGISTERS tests; a recording group lets these see what it registered
	-- and run a registered body directly, without docker or a render.
	local function recording_group()
		local g = { tests = {} }
		function g:test(name, meta, fn)
			if fn == nil then meta, fn = nil, meta end
			self.tests[#self.tests + 1] = { name = name, meta = meta, fn = fn }
		end
		function g:find(pattern)
			for _, test in ipairs(self.tests) do
				if test.name:find(pattern, 1, true) then return test end
			end
		end
		return g
	end

	local function overlay_spec(language)
		return { language = language, label = language .. "-empty", port_env_key = "PORT",
			service_port = 8080, management_port = 8081, answers = {} }
	end

	-- A repo root whose prova.toml and acceptance workflow are the given texts.
	local function ci_root(t, manifest, workflow)
		local root = t:tempdir("e8-ci-root")
		fs.write(root .. "/prova.toml", manifest)
		fs.write(root .. "/.github/workflows/acceptance.yaml", workflow)
		return root
	end

	local WORKFLOW_CI = table.concat({
		"jobs:",
		"  acceptance:",
		"    runs-on: ubuntu-latest",
		"    steps:",
		"      - uses: actions/checkout@v4",
		"      - uses: prova-rs/run-action@v1",
		"        with:",
		"          profile: ci",
	}, "\n")

	prova.test("an overlay language with no fixtures gets a failing E8 test, not a quiet half", {
		covers = "docs/standards.md#overlay-container-build",
		proves = "an overlay that calls container_build before its language has fixtures would"
			.. " otherwise register no boot tests and skip the wrong-artifact test, and still look"
			.. " adopted on the two static checks alone",
	}, function(t)
		local g = recording_group()
		p6m.empty.standards.container_build(g, nil, overlay_spec("cobol"))
		local gap = g:find("E8 has fixtures for cobol")
		t:expect(gap, "a test naming the missing fixtures"):never():is_nil()
		local ok, err = pcall(gap.fn, nil)
		t:expect(ok, "the gap test fails"):is_false()
		t:expect(tostring(err), "…and says where fixtures go"):contains("fixtures/overlay/cobol/")
		t:expect(g:find("the image builds and the service starts"), "no boot tests to run"):is_nil()
	end)

	prova.test("a language with fixtures registers its boot tests and no gap test", {
		covers = "docs/standards.md#overlay-container-build",
	}, function(t)
		t:expect_all(function()
			for lang in pairs(p6m.empty.FIXTURES) do
				local g = recording_group()
				p6m.empty.standards.container_build(g, nil, overlay_spec(lang))
				t:expect(g:find("E8 has fixtures for"), lang .. ": no gap test"):is_nil()
				for _, f in ipairs(p6m.empty.fixtures(lang)) do
					t:expect(g:find("starts: " .. lang .. "/" .. f.name), lang .. "/" .. f.name .. " boot test")
						:never():is_nil()
				end
				t:expect(g:find("a runtime_artifact the build did not produce"), lang .. ": wrong-artifact test")
					:never():is_nil()
			end
		end)
	end)

	prova.test("the CI lane's must_run is read from the profile the acceptance workflow runs", {
		covers = "docs/standards.md#overlay-container-build",
	}, function(t)
		local wf = yaml.decode(WORKFLOW_CI)
		t:expect(p6m.empty.ci_guarantees_docker(
			toml.decode('[profiles.ci]\nmust_run = ["docker"]'), wf), "profile ci must_run docker"):is_true()
		t:expect(p6m.empty.ci_guarantees_docker(
			toml.decode('[profiles.ci]\nmust_run = ["docker >= 24"]'), wf), "a version constraint"):is_true()
		t:expect(p6m.empty.ci_guarantees_docker(
			toml.decode('[run]\nmust_run = ["docker"]\n[profiles.ci]\njobs = 1'), wf),
			"[run]'s guarantee, which the profile overlays"):is_true()
		local ok, why = p6m.empty.ci_guarantees_docker(toml.decode('[profiles.ci]\njobs = 1'), wf)
		t:expect(ok, "a ci profile without must_run"):is_false()
		t:expect(why, "the reason names the lane"):contains("[profiles.ci]")
		ok, why = p6m.empty.ci_guarantees_docker(
			toml.decode('[profiles.ci]\nmust_run = ["dockerish"]'), wf)
		t:expect(ok, "a capability that merely starts with docker"):is_false()
		local args_wf = yaml.decode((WORKFLOW_CI:gsub("profile: ci", 'args: "-U --profile ci"')))
		t:expect(p6m.empty.ci_guarantees_docker(
			toml.decode('[profiles.ci]\nmust_run = ["docker"]'), args_wf), "--profile in args"):is_true()
		local bare_wf = yaml.decode((WORKFLOW_CI:gsub("\n        with:\n          profile: ci", "")))
		ok, why = p6m.empty.ci_guarantees_docker(toml.decode('[profiles.ci]\nmust_run = ["docker"]'), bare_wf)
		t:expect(ok, "a workflow that runs no profile gets only [run]"):is_false()
		t:expect(why, "the reason names [run]"):contains("[run]")
	end)

	prova.test("adopting E8 brings the CI must_run docker check, and it fails on a lane that would skip", {
		covers = "docs/standards.md#overlay-container-build",
		proves = "only an overlay that calls container_build is held to it, so the overlays still"
			.. " riding the floating tag without E8 stay green on release; one that adopts E8 cannot"
			.. " let its boot tests skip in CI on a runner without a daemon",
	}, function(t)
		local function lane_check(manifest)
			local g = recording_group()
			p6m.empty.standards.container_build(g, nil, overlay_spec("python"),
				{ root = ci_root(t, manifest, WORKFLOW_CI) })
			return g:find("must_run docker")
		end
		local good = lane_check('[profiles.ci]\nmust_run = ["docker"]')
		t:expect(good, "the check is registered"):never():is_nil()
		t:expect(pcall(good.fn, nil), "passes where the ci profile guarantees docker"):is_true()
		local bad = lane_check('[profiles.ci]\njobs = 1')
		local ok, err = pcall(bad.fn, nil)
		t:expect(ok, "fails where the ci profile would let docker tests skip"):is_false()
		t:expect(tostring(err), "naming must_run"):contains("must_run")
	end)
end)

-- S8c (YP6M-4395): a greenfield service archetype's production Dockerfile must build and boot any
-- service of its language and package manager, not only the project the archetype generated.
-- These hold the fixture catalog the build-and-boot bar copies the rendered Dockerfile onto, the
-- name substitution that makes a fixture the project's own service, and the fleet-ratchet guard —
-- hermetic, no docker.
prova.describe("S8c: the production image builds for any service of the language", function()
	local LANGUAGES = { "python", "rust", "golang", "typescript", "java", "dotnet" }

	prova.test("every greenfield language has a differently laid-out service fixture", {
		covers = "docs/standards.md#service-container-build",
		proves = "AC: a service whose layout differs from the archetype's must build and start, per"
			.. " language and package manager — the archetype's own render alone is what let the"
			.. " /usr/local copies pass",
	}, function(t)
		t:expect_all(function()
			for _, lang in ipairs(LANGUAGES) do
				local fixtures = p6m.service_fixtures(lang)
				t:expect(#fixtures >= 1, lang .. " has a fixture"):is_true()
				for _, f in ipairs(fixtures) do
					local where = lang .. "/" .. f.name
					t:expect(fs.exists(f.dir), where .. " fixture dir"):is_true()
					t:expect(f.layout, where .. " says how its layout differs"):is_truthy()
					t:expect(f.contract, where .. " states the service contract it meets"):is_truthy()
				end
			end
		end)
	end)

	prova.test("a fixture whose artifact carries the project's name spells it with a placeholder", {
		covers = "docs/standards.md#service-container-build",
		proves = "the artifact a name-keyed Dockerfile runs (console script, binary, assembly) must"
			.. " be named after the project being proven, or the fixture can only pass by coincidence",
	}, function(t)
		t:expect_all(function()
			for _, lang in ipairs(LANGUAGES) do
				for _, f in ipairs(p6m.service_fixtures(lang)) do
					if f.artifact then
						local where = lang .. "/" .. f.name
						t:expect(f.artifact.field, where .. " names an identity field"):is_truthy()
						local declared = fs.read(f.dir .. "/" .. f.artifact.declared_in)
						t:expect(declared, where .. ": " .. f.artifact.declared_in .. " names the artifact")
							:contains(f.artifact.placeholder)
					end
				end
			end
		end)
	end)

	prova.test("fixture placeholders take the project's names in every casing", {
		covers = "docs/standards.md#service-container-build",
	}, function(t)
		local id = p6m.identity{ project = "user-details-service", entity = "user-details" }
		t:expect(p6m.fixture_text("__APP__ __APP_SNAKE__ __APP_PASCAL__ __APP__", id))
			:equals("user-details-service user_details_service UserDetailsService user-details-service")
	end)

	prova.test("no shipped aggregate calls the S8c check, so a release cannot turn the fleet red", {
		covers = "docs/standards.md#service-container-build",
		proves = "fleet ratchet: archetypes ride the floating v1 tag, and the greenfield Python and"
			.. " Rust Dockerfiles on main on 2026-12-15 fail S8c. The check is opt-in — an archetype"
			.. " calls p6m.standards.container_build from its own proofs in the PR that fixes its"
			.. " Dockerfile — and stays that way until the fleet holds it",
	}, function(t)
		local src = fs.read("init.lua")
		local calls = 0
		for _ in src:gmatch("p6m%.standards%.container_build%(") do
			calls = calls + 1
		end
		t:expect(calls, "init.lua mentions p6m.standards.container_build( only where it defines it"):equals(1)
	end)
end)
