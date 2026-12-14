## 0.6.1

- The library exports the commands' text output for a person at a terminal: `renderListing` (`list`, calls grouped by backend), `renderHosts` (`list --hosts`), `renderDiffText` and `renderDiffMarkdown` (`diff`), `summaryLine`, and `Style`, which sets colour and width. A tool that wraps api_atlas can now print exactly what the CLI prints. Nothing about the output changed.

## 0.6.0

- The library exports what the commands use, for a tool that wraps api_atlas: `InventoryDiff` and `scanAtRef` (`diff`), `checkContract` with `OpenApiSpec` and `checkGraphql` with `GraphqlSchema` (`check`), `lint` with `Finding` and `buildDepth` (`lint`), and `ScanCache`. Nothing else changed in them. See "As a library" in the README.
- `loadWorkspace(path, includePackages: [...])` adds packages to scan on top of `include_packages` in `api_atlas.yaml`, each once, so a caller decides what is scanned without writing the file. `scanAtRef` takes the same list, and a saved scan of a commit is keyed on it, so a diff covers the same packages on both sides.

## 0.5.1

- Runs on Dart 3.11 and later, and on analyzer 14.5 and later (was Dart 3.13 and analyzer 14.7). Flutter 3.44 ships Dart 3.12, so api_atlas can now be added to a project on it, next to other packages built on analyzer 14. Nothing in the tool needed the newer versions; CI now runs on Dart 3.12 as well as on stable.

## 0.5.0

- Scans are cached in `~/.cache/api_atlas` (`API_ATLAS_CACHE` to move it). When nothing changed, a rerun reads the saved scan in well under a second; after an edit, only the files whose facts can have changed are resolved again. `diff` and `usage --refs` reuse the scan of each commit, and the MCP server reads saved scans. `--no-cache` or `API_ATLAS_NO_CACHE=1` scans from scratch. The cache is capped at 256 MB.
- Dependency injection: a GraphQL client or Dio looked up with GetIt, Provider or Riverpod takes its endpoint or base URL from where it was registered, and a global client from every value assigned to it.
- Chopper: methods of a `@ChopperApi` service are listed like Retrofit's, with the `ChopperClient`'s base URL in front.
- graphql_codegen: `client.query$GetUser()` and the other generated helpers, hooks and widgets send the operation they were generated for.
- Supabase, Firestore and Cloud Functions calls are listed under the clients `supabase`, `firestore` and `functions`, with the table, document path or function name as the path (`collection('users').doc(id)` reads as `users/{id}`). `check` skips them and `export` lists them as comments.
- ferry: documents are found when `output_dir` isn't `__generated__`, and files that only name a request class are scanned.
- A request object built and returned by a factory (`static Req daily() => Req(query: ...)`) is reported where the factory is called, instead of inside the factory.
- A Dio set up as `injected ?? Dio(BaseOptions(baseUrl: ...))` keeps the base URL of the fallback.
- Request objects kept inside other objects are followed, as in `dio.request(request.request.path)` sent from a retry closure. The method can come from an enum (`options: Options(method: request.type.name)`), and `replaceFirst`/`replaceAll` with a literal pattern fill in a URL template.
- JSON Schemas for every `--json` output in `doc/schemas/`.
- `list --json` has a `wrappers` array: each wrapper the calls go through, where it's declared and how many calls use it. `list --file <path>` shows only one file's calls and wrappers.
- `lint --format github` and `check --format github` write GitHub annotations, so findings show on the lines they're about in a pull request. `lint --md` writes Markdown.
- GitHub Action: a `lint` input (`error`, `warning` or `info`) runs `lint`, annotates the pull request, adds the findings to the report and fails at that severity.
- Pre-commit hooks `api_atlas-lint` and `api_atlas-diff` for pre-commit.com, and a CI guide with recipes for GitHub Actions, GitLab CI, Codemagic, Bitrise and lefthook.
- `diff` works from inside a git hook, where git's own variables used to point it at the wrong index.
- For coding agents: an `api_atlas` skill, plugin manifests, an MCP registry `server.json`, worked agent examples and a fuller `llms.txt`.
- Benchmark: three GraphQL apps (graphql_flutter and ferry) added, seven public apps in all, with results on the docs site.

## 0.4.0

- `usage <target>`: who calls an endpoint or selects a GraphQL field, matched exactly with `--graphql-schema`; `--unused` lists schema fields nothing selects, and `--refs` checks earlier versions. Exits with 1 when nothing uses the target.
- `screens`: the calls each screen leads to, following calls, constructor calls and tear-offs up to the nearest widget, and Blocs to the widgets that name them.
- `lint`: `call-in-build`, `call-in-loop`, `insecure-http`, `dev-host`, `secret-in-url` and `duplicate-call`, with `--fail-on`. `--json` now includes the query parameter names of each call.
- `privacy`: first- and third-party hosts with their vendors, and data-collecting SDKs, as text, Markdown or JSON. New `first_party_hosts` key in `api_atlas.yaml`.
- `export --format http|postman|mock`: the calls as a `.http` file, a Postman collection, or a `MockClient` for tests.
- `mcp`: a Model Context Protocol server on stdio with tools for all of the above, keeping each project scanned until a Dart file changes.
- Terminal output: `list` groups calls by backend, merges the same call made from several places, puts unresolved calls last and fits the terminal's width; a progress line replaces `Scanning ...`; `diff`, `--hosts` and the new commands use colour. Piped output stays flat; unresolved calls are now marked `?`, and the summary line reads `175 calls · 7 unresolved · 1,948 files in 14.9 s`.
- A runtime URL followed by a query string (`'$next?page=2'`) is kept whole instead of being split into a base URL and `/`.
- GraphQL through `graphql_flutter`: the `Query`, `Mutation` and `Subscription` widgets and the `useQuery`, `useMutation` and `useSubscription` hooks.
- GraphQL through ferry: `client.request(GGetUserReq(...))` and ferry_flutter's `Operation` widget. The operation is read from the `.graphql` file the request class was generated from (beside it, or above its `__generated__` folder).
- GraphQL sent as a plain `http` or Dio POST with a `'query'` entry in the body (`jsonEncode({'query': ...})` or a map), when the entry is a GraphQL document or the URL names GraphQL. These are listed as GraphQL operations with the URL as endpoint, instead of one `POST /graphql`.

## 0.3.0

- `check --graphql-schema <file>` checks every GraphQL operation against the backend's schema, given as SDL or as an introspection result in JSON. Each selection is walked through the schema's types, following fragments and `... on Type`; a field the schema lacks, or a mutation or subscription it doesn't serve, fails the check. Root fields no operation selects are listed. It can be combined with `--openapi`.
- `diff` compares GraphQL documents: an operation whose document changed is a changed call, shown with the fields it added and removed (`QUERY me: +me.email -me.name`). Comments and layout don't count.
- `--json` includes each GraphQL operation's document.
- Calls in packages from the pub cache are shown as `package:name/path.dart` instead of a path into the cache.

## 0.2.0

- GraphQL: calls through `package:graphql`'s `GraphQLClient` (`query`, `watchQuery`, `mutate`, `watchMutation`, `subscribe`) are listed as `QUERY`, `MUTATION` or `SUBSCRIPTION` rows named after the operation, with its top-level fields in `--json`. Documents are followed through `gql()`, options objects held in local variables, constants, switches and wrappers. The endpoint comes from `HttpLink` when it's visible. `--hosts` groups operations without one as `(graphql)`; `check --openapi` skips them.
- Request objects: when a request's whole URL or GraphQL document is a constructor argument stored in a field (`QueuedRequest(document: ...)` sent later by a queue), the call is reported where each object is built. Objects rebuilt from storage or JSON are left out, and when no build site gives a known value the place that sends them is reported as before.
- A base URL a constructor stores in a field (`Service(this.baseUrl)`) no longer turns the methods using it into wrappers: their calls are reported where they're sent, with `{baseUrl}` as the base.
- Packages named in `include_packages` that come from the pub cache are now resolved with the app's package config. Before, their imports didn't resolve and most of their calls were missed.

## 0.1.3

- A base URL known only at runtime is split from the path even when it's joined without a slash (`'${base}users'`, where the base ends in `/`) or picked by a conditional. A call written both ways is one row, not two.
- Such a call is no longer marked unresolved when it goes through a wrapper: only its base URL is unknown.
- `Uri.https('$site.example.com', path)` and `Uri.http` keep a host that is partly literal, so the call gets its base URL.
- A literal URL with no path, like `https://api.example.com`, is no longer marked unresolved.
- A URL that is only a runtime value is shown as `{url}`, without a leading `/`.
- `--hosts` shows placeholders as written (`{site}.example.com`) instead of percent-encoded and lowercased.

## 0.1.2

- Documentation site at https://olildu.github.io/api_atlas/docs/, linked from pub.dev as the homepage and documentation.

## 0.1.1

- README: install with `dart pub global activate api_atlas`.

## 0.1.0

First release.

- `api_atlas list [path]`: every backend call in a Flutter or Dart project, as a table, `--json` (versioned schema) or `--md`, with method, path template, base URL, host, `file:line`, enclosing member, wrapper chain and a confidence level. Calls that can't be followed are kept as `heuristic` with their source expression. `--hosts` summarises the hosts the app calls.
- `api_atlas diff <base-ref>`: builds the inventory at the base ref in a temporary git worktree and reports added, removed and changed calls. `--md` writes a pull request comment; `--fail-on-change` sets the exit code.
- `api_atlas check --openapi <spec>`: unknown paths, method mismatches and spec operations the app never calls, with path templates matched against concrete paths. Exits 1 on violations.
- Clients: package:http (top-level functions, `Client` and `BaseClient` subclasses, `BaseRequest` subclasses), Dio (verb and `*Uri` methods, `request`/`requestUri`/`fetch`/`download` with `Options(method:)`, base URLs from `BaseOptions`), dart:io `HttpClient`, and Retrofit `@RestApi` interfaces read from their annotations.
- Wrappers and URL helpers are found automatically: extension methods, custom clients, builder functions with several returns, conditionals, `??`, switch expressions, and loops or callbacks over constant lists, sets and maps.
- `// api_atlas: ignore` on a call's line, or on the line above it, leaves the call out.
- Workspaces: pub workspaces, melos, path dependencies, and `include_packages` in `api_atlas.yaml`, which also takes `exclude_hosts` and `exclude_paths`.
- Linked analyzer summaries are cached on disk in `~/.cache/api_atlas` (`API_ATLAS_CACHE`), so warm scans of a 536-file app take 2.7 s and 0.75 GB.
- A composite GitHub Action that keeps one comment on each pull request up to date.
