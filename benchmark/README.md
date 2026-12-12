# Benchmark

Measures recall, precision, time and peak memory of `scan()` against apps whose every HTTP
request site was labelled by hand in `expected/`.

## Corpus

Check the apps out into `benchmark/corpus/` (gitignored) at the pinned commits:

```sh
mkdir -p benchmark/corpus && cd benchmark/corpus

git clone https://github.com/lichess-org/mobile lichess
git -C lichess checkout c1406f4
(cd lichess && flutter pub get)

git clone https://github.com/flutter/samples samples
git -C samples checkout 6e54d90
```

`compass_app/app` is a member of the samples pub workspace. Detach it before resolving: in
`samples/compass_app/app/pubspec.yaml` remove `resolution: workspace` and the `analysis_defaults`
path dependency, then run `flutter pub get` in that folder.

Superkauf (Retrofit `@RestApi` interfaces, generated `*.g.dart` committed, so no build_runner):

```sh
git clone https://github.com/Padi142/superkauf superkauf
git -C superkauf checkout aa093c0
(cd superkauf && flutter pub get)   # resolved with Flutter 3.50.2 / Dart 3.14
```

`flutter pub get` also rewrites `analysis_options.yaml` (adds build/platform excludes); leave it.

All need a Flutter SDK new enough for their `environment` constraints. The scanner itself only
reads `.dart_tool/package_config.json`.

## Running

```sh
dart run benchmark/recall.dart benchmark/corpus/samples/compass_app/app benchmark/expected/compass.txt
dart run benchmark/recall.dart benchmark/corpus/lichess benchmark/expected/lichess.txt
dart run benchmark/recall.dart benchmark/corpus/superkauf benchmark/expected/superkauf.txt
```

It prints recall, precision, unresolved operations, wall time and peak RSS, then every miss and
every extra.

## Expected files

One operation per line: `METHOD /path/{param}  lib/file.dart:LINE`. `#` starts a comment.

- Parameter names are ignored when matching, so `{id}` and `{gameId}` are equal.
- With a location, each line must be matched by its own operation at that place (within two
  lines), so the same endpoint called from three sites counts three times.
- Calls to other hosts are written host-qualified (`https://host/path`) and marked `# external`.
- `?` as the path is a URL that can't be known statically; any operation with that method at that
  location matches it.
- Sites deliberately left out (websockets, links only opened in a browser or shared) are listed
  in a comment block at the end of each file with the reason.
