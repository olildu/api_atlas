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

Measured against hand-labelled call lists, see `benchmark/`:

| App | Recall | Precision | Warm scan | Cold scan |
|---|---|---|---|---|
| Lichess mobile, 536 files | 97.1% (135/139) | 97.8% | 2.7 s, 0.75 GB | 9 s, 2.1 GB |
| Compass, 100 files | 100% (9/9) | 100% | under 1 s, 0.1 GB | |

Compiled binary on an M-series Mac. "Cold" is the first run with an empty summary cache.

## Layout

- `lib/src/flow/`: the engine. Each resolved file is reduced to call sites, URL builders and variable values; the solver finds wrappers and turns call sites into operations.
- `lib/src/clients/`: the client APIs that actually send requests (package:http, Dio, dart:io).
- `lib/src/workspace/`: package discovery (pub workspaces, melos, path dependencies), config and SDK lookup.
- `lib/src/out/`, `lib/src/cli/`: output formats and the command line.
- `test/fixtures/`: one small package per pattern, each with the operations it must produce.
- `benchmark/`: the accuracy runner and hand-labelled expected lists.
- `spikes/api_atlas_spike/`: the original feasibility prototype.
