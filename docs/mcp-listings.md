# MCP directory listings

Ready-to-paste text for listing `api_atlas mcp`. Nothing here has been submitted. Update the version numbers before each submission.

## Shared text

**Name:** api_atlas

**Short description (under 100 characters):**
Every backend call a Flutter or Dart app makes, REST and GraphQL, read from its source code.

**Long description:**
api_atlas reads a Flutter or Dart project's source and lists every backend call it can make: HTTP method, path template, base URL, the file and line it's sent from, and the wrappers it goes through. GraphQL operations are listed by type and name. Wrappers, Dio base URLs, Retrofit interfaces and URL helpers are followed with no configuration. The MCP server lets an agent ask who uses an endpoint or GraphQL field before a backend change, what a branch changes on the wire, whether the calls match an OpenAPI spec or GraphQL schema, and which screens lead to which calls. It runs locally on stdio, reads only the project on disk, and makes no network calls. Each project is scanned once and scanned again only when a Dart file changes.

**Install:**

```bash
dart pub global activate api_atlas
```

The project must be resolved (`flutter pub get` or `dart pub get`). `~/.pub-cache/bin` must be on `PATH`.

**Client config:**

```json
{
  "mcpServers": {
    "api_atlas": {
      "command": "api_atlas",
      "args": ["mcp"]
    }
  }
}
```

Claude Code: `claude mcp add api_atlas -- api_atlas mcp`

**Tools:**

| Tool | What it answers |
|---|---|
| `list_calls` | Every REST and GraphQL call, filterable by text or kind |
| `call_details` | Wrapper chain, enclosing member and runtime URL code for one location |
| `usage` | Who calls an endpoint or selects a GraphQL field |
| `diff` | Calls added, changed or removed since a git ref |
| `check` | Calls the OpenAPI spec or GraphQL schema doesn't serve |
| `screens` | Which screens lead to which calls |
| `lint` | Calls in `build`, calls in loops, plain http, dev hosts, secrets in URLs |
| `privacy` | Hosts by vendor and data-collecting SDKs, for store privacy forms |
| `hosts` | Every host, busiest first |
| `export` | `.http` file, Postman collection or Dart `MockClient` |

Every tool takes `path`, the project folder.

**Links:** repository https://github.com/olildu/api_atlas · docs https://olildu.github.io/api_atlas/docs/ · pub.dev https://pub.dev/packages/api_atlas

**License:** BSD-3-Clause · **Category:** developer tools · **Tags:** flutter, dart, api, graphql, openapi, static-analysis

## Official MCP registry (registry.modelcontextprotocol.io)

`server.json` at the repository root is the entry. The registry has no package type for pub.dev: the supported ones are npm, PyPI, NuGet, Cargo, OCI images and MCPB bundles. So the entry has no `packages` and no `remotes`, only a `websiteUrl` that points at the README's install section. The registry accepts that ("provide a package, a remote endpoint, or a websiteUrl with setup information"). Clients that install from `packages` won't offer one-click install; they show the entry and link to the instructions.

The name `io.github.olildu/api_atlas` is verified by logging in as the `olildu` GitHub account:

```bash
brew install mcp-publisher          # or download from github.com/modelcontextprotocol/registry/releases
mcp-publisher login github
mcp-publisher publish               # reads ./server.json
```

Bump `version` in `server.json` with each release; the registry rejects a version it already has.

To get one-click install later, publish an MCPB bundle (`api_atlas.mcpb`, the compiled binaries plus a manifest) on each GitHub release and add it under `packages` with `"registryType": "mcpb"`, its download URL and `fileSha256`. The compiled binary needs a Dart SDK on the machine to analyze, so the bundle would still not work on a machine without one.

## mcp.so

Submit at https://mcp.so/submit (GitHub sign-in).

- **Type:** MCP Server
- **Name:** api_atlas
- **URL:** https://github.com/olildu/api_atlas
- **Description:** the long description above
- **Server config:** the client config JSON above

## Smithery

Smithery runs hosted servers from a container, or lists servers that run on the user's machine. api_atlas has to read the user's source tree, so a hosted copy is no use: list it as a local stdio server.

- **Repository:** https://github.com/olildu/api_atlas
- **Display name:** api_atlas
- **Description:** the short description above
- **Transport:** stdio, command `api_atlas`, args `["mcp"]`, no configuration or secrets
- **Install note:** "Requires the Dart SDK. Install with `dart pub global activate api_atlas`; run `flutter pub get` in the project first."

If the form insists on a `smithery.yaml` and a Dockerfile, stop there: a container can't see the user's project, so the listing would not work.

## Glama

Glama indexes public GitHub MCP servers and also takes submissions at https://glama.ai/mcp/servers (Add Server, then the repository URL).

- **Repository:** https://github.com/olildu/api_atlas
- **Description:** the short description above
- **Install / config:** the install command and client config above

To claim the listing, Glama reads a `glama.json` at the repository root. Adding it is a repository change, so it isn't committed yet:

```json
{
  "$schema": "https://glama.ai/mcp/schemas/server.json",
  "maintainers": ["olildu"]
}
```

Glama's checks try to start the server in a container. That needs a Dart SDK and a resolved project, so expect its "can start" badge to fail unless a Dockerfile is added for it.
