# api_atlas

![api_atlas listing, diffing and linting a Flutter app's backend calls](https://raw.githubusercontent.com/olildu/api_atlas/main/.github/assets/demo.gif)

Reads a Flutter or Dart app's source and lists every backend call it can make: HTTP method, path template, base URL, the line it's sent from, and the wrappers it goes through. GraphQL operations are listed too, by type and name, and so are Supabase, Firestore and Cloud Functions calls. Wrappers, URL helpers and clients handed out by GetIt, Provider or Riverpod are followed automatically; there's nothing to configure.

On every pull request it can tell you which backend calls changed, flag risky ones, and check them against the backend's OpenAPI spec or GraphQL schema. There's also a [VS Code extension](https://github.com/olildu/api_atlas-vscode).

Documentation: https://olildu.github.io/api_atlas/docs/

```
$ api_atlas list ~/src/lichess-mobile
GET     https://lichess.dev/api/account  lib/src/model/account/account_repository.dart:34      Aggregator.readJson
POST    /account/close                   lib/src/model/account/account_repository.dart:90      ClientExtension.postRead
POST    /api/challenge/{id}/decline      lib/src/model/challenge/challenge_repository.dart:73  ClientExtension.postRead
...

140 calls · 2 unresolved · 536 files in 10.5 s
```

## Usage

```
dart pub global activate api_atlas

api_atlas list [path] [--json | --md | --hosts] [--file <file>] [-o file]
api_atlas diff <base-ref> [path] [--json | --md] [-o file] [--fail-on-change]
api_atlas check [path] (--openapi <spec> | --graphql-schema <schema>) [--host <host>] [--json | --md | --format github] [-o file]
api_atlas usage <target> [path] [--graphql-schema <schema>] [--refs v1.4,v1.5] [--json]
api_atlas screens [path] [--json] [-o file]
api_atlas lint [path] [--fail-on error|warning|info] [--json | --md | --format github] [-o file]
api_atlas privacy [path] [--json | --md] [-o file]
api_atlas export --format http|postman|mock [path] [-o file]
api_atlas mcp
```

- `list` prints every call with its method, path, base URL, location and the wrapper it goes through. Calls whose URL is only known at runtime are marked with `?` and kept, with the code that builds them. `--hosts` prints one line per host instead, for a quick look at everything the app talks to. On a terminal the list is grouped by backend; piped or written with `-o`, it is one flat line per call.
- `diff` scans the project as it was at `<base-ref>` (in a temporary git worktree) and prints the calls added, changed and removed since. Calls are compared by method and path, so moving code around is not a change. `--md` prints nothing when nothing changed.
- `check` compares the calls with an OpenAPI 3 or Swagger 2 spec: calls the spec doesn't have, calls using a method the spec doesn't allow, and spec operations the app never calls. With `--graphql-schema` (SDL or an introspection result), it walks every field each GraphQL operation selects through the schema. It exits with 1 when the app calls something the spec or schema doesn't serve.
- `usage` answers "who uses this?" before a backend change: every operation and place that calls `GET /users/{id}` or selects `User.email`. With `--graphql-schema --unused` it lists the schema fields nothing selects; with `--refs` it checks earlier versions too, which matters for apps still installed at older versions. It exits with 1 when nothing uses the target.
- `screens` follows each call up to the widgets that lead to it, through methods, callbacks and Blocs, and lists the calls per screen.
- `lint` reports calls made in `build`, calls in loops, plain `http://`, development hosts, secrets in query strings and the same call sent from many places.
- `privacy` lists the hosts the app talks to, first- or third-party with the vendor, and the data-collecting SDKs it depends on: a starting point for Google Play's Data safety form and Apple's privacy details. `first_party_hosts` in `api_atlas.yaml` names your own domains.
- `export` writes the calls as a `.http` file (VS Code REST Client, JetBrains), a Postman collection, or a Dart `MockClient` for tests.
- `mcp` runs a Model Context Protocol server on stdio so AI agents can ask all of the above. It keeps each project scanned and scans again only when a Dart file changes. Add it with `claude mcp add api_atlas -- api_atlas mcp`, or `{"command": "api_atlas", "args": ["mcp"]}` in other clients.

The project has to be resolved already (`flutter pub get` or `dart pub get`); api_atlas never runs pub, builds the app or makes network calls. It analyzes with the SDK it runs on, or, as a compiled binary, with `DART_SDK`, the project's Flutter SDK, or the `dart` on `PATH`.

Scans are cached in `~/.cache/api_atlas` (`API_ATLAS_CACHE` to move it). When nothing changed, a rerun reads the saved scan instead of the code, in well under a second; after an edit, only the files whose facts can have changed are resolved again. `diff` reuses the scan of each commit. Cache that folder in CI. `--no-cache` scans from scratch.

Every `--json` output has a JSON Schema in [doc/schemas](doc/schemas/).

To leave a call out, put `// api_atlas: ignore` at the end of its line or on the line above it.

### GraphQL

GraphQL operations are listed by type and name, whichever way the app sends them:

- `package:graphql`'s `GraphQLClient` (`query`, `mutate`, `subscribe`, `watchQuery`, `watchMutation`);
- `graphql_flutter`'s `Query`, `Mutation` and `Subscription` widgets and its `useQuery`/`useMutation`/`useSubscription` hooks;
- ferry's `client.request(GGetUserReq(...))` and ferry_flutter's `Operation` widget, read from the `.graphql` file the request class was generated from;
- graphql_codegen's generated helpers, hooks and widgets (`client.query$GetUser()`, `useQuery$GetUser`, `Query$GetUser$Widget`);
- a plain `http` or Dio POST whose body has a `'query'` entry, when that entry is a GraphQL document or the URL names GraphQL. The URL becomes the operation's endpoint.

```
QUERY     me              lib/user_service.dart:6   GraphQLMixin.query
MUTATION  renameUser      lib/user_service.dart:8   GraphQLMixin.mutation
QUERY     ping            lib/direct.dart:6
```

The method column is `QUERY`, `MUTATION` or `SUBSCRIPTION`, read from the document, and the path column is the operation name (or its top-level fields, for an anonymous operation). `--json` adds the fields as `fields`, and the base URL is the `HttpLink` endpoint when the client is built where api_atlas can see it. Documents are followed like URLs: constants, switches over constants, interpolated fragments, and wrappers such as a mixin's `query(String document)`. `check --openapi` ignores GraphQL operations; `check --graphql-schema` checks them. In `diff`, an operation whose document changed is listed as changed, with the fields it added and removed (`QUERY me: +me.email -me.name`).

### Other clients

Besides package:http, Dio and dart:io, api_atlas reads Retrofit `@RestApi` and Chopper `@ChopperApi` services, joined to their client's base URL. Supabase (`from('orders').select()`, `rpc`, `functions.invoke`), Firestore (`collection('users').doc(id).get()`) and Cloud Functions (`httpsCallable('name').call()`) calls are listed under `supabase`, `firestore` and `functions`, with the table, document path or function name as the path.

Calls in a package from the pub cache (a git or hosted package in `include_packages`) are shown by their `package:` URI, which stays the same across cache folders and revisions.

Optional `api_atlas.yaml` next to the pubspec:

```yaml
include_packages: [shared_api]        # git or hosted packages to scan with the app
first_party_hosts: [example.com]      # your own domains, for privacy
exclude_hosts: [www.google-analytics.com]
exclude_paths: ['lib/generated/**']
```

## Use with AI agents

Install the CLI first (`dart pub global activate api_atlas`), then give your agent the skill, the MCP server, or both. The skill tells the agent when to reach for api_atlas and how to read its output; the MCP server answers from a warm scan.

Skill, for Claude Code, Codex, Cursor, Copilot, Gemini CLI, opencode and others ([skills CLI](https://github.com/vercel-labs/skills)):

```bash
npx skills add https://github.com/olildu/api_atlas --skill api_atlas
```

Claude Code plugin (skill and MCP server):

```bash
/plugin marketplace add olildu/api_atlas
/plugin install api-atlas@api-atlas
```

Codex plugin:

```bash
codex plugin marketplace add olildu/api_atlas
codex plugin add api-atlas@api-atlas
```

MCP server alone: `claude mcp add api_atlas -- api_atlas mcp`, or `{"command": "api_atlas", "args": ["mcp"]}` in other clients.

To point agents at it from your own repository, paste this into its `AGENTS.md` or `CLAUDE.md`:

```markdown
## As a library

Everything the commands do is in `package:api_atlas/api_atlas.dart`, for a tool that wraps api_atlas:

```dart
import 'package:api_atlas/api_atlas.dart';

Future<void> main() async {
  final workspace = await loadWorkspace('.', includePackages: ['shared_api']);
  final head = await scan(workspace, cache: ScanCache.standard());
  final base = await scanAtRef('.', 'origin/main', includePackages: ['shared_api']);
  final diff = InventoryDiff.between(base, head);
  print('${diff.added.length} added, ${diff.removed.length} removed');

  final report = checkContract(head, await OpenApiSpec.load('openapi.yaml'));
  print('${report.notInSpec.length} calls not in the spec');
  for (final finding in lint(await scan(workspace, callerDepth: buildDepth))) {
    print('${finding.rule}: ${finding.message}');
  }
}
```

`includePackages` adds to `include_packages` from `api_atlas.yaml`, so the caller decides what is scanned without writing the file. Pass the same list to `scanAtRef` as to `loadWorkspace`, so both sides of a diff cover the same packages.

## Backend calls
- `api_atlas list` lists every REST and GraphQL call this app makes (`--json` for method, path, file:line, wrapper).
- Before removing or renaming an endpoint or GraphQL field: `api_atlas usage 'GET /users/{id}'` or `api_atlas usage User.email`.
- When a change touches networking code: `api_atlas diff origin/main`, and put the result in the PR description.
- Install with `dart pub global activate api_atlas`; run `flutter pub get` first.
```

Worked examples with real output: [doc/agent-examples.md](doc/agent-examples.md).

## GitHub Action

Comments on each pull request with the backend calls it adds, changes or removes. There is one comment per pull request: it's updated on every push and deleted when the diff becomes empty.

```yaml
name: api_atlas
on: pull_request

permissions:
  contents: read
  pull-requests: write

jobs:
  api_atlas:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
      - run: flutter pub get
      - uses: olildu/api_atlas@v0
        with:
          openapi: backend/openapi.yaml   # optional: also fail on contract violations
          lint: warning                   # optional: also fail on lint warnings or errors
```

The action doesn't set up Flutter or run pub get: do both before it, as above. The SDK on `PATH` must ship Dart 3.13 or later. It installs api_atlas from its own checkout (`dart pub global activate --source path`), so the tool is exactly the version named in `uses:`, with no second download.

The action fetches the base branch itself; `fetch-depth: 0` lets it diff against the merge base instead of the base branch's tip. It also caches `~/.cache/api_atlas` keyed on your `pubspec.lock` files, so only the first run pays for linking the Flutter framework.

| Input | Default | |
|---|---|---|
| `path` | `.` | The project to scan |
| `base-ref` | `origin/<PR base branch>` | What to diff against |
| `openapi` | | Spec to run `api_atlas check` against; the step fails on violations |
| `lint` | | `error`, `warning` or `info`: run `api_atlas lint` and fail at that severity. Findings show as annotations and in the comment |
| `comment` | `true` | Post the sticky comment |
| `fail-on-change` | `false` | Fail when the backend calls changed |
| `github-token` | `github.token` | Needs `pull-requests: write` to comment |

Pull requests from forks get a read-only token, so the comment is skipped with a warning; the report still goes to the job summary.

## VS Code

[api_atlas for VS Code](https://github.com/olildu/api_atlas-vscode) shows the calls in a tree in the Explorer, grouped by backend, with the count in the status bar and `lint` findings in the Problems panel. Download the `.vsix` from its [releases](https://github.com/olildu/api_atlas-vscode/releases) and run `code --install-extension api-atlas-0.0.1.vsix`.

## CI

Without the action, the commands work in any CI once the project is resolved:

```
api_atlas lint --fail-on warning                                     # exit 1 on a warning or error
api_atlas diff origin/main --md -o api-changes.md --fail-on-change   # exit 1 when calls changed
api_atlas check --openapi backend/openapi.yaml                       # exit 1 on contract violations
```

[doc/ci.md](doc/ci.md) has recipes for GitHub Actions, GitLab CI, Codemagic and Bitrise, and pre-commit and lefthook hooks that run `lint` on every commit.

This repository's own CI (`.github/workflows/ci.yml`) runs format, analyze and the fixture tests on Linux. The tests run `dart pub get` in each fixture, so they need network. The corpus benchmark in `benchmark/` clones large apps and runs by hand, not in CI.

## Accuracy

Measured against hand-labelled call lists for seven public apps, see `benchmark/` and the [benchmark page](https://olildu.github.io/api_atlas/docs/):

| App | Calls through | Recall | Precision |
|---|---|---|---|
| Lichess mobile, 536 files | package:http behind extensions, a custom client, a batching layer | 100% (139/139) | 99.3% |
| Paperless Mobile | Dio, a CRUD mixin whose path comes from a getter seven classes override | 100% (80/80) | 98.8% |
| Superkauf | Retrofit, 10 `@RestApi` interfaces | 100% (45/45) | 100% |
| Compass, 100 files | dart:io HttpClient behind an ApiClient | 100% (9/9) | 100% |
| Beacon | graphql_flutter `GraphQLClient`, package:http | 100% (29/29) | 100% |
| Codersgym | graphql_flutter behind request objects, Dio behind a NetworkService | 100% (31/31) | 93.9% |
| Kurumi | ferry and ferry_flutter, Dio, package:http | 100% (53/53) | 100% |

The extras are calls whose URL comes from a server response or the retry of a failed request, or request factories the app never calls; unresolved ones are listed with the code that builds the URL, never dropped.

Speed, Lichess on an M-series Mac with the compiled binary: 10.5 s and 2.0 GB on the first run, 3.3 s and 0.76 GB once the analyzer's cache is warm, and 0.01 s when nothing changed since the last scan.

## Layout

- `lib/src/flow/`: the engine. Each resolved file is reduced to call sites, URL builders and variable values; the solver finds wrappers and turns call sites into operations.
- `lib/src/clients/`: the client APIs that actually send requests (package:http, Dio, dart:io, the GraphQL clients, the backend SDKs), Retrofit and Chopper, and the GraphQL document scanner.
- `lib/src/cache/`: saved scans and per-file facts.
- `lib/src/workspace/`: package discovery (pub workspaces, melos, path dependencies), config and SDK lookup.
- `lib/src/out/`, `lib/src/cli/`: output formats and the command line.
- `test/fixtures/`: one small package per pattern, each with the operations it must produce.
- `benchmark/`: the accuracy runner and hand-labelled expected lists.
- `spikes/api_atlas_spike/`: the original feasibility prototype.
