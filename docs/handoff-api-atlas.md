# Handoff: API surface map for Flutter apps

Written 2026-12-12 for Ebin. The goal is a published pub.dev tool that reads a Flutter or Dart app's
source and lists **every backend call the app can make**: HTTP method, path template, base URL, the
call site, and the wrapper chain it went through. It needs no configuration, even when the app hides
its HTTP client behind wrappers and URL builders.

The list is the product. On top of it:
1. **A pull-request diff:** "this PR adds `POST /v1/orders`, changes `GET /users/{id}` to
   `/v2/users/{id}`, and removes `DELETE /cart`."
2. **A contract check** against the backend's OpenAPI spec: calls the backend doesn't serve, spec
   endpoints the app never calls, and method mismatches.
3. **An inventory:** every external host, every unauthenticated call, and every endpoint with its
   call sites, for security reviews, backend deprecations and onboarding.
4. **Second layer (later):** a caller graph from each endpoint up to the screens that reach it, served
   to AI agents over MCP.

Working name in this doc: **`api_atlas`**. See Package name.

This doc replaces the earlier "Flutter app graph for AI agents" spec. Milestone 0.5 (below) showed
the graph idea works technically but solves a smaller problem than claimed. The endpoint extraction
inside it was the strong result, so it is now the product.

## Why the pivot: milestone 0.5 results (2026-12-12)

Two checks ran before committing to a build.

### Check 1: do agents struggle to answer "which screens call this endpoint"? No.

Five fresh agents each got one question, with grep and file reads only. Answers were spot-checked
against the code.

| Question | App | Tokens | Tool calls | Time | Correct |
|---|---|---|---|---|---|
| What breaks if `GET /api/challenge/{id}/show` changes? | Lichess | 79k | 17 | 96 s | Yes, all 5 call sites and all entry points |
| What UI triggers `POST /api/challenge/{id}/decline`? | Lichess | 59k | 10 | 54 s | Yes |
| Every endpoint `UserScreen` triggers | Lichess | 76k | 23 | 98 s | Yes |
| Which routes hit `GET /destination`? | Compass | 55k | 7 | 37 s | Yes, and it found that only the staging build calls it |
| Who uses `UserWorkspaceBloc`? | AppFlowy | 66k | 7 | 67 s | Yes |

The agents also reported things a static graph can't know: caches, auto-dispose behaviour, which
build target binds which implementation, and a flag that hides a button. **A graph for agents is a
speed and cost improvement, not a new capability.** That's too thin to lead with.

What agents can't do cheaply is produce the **whole** list, on **every** pull request, and **diff**
it. That is the job here.

### Check 2: can wrappers be followed statically? Yes.

A ~450-line prototype on `package:analyzer` 14.7 lives in `spikes/api_atlas_spike/` in this repo.
Run it with `dart run bin/spike.dart <app root> [endpoint substring to trace]`.

| App (commit) | Files | Result | Time | Peak memory |
|---|---|---|---|---|
| Compass, `flutter/samples` (`6e54d90`) | 111 | **9 of 9** endpoints, correct method, path and parameters, through its `ApiClient` wrapper | 9 s | not measured |
| Lichess mobile (`c1406f4`) | 536 | **92 of 97** HTTP URL sites (94% recall). Found 32 wrappers by itself: extension methods, a custom client, a batching layer, a custom `BaseRequest` subclass | 16 s | 2.7 GB |

Lichess misses, which are the v0.1 to-do list:
- Two batch endpoints declared in a constant map in its aggregator.
- One `.pgn` request made through a different client.
- One socket route (correctly not HTTP).
- One false miss caused by the measuring script.

Unresolved results (9) were mostly URLs that really are dynamic: connectivity checks against external
hosts, an image loader, a third-party host.

The upward trace (endpoint to widgets) also worked once two bugs were fixed:
- Framework base members (`State.initState`) became hubs through `super.` calls and joined every
  widget to every other.
- Fixed by skipping `super.` calls and only linking overrides of the app's own interfaces.

After the fix, its entry points for `/show` matched the agent's answer. For `/decline` it also listed
11 deep-link widgets the agent correctly ruled out, because those pass a flag that hides the button.
Static traces over-report in cases like that. That is why the graph is the second layer.

## Competition (checked 2026-12-12)

| Existing | What it does | Why it doesn't cover this |
|---|---|---|
| `flutter_api_contract` | Compares Dart model classes against an OpenAPI schema (nullability, missing keys) and reports drift in PRs | Models only. Doesn't find call sites, methods or paths. **Complementary:** a later version can link each endpoint to its response model and hand off to it. |
| `api_model_scanner` | Finds unused fields in `fromJson` model classes | Models only |
| `generate_swagger_endpoint`, `flap`, `openapi_generator`, `dart_swagger_to_api_client` | Generate clients from a spec | Wrong direction: spec to code, not code to inventory |
| `flutter_api_tracker`, `flutter_agent_lens`, network inspectors | Capture calls at runtime | Only see what you click through. Can't diff a PR. |
| `dartalyzer`, `dart_source_graph` | Symbol and class graphs | No network extraction |
| oasdiff, Optic and similar (backend world) | Diff two OpenAPI specs | Need a spec. A Flutter app has none; this tool effectively creates it from the client side. |

**Before starting, re-run the search.** Search pub.dev and GitHub for "endpoint", "api inventory",
"api surface", "openapi check flutter", "api diff" and check anything published after 2026-12-12.

## Package name

Free on pub.dev on 2026-12-12: `api_atlas`, `endpoint_atlas`, `api_surface`, `api_census`,
`api_inventory`, `endpoint_map`, `apimap`, `flutter_api_map`, `dart_api_map`, `flutter_atlas`.

Suggestion: **`api_atlas`**. It names the output (a map of the API), works for Dart servers and CLIs
as well as Flutter, and leaves room for the graph layer. Ebin picks. Check again before publishing.

## Who uses it, and for what

| User | Job | Output they use |
|---|---|---|
| Mobile dev or reviewer | "Did this PR change what we call on the backend?" | PR comment from `api_atlas diff` |
| Backend dev | "Can I remove or change `/v1/legacy`? Which app versions and screens use it?" | `api_atlas list --json` per app release, searched |
| Tech lead | "Does the app call anything the backend doesn't serve?" | `api_atlas check --openapi` in CI |
| Security reviewer | "Which hosts does the app talk to? Which calls skip the auth interceptor?" | `api_atlas list --hosts`, the `auth` column |
| AI agent (second layer) | "Which screens reach this endpoint?" | MCP `operation_usages`, `impact` |

## Scope

### v0.1: REST inventory, diff and contract check

- **Install:** a compiled binary (GitHub releases, Homebrew later) plus `dart pub global activate`.
  It runs on its own Dart SDK.
- **The project must already be resolved** (`.dart_tool/package_config.json` exists, which is true in
  any CI that builds the app). The tool never runs `pub get`. Milestone 0.5 hit this: AppFlowy pins
  an older Flutter that the tool's SDK couldn't resolve, but analysing an already-resolved project
  only needs its package config. Supported: projects with a language version of 2.12 or later.
  Verify this in milestone 1 with old fixtures.
- **Workspace:** the app package, melos and pub-workspace members, path dependencies, and git or
  hosted dependencies named in `include_packages` in `api_atlas.yaml` (for a team's shared private
  package).
- **Clients:**
  - `package:http`: top-level functions, `Client` and `BaseClient` subclasses, `Request`,
    `StreamedRequest` and any `BaseRequest` subclass with `method` and `url` parameters.
  - Dio: verb methods, `*Uri` methods, `request` with `Options(method:)`, `BaseOptions(baseUrl:)`.
  - `dart:io` `HttpClient`: verbs, `*Url`, `open`, `openUrl`.
  - Retrofit: `@RestApi(baseUrl:)` and `@GET` and friends, read from annotations, not the generated
    code.
- **Following values:** the algorithm below, already proven in the prototype.
- **Outputs:**
  - `api_atlas list`: a table (default), `--json` (versioned schema) or `--md`.
  - `api_atlas diff <base-ref>`: builds the inventory at the base ref in a temporary git worktree and
    prints added, removed and changed operations. `--md` writes a PR comment body.
  - `api_atlas check --openapi <spec>`: reports unknown paths, method mismatches and unused spec
    operations, with path templates matched (`/users/42` matches `/users/{id}`).
  - Exit codes for CI, plus a GitHub Action wrapper that comments on PRs.
- **Per operation:** method, path template, base URL (if known), host, client, call site
  (`file:line`), the enclosing class and method, the wrapper chain, interceptors on the client
  instance (to show auth), and a confidence level (`resolved`, `inferred`, `heuristic`).
- **Ignore and annotate:** `// api_atlas: ignore` on a line, and an `api_atlas.yaml` list of hosts or
  paths to exclude (analytics or CDN calls teams don't care about).

### v0.2: the other backend protocols

- **GraphQL:** documents in `const` strings, `gql()` calls and `.graphql` or `.gql` files, for
  `graphql`, `graphql_flutter` and `ferry`. The operation type, name and top-level fields form the
  identity. `check --graphql-schema` validates operations against the schema.
- **Firestore:** `collection()` and `doc()` chains as path templates (`users/{uid}/orders`), plus
  reads and writes.
- **Supabase:** `from('table')` with select, insert, update, delete and upsert; `rpc('fn')`;
  `functions.invoke('fn')`.
- **Firebase:** Realtime Database `ref('path')` and Cloud Functions `httpsCallable('name')`.
- **Generated OpenAPI clients:** read paths from the generated API classes, or match calls to the
  spec when the generated code isn't committed (Immich does this).
- **Realtime:** `web_socket_channel` URLs and socket.io event names.
- **Batch tables:** constant maps or lists of paths fed into a client (the Lichess aggregator miss).

### v0.3: the caller graph and MCP (the second layer)

From each operation up to the widgets and routes that reach it, served over MCP
(`operation_usages`, `impact`, `route`) and as `api_atlas who-calls <operation>`. Build it with the
lessons from milestone 0.5:
- Skip `super.` calls, and never link overrides of framework base members. They become hubs.
- Link an interface to **all** its implementations, and record which DI or build-target binding picks
  each one (Compass has local and remote implementations chosen per `main_*.dart`).
- Link view models to screens through route builders (go_router `builder:` closures, `push` builders).
  A plain call graph misses this, because view models reach screens as constructor arguments.
- Label every edge that passes through a value-dependent branch (`if`, flags, nullable callbacks) as
  `may reach`, never `reaches`. Agents and people must be able to tell the difference.
- Riverpod, Provider and Bloc lookups as edges (the `flutter_atlas` extractor list from the earlier
  draft still applies here).

### Never

- Runtime capture, executing or building the app, editing code, or network calls from the tool.

## Following values (proven in the prototype)

1. **Built-in calls** are known client methods and constructors, each with the parameter that holds
   the URL or path and either a fixed HTTP method or a method parameter.
2. **Evaluation** turns an expression into a template made of literal text, holes (`{id}`) and
   references to the enclosing function's parameters. It handles:
   - string literals and interpolation, and `+` joins;
   - `const` and `final` variables (through their initializers or `computeConstantValue`);
   - local variables;
   - `Uri(path:)`, `Uri.parse`, `Uri.http` and `Uri.https`;
   - `.path`, `.toString()`, `.replace` and `.resolve`;
   - `?:` and `??`, preferring the branch that carries a parameter;
   - inlining user functions with a single return (URL builders like `lichessUri('/x')`).
3. **Matching arguments to parameters** uses the analyzer's `Argument.correspondingParameter`, so
   named, optional and positional arguments line up with the callee's parameters.
4. **Learning wrappers** runs to a fixpoint. A call site where a parameter of the enclosing method
   **decides the shape of the URL** (it's at the start of the template) or the HTTP method makes the
   enclosing method a new wrapper. A parameter in the middle (`/booking/$id`) only becomes a `{id}`
   hole. Lichess settles in 3 rounds.
5. **Emitting:** every call site that isn't a wrapper's own internals becomes an operation.
   Anything that can't be followed is kept as `heuristic` with its source expression, never dropped.

Known weak spots to fix in v0.1:
- Constant collections fed into a client (the aggregator case).
- `Options(method:)` and `request()` in Dio.
- Builder functions with several `return` statements.
- Hole names taken from non-identifier expressions (one Lichess result showed `{true}`).

## Accuracy and performance

**Corpus.** Pin each app to a commit and hand-label every operation.

| App | Exercises |
|---|---|
| Compass (`flutter/samples`) | `dart:io` HttpClient behind a wrapper, local and remote implementations |
| Lichess mobile | `package:http`, extension wrappers, a custom client, a batching layer, a `BaseRequest` subclass |
| Paperless Mobile | Dio, interceptors |
| Thunder | `package:http`, plain Navigator |
| Finamp | chopper (v0.2) |
| KitchenOwl | socket.io (v0.2) |
| Immich mobile | generated OpenAPI client (v0.2) |
| Habo | Supabase (v0.2) |
| A fixture app Ebin writes | Retrofit, GraphQL strings and files, Firestore, deep wrapper chains, constant path tables |

**Targets:**
- v0.1 REST: at least 97% recall and 98% precision on the corpus, both tracked in CI.
- Every miss is either a new extractor or a documented limitation.

**Performance.** The prototype used 2.7 GB for 536 files because it resolves every file and keeps
every unit. That won't scale.

Targets: 1,500 files in under 45 seconds and under 1.5 GB. The plan:
1. **Pre-filter cheaply:** parse files without resolving them, and keep only those that mention a
   client type, `Uri`, or a name already known to be a wrapper.
2. **Resolve in rounds:** resolve the files kept in step 1. Each new wrapper found adds its callers'
   files to the next round.
3. **Free memory as you go:** release resolved units after summarising them. Keep only summaries
   (wrappers, operations), not ASTs.
4. **Cache summaries by content hash** in `.dart_tool/api_atlas/`, so `diff` and re-runs only
   re-analyse changed files.

## Architecture

```
api_atlas/
  bin/api_atlas.dart           CLI: list, diff, check, (v0.3) who-calls, mcp
  lib/
    api_atlas.dart             public API: ApiAtlas.scan(root) -> Inventory
    src/workspace/             package discovery, package_config loading, SDK detection, file hashing
    src/prefilter/             unresolved parse and candidate selection
    src/clients/               built-in call definitions per client library (one file each)
    src/flow/                  template evaluation, argument matching, wrapper fixpoint
    src/inventory/             Operation model, JSON schema, confidence, ignore rules
    src/diff/                  git worktree build of the base ref, inventory diff, PR markdown
    src/check/                 OpenAPI loading (3.0, 3.1, Swagger 2.0), template matching, report
    src/out/                   table, JSON and markdown writers
  action/                      GitHub Action (composite: download binary, run diff, post comment)
  test/fixtures/               one small project per client and per wrapper pattern
  benchmark/                   corpus runner: recall, precision, time, memory
```

Start milestone 1 from `spikes/api_atlas_spike/bin/spike.dart`. Keep its evaluation and fixpoint
logic, split it into the folders above, and drop its trace code until v0.3.

## Milestone 1 results (2026-12-12)

Measured with the compiled binary against `benchmark/expected/` (hand-labelled, 139 Lichess operations
including external hosts, 9 Compass):

| App | Recall | Precision | Warm | Cold (empty cache) |
|---|---|---|---|---|
| Lichess, 536 files | 97.1% (135/139) | 97.8% (135/138) | 2.7 s, 0.75 GB | 9 s, 2.1 GB |
| Compass, 100 files | 9/9 | 9/9 | under 1 s, 0.1 GB | |

The 4 Lichess misses are the constant-collection weak spot (milestone 2): the aggregator's batch
map and the connectivity URL list. The 3 extras are the same sites, reported as unresolved with
their source expression.

What changed from the plan, and why:
- **Memory was the analyzer's in-memory summary store, not our ASTs.** Dropping ASTs and clearing
  library contexts between batches changed nothing. A disk-backed `EvictingFileByteStore` in
  `~/.cache/api_atlas` (`API_ATLAS_CACHE`) cut warm runs from 2.85 GB to 0.75 GB and made them 3x
  faster. The first scan of a Flutter project still peaks around 2.1 GB while linking the
  framework; the spec's 1.5 GB target holds only for warm runs. CI should cache that folder.
- **The pre-filter narrows less than hoped.** Wrappers named `get` or `post` match most files, so
  Lichess resolves 515 of 536 files. With the disk cache this costs seconds, so it stays simple.
- **Conditionals, switch expressions, `??` and multi-return helpers keep every alternative**
  (`Choice` in `template.dart`). Alternatives that put a second URL inside the path are dropped;
  ones that differ only in base URL are merged, preferring https.
- **Wrapper rule:** a parameter decides the URL if it comes before any path text, ignoring a
  leading base URL (`'$_base$path'`, `'https://host$path'`).
- **Confidence:** a known path with a runtime base URL (`settings.baseUrl + '/sync'`) is
  `resolved` with base `{baseUrl}`. `heuristic` means no literal path segment or unknown method.
  `inferred` is unused so far.
- **SDK lookup for the compiled binary:** `DART_SDK`, the running VM's SDK, the project's Flutter
  SDK (from its package config), then `dart` on `PATH`.
- Uses two analyzer implementation classes (`AnalysisContextCollectionImpl`,
  `EvictingFileByteStore`). Keep the analyzer pinned to 14.x.

## Milestones 3–5 notes (2026-12-12)

- `diff` compares calls by method and path. A base URL counts only when both refs know it and
  it differs: older Lichess code always prefixed the host and newer code doesn't, which
  otherwise showed 44 false "changes".
- `diff` resolves symlinks before relating the project to the git root (macOS temp folders).
- **Interceptors per operation moved to v0.2.** In real apps the client is built in a factory and
  injected through constructors (Paperless: a `ValueNotifier<Dio>` passed into every API class),
  so linking a call to its interceptors needs the object tracking planned for the caller graph. A
  same-class-only version would look complete and not be. `list --hosts` ships instead.

## Milestones

| # | Milestone | Done when |
|---|---|---|
| 0 | Re-run competition search; pick name and licence | Decisions recorded here |
| 0.5 | ✅ Done 2026-12-12: agent benchmark and wrapper-following prototype | Results above |
| 1 | ✅ Done 2026-12-12: workspace loading, pre-filter, rounds-based resolution, inventory model, `list` | Compass 9/9; Lichess 97.1% recall, 97.8% precision; 0.75 GB warm (2.1 GB on the first, cold run). See "Milestone 1 results" |
| 2 | ✅ Done 2026-12-12: Dio options and base URLs, Retrofit, constant collections, overridden members | Corpus of 4 apps: 273/273 recall, 99.3% precision (see README) |
| 3 | ✅ Done 2026-12-12: `diff` with git worktrees, markdown PR output | Lichess over 40 commits reports exactly the 2 calls added by its "external engines" commit |
| 4 | ✅ Done 2026-12-12: `check --openapi` (OpenAPI 3, Swagger 2) | Fixture specs: unknown, unused and mismatched operations all reported |
| 5 | ✅ Done 2026-12-12: GitHub Action, CI and release workflows | On PR #1 the action posted one comment, then updated it in place after a second push |
| 6 | Publish v0.1.0 (ready; waiting on Ebin to tag and publish) | pub.dev score 160, binary releases, README showing the measured corpus numbers and a PR-comment screenshot |
| 7 | v0.2 protocols (GraphQL, Firestore, Supabase, callables, OpenAPI clients, sockets, batch tables) | Immich and Habo added to the corpus and passing |
| 8 | v0.3 caller graph, `who-calls` and MCP | Traces for the five milestone 0.5 questions match the agents' answers, with `may reach` labels where they differed |

## Decisions for Ebin (ask before the step that needs them)

| Decision | Needed by | Default if Ebin does not answer |
|---|---|---|
| Package name | Milestone 0 | `api_atlas` |
| Licence | Milestone 1 | BSD-3-Clause |
| Count calls to third-party hosts (CDNs, analytics) as operations by default | Milestone 2 | Yes, in a separate "external hosts" section, excludable in `api_atlas.yaml` |
| PR comment when nothing changed | Milestone 5 | No comment |
| Integrate `flutter_api_contract` (endpoint to response model) | After v0.2 | Ask its author before building anything that overlaps |

## Rules

- Pure Dart. No Flutter dependency in the tool, so it runs in any CI image.
- Never execute or build the user's app, never run `pub get`, and make no network calls.
- Every operation carries a `file:line` and a confidence. Prefer `heuristic` with the source
  expression over a confident wrong answer, and never drop a call site silently.
- Pin `package:analyzer` to a tested major (14.x on 2026-12-12). Test in CI against fixtures for
  the newest language features (Lichess already uses Dart 3.14 primary constructors) and against
  old-language-version fixtures.
- README claims are measured numbers from the corpus, never estimates.
