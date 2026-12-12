# api_atlas

A planned Dart tool that reads a Flutter or Dart app's source and lists every backend call it can make (HTTP method, path template, base URL, call site and wrapper chain), then diffs that list on each pull request and checks it against the backend's OpenAPI spec.

Not released yet.

- `docs/handoff-api-atlas.md`: the spec. Scope, design, milestones, and the milestone 0.5 research and benchmark results.
- `spikes/api_atlas_spike/`: the feasibility prototype. Run `dart pub get`, then `dart run bin/spike.dart <app root> [endpoint substring to trace]`. Needs Dart 3.13 or later (package:analyzer 14).
