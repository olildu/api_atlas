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
