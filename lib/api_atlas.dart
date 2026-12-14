/// Lists every backend call a Flutter or Dart app makes, by reading its source.
///
/// [loadWorkspace] finds the packages to read and [scan] reads them into an
/// [Inventory]. From there: [InventoryDiff.between] compares two inventories
/// ([scanAtRef] scans one as it was at a git ref), [checkContract] and
/// [checkGraphql] check one against an OpenAPI spec or a GraphQL schema, and
/// [lint] finds risky calls. A [ScanCache] keeps finished scans on disk.
///
/// [renderListing], [renderHosts] and [renderDiffText] are the commands' own
/// text output for a person at a terminal, styled by a [Style]: colour when
/// the terminal takes it, lines cut to its width.
library;

export 'src/cache/scan_cache.dart' show ScanCache, cacheRoot;
export 'src/check/contract.dart' show ContractReport, MethodMismatch, checkContract;
export 'src/check/graphql_contract.dart' show GraphqlReport, UnknownField, checkGraphql;
export 'src/check/graphql_schema.dart' show GraphqlSchema;
export 'src/check/openapi.dart' show OpenApiSpec, SpecException, SpecOperation;
export 'src/diff/base_ref.dart' show scanAtRef;
export 'src/diff/diff.dart' show InventoryDiff, describeDocumentChange;
export 'src/diff/render.dart' show renderDiffMarkdown, renderDiffText;
export 'src/inventory/inventory.dart';
export 'src/inventory/operation.dart';
export 'src/lint/lint.dart' show Finding, Severity, buildDepth, lint;
export 'src/out/hosts.dart' show renderHosts;
export 'src/out/listing.dart' show renderListing;
export 'src/out/style.dart' show Style;
export 'src/out/summary.dart' show summaryLine;
export 'src/scan.dart' show scan;
export 'src/workspace/config.dart';
export 'src/workspace/loader.dart' show loadWorkspace;
export 'src/workspace/workspace.dart';
