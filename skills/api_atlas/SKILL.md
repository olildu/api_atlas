---
name: api_atlas
description: Lists every backend call (REST and GraphQL) a Flutter or Dart app makes, by reading its source, with method, URL, file:line and the wrapper it goes through. Use in a Flutter/Dart project before changing an API client, repository or service class; before removing or renaming an endpoint or a GraphQL field ("is GET /users/{id} or User.email still used?"); when reviewing a pull request that touches networking code; to answer "what does this app call", "where is X called" or "which screen calls X"; when filling Google Play's Data safety or Apple's privacy form; and after adding a backend call, to confirm it is found and matches the OpenAPI spec. Faster and more complete than grepping for URLs, because it follows wrappers, base URLs and string building.
---

# api_atlas

`api_atlas` reads a Flutter or Dart project and prints every request it can send. It follows wrapper classes, Dio base URLs, Retrofit interfaces, URL helpers and GraphQL documents, so a call written as `_api.get('/v1/orders/$id')` shows up as `GET https://api.example.com/v1/orders/{id}`. Grep finds the string; api_atlas finds the call.

## Setup

```bash
api_atlas --version || dart pub global activate api_atlas
```

`~/.pub-cache/bin` must be on `PATH`. The project must be resolved first: run `flutter pub get` (or `dart pub get`) in it if `.dart_tool/package_config.json` is missing. api_atlas never runs pub, builds the app or touches the network.

If the `api_atlas` MCP server is connected, its tools (`list_calls`, `call_details`, `usage`, `diff`, `check`, `screens`, `lint`, `privacy`, `hosts`, `export`) answer the same questions and keep the scan warm between questions. Pass the project folder as `path`.

## Which command

| Question | Command |
|---|---|
| What does this app call? | `api_atlas list` (add `--hosts` for one line per host) |
| Where is `/orders` called? | `api_atlas list --json`, filter on `path` |
| Is `GET /users/{id}` / `User.email` still used? Can I remove it? | `api_atlas usage 'GET /users/{id}'`, `api_atlas usage User.email` |
| What did this branch or PR change on the wire? | `api_atlas diff origin/main` |
| Does the app match the backend spec? | `api_atlas check --openapi openapi.yaml` or `--graphql-schema schema.graphql` |
| Which screen triggers this call? | `api_atlas screens` |
| Any networking mistakes (calls in `build`, loops, `http://`, staging hosts, secrets in URLs)? | `api_atlas lint` |
| Which hosts and tracking SDKs, for a store privacy form? | `api_atlas privacy --md` |
| Requests to try by hand, or a mock for tests | `api_atlas export --format http` / `postman` / `mock` |

Every command takes the project folder as an optional `[path]` (default `.`). Add `--json` when you will read the result in code; the terminal format is for people.

## Reading the output

Plain `list`, piped, is one call per line: method, full URL, `file:line`, the outermost wrapper.

```
POST  https://api.example.com/v1/orders       lib/orders_api.dart:20  ApiClient.post
GET   https://api.example.com/v1/orders/{id}  lib/orders_api.dart:18  ApiClient.get
```

`list --json` has a `schema` number and an `operations` array. Per operation:

- `method`: HTTP method, or `QUERY` / `MUTATION` / `SUBSCRIPTION` for GraphQL; `?` if unknown.
- `path`: the path template (`/v1/orders/{id}`); for GraphQL, the operation name. `{name}` marks a value only known at runtime.
- `baseUrl`, `location` (`path`, `line`, `column`), `enclosing` (the method that sends it), `via` (the wrapper chain, innermost last).
- `confidence`: `resolved`, `inferred` (a wrapper was assumed to pass the URL through), or `heuristic` (the URL is only known at runtime; `expression` holds the code that builds it).
- GraphQL only: `fields` (top-level fields) and `document`. `query` lists query-string keys.

Edit the code at `location`, not at the wrapper: the wrapper is shared by many calls.

## Examples

From the repository's `example/` app (an `ApiClient` wrapper around Dio).

**"Where is the order endpoint called, and through what?"**

```
$ api_atlas list --json | jq -c '.operations[] | select(.path | startswith("/v1/orders/")) | {enclosing, via, location}'
{"enclosing":"OrdersRepository.order","via":["ApiClient.get"],"location":{"path":"lib/orders_api.dart","line":18,"column":49}}
```

Change `OrdersRepository.order` at `lib/orders_api.dart:18`, not `ApiClient.get`.

**"The backend wants to drop `DELETE /v1/orders/{id}`. Does the app use it?"**

```
$ api_atlas usage 'DELETE /v1/orders/{id}'
DELETE /v1/orders/{id}  not used
$ api_atlas usage 'GET /v1/orders/{id}'
GET /v1/orders/{id}  1 operation from 1 place

  GET  https://api.example.com/v1/orders/{id}
      lib/orders_api.dart:18  via ApiClient.get
```

Exit code 1 means nothing uses it. Shipped app versions still call what they called: add `--refs v1.4,v1.5` to check release tags too. For GraphQL fields (`User.email`), pass `--graphql-schema` to match the type exactly; without it any field with that name matches.

**"What does my branch change on the wire?"** (after moving a call to `/v2` and adding a cancel call)

```
$ api_atlas diff main
Added
  POST https://api.example.com/v1/orders/{id}/cancel  lib/orders_api.dart:20

Changed
  GET https://api.example.com/v1/orders/{id} -> GET https://api.example.com/v2/orders/{id}  lib/orders_api.dart:18

1 added · 1 changed
```

Put this in a PR description, and check each added call exists on the backend with `api_atlas check --openapi <spec>` (exit 1 when the app calls something the spec lacks).

**"Which screen sends this call?"** (from `test/fixtures/screens`, an app with Blocs)

```
$ api_atlas screens
OrdersScreen  orders/orders_screen.dart  2
  GET     https://api.example.com/v1/orders       orders/order_repository.dart:15  OrdersBloc > OrdersBloc._onLoad > HttpOrderRepository.all
  DELETE  https://api.example.com/v1/orders/{id}  orders/order_repository.dart:18  OrdersBloc > HttpOrderRepository.cancel
```

The last column is the path from the screen down to the call.

## Pitfalls

- **Not resolved.** `No .dart_tool/package_config.json in ...` (exit 66) means pub get has not run there. Run it, then scan again.
- **`?` rows.** A call marked `?` (`confidence: heuristic`) has a URL only known at runtime, for example read from a server response. It is listed, not dropped: read its `expression` and the code at `location` before saying a call is unused. `usage` reports "N GraphQL operations not read in full" when this could hide a match.
- **Shared packages.** Calls in a path dependency or workspace package are found on their own. A git or hosted package (a shared API client in another repo) is only scanned when named in `api_atlas.yaml` next to the pubspec: `include_packages: [shared_api]`.
- **Ignored calls.** `// api_atlas: ignore` on or above a line hides that call on purpose.
- **Compiled binary.** A standalone `api_atlas` binary needs `dart` on `PATH` (or `DART_SDK`) to analyze; `dart pub global activate` installs avoid this.

Docs: https://olildu.github.io/api_atlas/docs/ · command reference: https://github.com/olildu/api_atlas/blob/main/doc/commands.md
