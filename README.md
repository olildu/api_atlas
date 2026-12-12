# api_atlas

Reads a Flutter or Dart app's source and lists every backend call it can make: HTTP method, path template, base URL, the line it's sent from, and the wrappers it goes through. Wrappers and URL helpers are found automatically; there's nothing to configure.

Not released yet. `list` works today; `diff`, `check --openapi` and the GitHub Action are the next milestones (see `docs/handoff-api-atlas.md`).

```
$ api_atlas list ~/src/lichess-mobile
GET     /api/account                     lib/src/model/account/account_repository.dart:34      Aggregator.readJson
POST    /api/challenge/{id}/decline      lib/src/model/challenge/challenge_repository.dart:73  ClientExtension.postRead
POST    /api/rel/block/{userId}          lib/src/model/relation/relation_repository.dart:52    ClientExtension.postRead
...

138 operations · 4 unresolved · 31 wrappers · 536 files (515 resolved) · 2.7 s
```

## Usage

```
dart pub global activate --source path .
api_atlas list [path] [--json | --md] [-o file]
```

The project has to be resolved already (`flutter pub get` or `dart pub get`); api_atlas never runs pub, builds the app or makes network calls. It analyzes with the SDK it runs on, or, as a compiled binary, with `DART_SDK`, the project's Flutter SDK, or the `dart` on `PATH`.

Linked library summaries are cached in `~/.cache/api_atlas` (`API_ATLAS_CACHE` to move it). The first scan of a Flutter project links the framework once; later scans reuse it. Cache that folder in CI.

Optional `api_atlas.yaml` next to the pubspec:

```yaml
include_packages: [shared_api]        # git or hosted packages to scan with the app
exclude_hosts: [www.google-analytics.com]
exclude_paths: ['lib/generated/**']
```

## Accuracy

Measured against hand-labelled call lists for four public apps, see `benchmark/`:

| App | Calls through | Recall | Precision |
|---|---|---|---|
| Lichess mobile, 536 files | package:http behind extensions, a custom client, a batching layer | 100% (139/139) | 99.3% |
| Paperless Mobile | Dio, a CRUD mixin whose path comes from a getter seven classes override | 100% (80/80) | 98.8% |
| Superkauf | Retrofit, 10 `@RestApi` interfaces | 100% (45/45) | 100% |
| Compass, 100 files | dart:io HttpClient behind an ApiClient | 100% (9/9) | 100% |

The extras are calls whose URL comes from a server response or the retry of a failed request; they are listed as unresolved with the code that builds the URL, never dropped.

Speed, Lichess on an M-series Mac with the compiled binary: 2.7 s and 0.75 GB with a warm cache, 9 s and 2.1 GB on the first run.

## Layout

- `lib/src/flow/`: the engine. Each resolved file is reduced to call sites, URL builders and variable values; the solver finds wrappers and turns call sites into operations.
- `lib/src/clients/`: the client APIs that actually send requests (package:http, Dio, dart:io).
- `lib/src/workspace/`: package discovery (pub workspaces, melos, path dependencies), config and SDK lookup.
- `lib/src/out/`, `lib/src/cli/`: output formats and the command line.
- `test/fixtures/`: one small package per pattern, each with the operations it must produce.
- `benchmark/`: the accuracy runner and hand-labelled expected lists.
- `spikes/api_atlas_spike/`: the original feasibility prototype.
