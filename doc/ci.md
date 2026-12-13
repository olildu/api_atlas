# api_atlas in CI and git hooks

Recipes for running api_atlas on every pull request and every commit. On GitHub, the [GitHub Action](../README.md#github-action) does all of this in one step and comments on the pull request; the recipes below are for other CIs, or for GitHub without the action.

Each CI recipe does the same five things:

1. Checks out the code and fetches the base branch, so `diff` has something to compare with.
2. Resolves the app with `flutter pub get`. api_atlas reads `.dart_tool/package_config.json` and doesn't run pub itself.
3. Installs api_atlas with `dart pub global activate api_atlas` and puts the pub cache's `bin` folder on the `PATH`.
4. Restores `~/.cache/api_atlas`, the scan cache. The first scan of a Flutter app links the Flutter framework and takes a few seconds; with the cache, a rerun on code that didn't change reads the saved scan in well under a second, and `diff` reuses the scan of the base commit. A fresh clone gives every file a new modification time, so files are compared by content, which still hits the cache.
5. Runs the checks:

```
api_atlas lint --fail-on warning
api_atlas diff origin/main --fail-on-change
api_atlas check --openapi backend/openapi.yaml
```

`lint` fails the job on a warning or an error, such as a staging host or a secret in a URL. `diff` fails it when the pull request adds, changes or removes a backend call; drop `--fail-on-change` to only print the list, or add `--md -o api-changes.md` for a Markdown table to post. `check` fails when the app calls something the spec doesn't serve; leave it out if there is no spec. The exit codes of each command are in the [command reference](commands.md): [`lint`](commands.md#cmd-lint), [`diff`](commands.md#cmd-diff), [`check`](commands.md#cmd-check).

If the app is not at the root of the repository, pass its folder after the arguments: `api_atlas lint --fail-on warning app`.

## GitHub Actions

Without the action, as plain steps:

```yaml
name: api_atlas
on: pull_request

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
      - run: |
          dart pub global activate api_atlas
          echo "${PUB_CACHE:-$HOME/.pub-cache}/bin" >> "$GITHUB_PATH"
      - uses: actions/cache@v4
        with:
          path: ~/.cache/api_atlas
          key: api_atlas-${{ runner.os }}-${{ github.sha }}
          restore-keys: api_atlas-${{ runner.os }}-
      - run: api_atlas lint --fail-on warning --format github
      - run: api_atlas diff origin/${{ github.base_ref }} --fail-on-change
      - run: api_atlas check --openapi backend/openapi.yaml
```

`--format github` shows each lint finding on the line it's about in the pull request's diff. `fetch-depth: 0` fetches every branch, so `origin/<base>` exists. The cache key changes on every commit, so each run saves what it scanned and the next one starts from the newest entry.

## GitLab CI

In `.gitlab-ci.yml`, for merge request pipelines:

```yaml
api_atlas:
  image: ghcr.io/cirruslabs/flutter:stable
  rules:
    - if: $CI_PIPELINE_SOURCE == "merge_request_event"
  variables:
    API_ATLAS_CACHE: $CI_PROJECT_DIR/.cache/api_atlas
  cache:
    key: api_atlas
    paths:
      - .cache/api_atlas
  script:
    - git fetch --no-tags origin "+refs/heads/${CI_MERGE_REQUEST_TARGET_BRANCH_NAME}:refs/remotes/origin/${CI_MERGE_REQUEST_TARGET_BRANCH_NAME}"
    - flutter pub get
    - dart pub global activate api_atlas
    - export PATH="$PATH:${PUB_CACHE:-$HOME/.pub-cache}/bin"
    - api_atlas lint --fail-on warning
    - api_atlas diff "origin/$CI_MERGE_REQUEST_TARGET_BRANCH_NAME" --fail-on-change
    - api_atlas check --openapi backend/openapi.yaml
```

GitLab only caches paths inside the project, so `API_ATLAS_CACHE` moves the scan cache there. The clone is shallow by default; `diff` compares with the tip of the base branch, so fetching that one branch is enough. Any image with Flutter works in place of `cirruslabs/flutter`.

## Codemagic

In `codemagic.yaml`:

```yaml
workflows:
  api_atlas:
    name: api_atlas
    instance_type: linux_x2
    environment:
      flutter: stable
    triggering:
      events:
        - pull_request
    cache:
      cache_paths:
        - $HOME/.cache/api_atlas
    scripts:
      - name: Resolve
        script: flutter pub get
      - name: Install api_atlas
        script: |
          dart pub global activate api_atlas
          echo "PATH=$PATH:${PUB_CACHE:-$HOME/.pub-cache}/bin" >> $CM_ENV
      - name: api_atlas
        script: |
          git fetch --no-tags origin "+refs/heads/${CM_PULL_REQUEST_DEST}:refs/remotes/origin/${CM_PULL_REQUEST_DEST}"
          api_atlas lint --fail-on warning
          api_atlas diff "origin/$CM_PULL_REQUEST_DEST" --fail-on-change
          api_atlas check --openapi backend/openapi.yaml
```

`CM_PULL_REQUEST_DEST` is the branch the pull request goes into. Variables written to `$CM_ENV` are set for the later scripts.

## Bitrise

In `bitrise.yml`, after the `git-clone` and `flutter-installer` steps:

```yaml
- restore-cache@2:
    inputs:
      - key: |-
          api_atlas-{{ .OS }}-{{ .Arch }}-{{ .CommitHash }}
          api_atlas-{{ .OS }}-{{ .Arch }}-
- script@1:
    title: api_atlas
    inputs:
      - content: |-
          #!/usr/bin/env bash
          set -euo pipefail
          git fetch --no-tags origin "+refs/heads/${BITRISEIO_GIT_BRANCH_DEST}:refs/remotes/origin/${BITRISEIO_GIT_BRANCH_DEST}"
          flutter pub get
          dart pub global activate api_atlas
          export PATH="$PATH:${PUB_CACHE:-$HOME/.pub-cache}/bin"
          api_atlas lint --fail-on warning
          api_atlas diff "origin/$BITRISEIO_GIT_BRANCH_DEST" --fail-on-change
          api_atlas check --openapi backend/openapi.yaml
- save-cache@1:
    is_always_run: true
    inputs:
      - key: api_atlas-{{ .OS }}-{{ .Arch }}-{{ .CommitHash }}
      - paths: ~/.cache/api_atlas
```

`BITRISEIO_GIT_BRANCH_DEST` is set on pull request builds only. The second cache key is a fallback: with no entry for this commit, the newest one for the machine type is restored.

## Pre-commit hooks

For the [pre-commit](https://pre-commit.com) framework, install api_atlas once with `dart pub global activate api_atlas` and add to `.pre-commit-config.yaml`:

```yaml
repos:
  - repo: https://github.com/olildu/api_atlas
    rev: main  # pin a release tag with `pre-commit autoupdate`
    hooks:
      - id: api_atlas-lint
      # - id: api_atlas-diff
```

Both hooks run only when a `.dart` file is staged, and scan the project at the root of the repository. For an app in a subfolder, add `args: [app]` under the hook.

- `api_atlas-lint` runs `api_atlas lint --fail-on error`: the commit fails on a plain-HTTP host or a secret in a URL.
- `api_atlas-diff`, opt-in, runs `api_atlas diff HEAD --fail-on-change`: the commit fails when it adds, changes or removes a backend call, and the calls are listed. pre-commit sets unstaged changes aside while hooks run, so the list is what the commit changes. Commit again with `SKIP=api_atlas-diff git commit` once you have read it.

On a warm cache each hook takes well under a second. The first run on a Flutter app takes a few seconds more while it links the framework.

### Lefthook

[Lefthook](https://github.com/evilmartians/lefthook) has no hook repository to point at; paste this into `lefthook.yml`:

```yaml
pre-commit:
  commands:
    api_atlas-lint:
      glob: "*.dart"
      run: api_atlas lint --fail-on error
    api_atlas-diff:
      glob: "*.dart"
      run: api_atlas diff HEAD --fail-on-change
```

Lefthook doesn't set unstaged changes aside, so `diff` also lists calls changed in files you haven't staged. Skip a command once with `LEFTHOOK_EXCLUDE=api_atlas-diff git commit`.
