import 'package:api_atlas/src/cli/docs.dart';

import 'extract.dart';

const regenerateCommand = 'dart run tool/docs.dart';

/// The reader fields [docs] leaves blank. Every top-level command's section
/// opens with them, so each must be written.
List<String> missingReaderFields(CommandDocs docs) => [
  for (final (field, text) in [
    ('title', docs.title),
    ('plain', docs.plain),
    ('why', docs.why),
    ('example', docs.example),
    ('exampleOutput', docs.exampleOutput),
  ])
    if (text.trim().isEmpty) field,
];

/// One line per top-level command that lacks reader fields.
List<String> readerGaps(DocReference reference) => [
  for (final command in reference.commands)
    if (command.docs case final docs? when missingReaderFields(docs).isNotEmpty)
      '${reference.executable} ${command.name}: missing ${missingReaderFields(docs).join(', ')} '
          'in the CommandDocs of ${command.className}.'
    else if (command.docs == null)
      '${reference.executable} ${command.name}: no docs. Implement Documented in ${command.className}.',
];

/// Problems with the docs as committed, one per line, or an empty list.
///
/// [committedMarkdown] is the checked-in `doc/commands.md` (null when missing)
/// and [generatedMarkdown] what the generator produces from the CLI now.
List<String> docsProblems(
  DocReference reference, {
  required String? committedMarkdown,
  required String generatedMarkdown,
}) => [
  ...readerGaps(reference),
  if (committedMarkdown == null)
    'doc/commands.md is missing. Run `$regenerateCommand` to write it.'
  else if (committedMarkdown != generatedMarkdown)
    'doc/commands.md is stale: the CLI or its CommandDocs changed. Run `$regenerateCommand` and commit the result.',
];
