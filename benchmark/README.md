# Benchmark

Measures recall, precision, time and peak memory of `scan()` against public apps whose every
backend request site was labelled by hand in `expected/`. The latest run of each app is in
`results.json`; the docs site renders its benchmark section from that file.

| App | Repository | Commit | Calls through |
|---|---|---|---|
| `lichess` | lichess-org/mobile | c1406f4 | package:http behind extensions, a custom client, a batching layer |
| `paperless` | astubenbord/paperless-mobile | b95e2e1 | Dio, a CRUD mixin whose path comes from an overridden getter |
| `superkauf` | Padi142/superkauf | aa093c0 | Retrofit `@RestApi` interfaces |
| `compass` | flutter/samples, `compass_app/app` | 6e54d90 | dart:io HttpClient |
| `beacon` | CCExtractor/beacon | cf76f80 | graphql_flutter `GraphQLClient` query/mutate/subscribe, package:http |
| `codersgym` | GouravShDev/codersgym | 712be90 | graphql_flutter behind a request object, Dio behind a NetworkService |
| `kurumi` | subrotokumar/kurumi | db46a82 | ferry `client.request` and ferry_flutter `Operation`, Dio, package:http |

## Corpus

Check each app out into `benchmark/corpus/` (gitignored), one at a time, and delete it when its
run is recorded. Every app was resolved with Flutter 3.50.2 (Dart 3.14). `--filter=blob:none`
keeps the clones small.

```sh
mkdir -p benchmark/corpus && cd benchmark/corpus
```

Lichess:

```sh
git clone --filter=blob:none https://github.com/lichess-org/mobile lichess
git -C lichess checkout c1406f4
(cd lichess && flutter pub get)
```

Paperless Mobile:

```sh
git clone --filter=blob:none https://github.com/astubenbord/paperless-mobile paperless
git -C paperless checkout b95e2e1
(cd paperless && flutter pub get)
```

Superkauf (generated `*.g.dart` committed, so no build_runner):

```sh
git clone --filter=blob:none https://github.com/Padi142/superkauf superkauf
git -C superkauf checkout aa093c0
(cd superkauf && flutter pub get)
```

Compass. `compass_app/app` is a member of the samples pub workspace; detach it before resolving
by removing `resolution: workspace` and the `analysis_defaults` path dependency:

```sh
git clone --filter=blob:none --no-checkout https://github.com/flutter/samples samples
git -C samples sparse-checkout set compass_app
git -C samples checkout 6e54d90
cd samples/compass_app/app
sed -i '' -e '/^resolution: workspace$/d' -e '/^  analysis_defaults:$/,/analysis_defaults$/d' pubspec.yaml
flutter pub get
cd ../../..
```

Beacon. Its dev dependencies `freezed ^2.5.2` and `test ^1.16.5` no longer resolve together, so
drop `test` (nothing under `lib/` uses it):

```sh
git clone --filter=blob:none https://github.com/CCExtractor/beacon beacon
git -C beacon checkout cf76f80
sed -i '' -e '/^  test: \^1.16.5$/d' beacon/pubspec.yaml
(cd beacon && flutter pub get)
```

Codersgym:

```sh
git clone --filter=blob:none https://github.com/GouravShDev/codersgym codersgym
git -C codersgym checkout 712be90
(cd codersgym && flutter pub get)
```

Kurumi. Its GraphQL documents and ferry's generated request classes are in a separate package,
subrotokumar/anilist, that kurumi depends on by path at `../anilist`, so clone both side by side:

```sh
git clone --filter=blob:none https://github.com/subrotokumar/kurumi kurumi
git -C kurumi checkout db46a82
git clone --filter=blob:none https://github.com/subrotokumar/anilist anilist
git -C anilist checkout 723c504
(cd kurumi && flutter pub get)
```

`flutter pub get` also rewrites `analysis_options.yaml` (adds build/platform excludes); leave it.
The `sed -i ''` lines are for macOS; drop the `''` on Linux. The scanner itself only reads
`.dart_tool/package_config.json`.

## Running

```sh
dart run benchmark/recall.dart benchmark/corpus/lichess benchmark/expected/lichess.txt
```

It prints recall, precision, unresolved operations, wall time and peak RSS, then every miss, every
extra, and the misses whose call was found at another line. The expected file's name is the app's
name in `results.json`.

To record a run, compile the script and run it twice per app against an empty summary cache: the
first run is the cold time, the second the warm one. A cold run refuses to start unless
`API_ATLAS_CACHE` is an empty folder.

```sh
dart compile exe benchmark/recall.dart -o build/recall
export API_ATLAS_CACHE=$(mktemp -d)
build/recall benchmark/corpus/kurumi benchmark/expected/kurumi.txt --record benchmark/results.json --run cold
build/recall benchmark/corpus/kurumi benchmark/expected/kurumi.txt --record benchmark/results.json --run warm
rm -rf "$API_ATLAS_CACHE" benchmark/corpus/kurumi benchmark/corpus/anilist
```

The app paths are `benchmark/corpus/samples/compass_app/app` for compass and
`benchmark/corpus/<app>` for the others. `--record` replaces the app's entry (commit, counts,
misses, extras) and keeps the other timing when the commit hasn't changed. Then rebuild the docs
with `dart run tool/docs.dart`; `dart run tool/docs.dart --check` fails when an expected file has
a different number of entries than the run recorded for it.

## Expected files

One operation per line: `METHOD /path/{param}  lib/file.dart:LINE`. GraphQL operations are
`QUERY|MUTATION|SUBSCRIPTION name  lib/file.dart:LINE`, with the operation name, or the top-level
fields joined with commas for an anonymous one. `#` starts a comment.

- Labels come from reading the app's source, not from api_atlas's output.
- Parameter names are ignored when matching, so `{id}` and `{gameId}` are equal.
- With a location, each line must be matched by its own operation at that place (within two
  lines), so the same endpoint called from three sites counts three times.
- A call made through a wrapper is labelled where the wrapper is called. Each file's header names
  the wrappers.
- A request object whose URL or document is fixed when it's built is labelled where it's built,
  and one built and returned by a factory (`static Req daily() => Req(...)`) where the factory is
  called.
- Calls to other hosts are written host-qualified (`https://host/path`) and marked `# external`.
- `?` as the path is a URL that can't be known statically; any operation with that method at that
  location matches it.
- Sites deliberately left out (websockets, links only opened in a browser or shared, images loaded
  by widgets, code nothing calls) are listed in a comment block at the end of each file with the
  reason.
