import 'dart:convert';

import 'benchmark.dart';
import 'extract.dart';
import 'markdown.dart';
import 'sources.dart';

/// Fills the page template's `{{slots}}` with the parts generated from the
/// CLI, `action.yml`, the README and the benchmark results. Throws when a
/// slot has no value or a value has no slot, so the template and the
/// generator stay in step.
String renderDocsPage({
  required String template,
  required DocReference reference,
  required String readme,
  required String actionYaml,
  required String benchmarkResults,
  required String version,
}) {
  final slots = {
    'version': escape(version),
    'commands-nav': [
      for (final command in reference.commands)
        '<li><a href="#${command.id}">${escape('${reference.executable} ${command.name}')}</a></li>',
    ].join('\n'),
    'global-options': optionsTable(reference.globalOptions),
    'commands': [for (final command in reference.commands) commandSection(reference, command)].join('\n'),
    'action-inputs': _actionInputs(parseActionFields(actionYaml, 'inputs')),
    'action-outputs': table(
      ['Output', 'Description'],
      [
        for (final output in parseActionFields(actionYaml, 'outputs'))
          ['<code>${escape(output.name)}</code>', inline(output.description)],
      ],
    ),
    'action-workflow': codeBlock(fencedBlock(markdownSection(readme, 'GitHub Action'), 'yaml'), label: 'Workflow'),
    'accuracy': markdownBlocks(markdownSection(readme, 'Accuracy')),
    'benchmark': benchmarkSection(parseBenchmark(benchmarkResults)),
  };
  final used = <String>{};
  final page = template.replaceAllMapped(RegExp(r'\{\{([a-z-]+)\}\}'), (match) {
    final name = match[1]!;
    used.add(name);
    return slots[name] ?? (throw StateError('The docs template has an unknown slot {{$name}}.'));
  });
  if (slots.keys.toSet().difference(used) case final unused when unused.isNotEmpty) {
    throw StateError('The docs template is missing ${unused.map((s) => '{{$s}}').join(', ')}.');
  }
  return page;
}

String commandSection(DocReference reference, DocCommand command) {
  final docs = command.docs;
  final out = StringBuffer()
    ..writeln('<section class="doc-section command" id="${command.id}" aria-labelledby="${command.id}-title">')
    ..writeln('<p class="eyebrow">${escape('${reference.executable} ${command.name}')}</p>')
    ..writeln('<h2 id="${command.id}-title">${escape(docs?.title ?? command.description)}</h2>')
    ..writeln('<p class="lede">${inline(docs?.plain ?? command.description)}</p>');
  if (docs != null) out.writeln('<p>${inline(docs.why)}</p>');
  out
    ..writeln('<h3>Usage</h3>')
    ..writeln(codeBlock(command.usage, label: 'Usage'))
    ..writeln('<h3>Options</h3>')
    ..writeln(optionsTable(command.options));
  if (docs != null) {
    out
      ..writeln('<h3>Example</h3>')
      ..writeln(codeBlock(docs.example, label: 'Command', prompt: true))
      ..writeln(_output(docs.exampleOutput));
    if (docs.exitCodes.isNotEmpty) {
      out
        ..writeln('<h3>Exit codes</h3>')
        ..writeln(
          table(
            ['Code', 'Meaning'],
            [
              for (final MapEntry(key: code, value: meaning) in docs.exitCodes.entries)
                ['<code>$code</code>', inline(meaning)],
            ],
          ),
        );
    }
    for (final guide in docs.guides) {
      out.writeln('<h3>${escape(guide.title)}</h3>');
      for (final paragraph in guide.paragraphs) {
        out.writeln('<p>${inline(paragraph)}</p>');
      }
    }
  }
  out.write('</section>');
  return out.toString();
}

String optionsTable(List<DocOption> options) => options.isEmpty
    ? '<p>No options.</p>'
    : table(
        ['Option', 'Description'],
        [
          for (final option in options)
            ['<code class="nowrap">${escape(option.signature)}</code>', inline(describeOption(option))],
        ],
      );

String _actionInputs(List<ActionField> inputs) => table(
  ['Input', 'Default', 'Description'],
  [
    for (final input in inputs)
      [
        '<code>${escape(input.name)}</code>',
        input.defaultValue.isEmpty ? '' : '<code>${escape(input.defaultValue)}</code>',
        inline(input.description),
      ],
  ],
);

/// A table whose cells are HTML already.
String table(List<String> header, List<List<String>> rows) {
  final out = StringBuffer('<div class="table-wrap"><table>\n<thead><tr>');
  for (final cell in header) {
    out.write('<th scope="col">${escape(cell)}</th>');
  }
  out.writeln('</tr></thead>\n<tbody>');
  for (final row in rows) {
    out.writeln('<tr>${row.map((cell) => '<td>$cell</td>').join()}</tr>');
  }
  out.write('</tbody>\n</table></div>');
  return out.toString();
}

/// A code block with a copy button. [label] names it for screen readers.
String codeBlock(String code, {required String label, bool prompt = false}) =>
    '<div class="code${prompt ? ' prompt' : ''}" data-copy>'
    '<pre aria-label="${escape(label)}"><code>${escape(code)}</code></pre></div>';

String _output(String text) => '<pre class="output" aria-label="Output"><code>${escape(text)}</code></pre>';

/// Paragraphs, pipe tables and fenced code: as much Markdown as the README
/// sections shown on the page use.
String markdownBlocks(String markdown) {
  final out = <String>[];
  for (final block in markdown.split(RegExp(r'\n\s*\n'))) {
    final lines = block.trim().split('\n');
    if (lines.first.startsWith('```')) {
      out.add(codeBlock(lines.sublist(1, lines.length - 1).join('\n'), label: 'Code'));
    } else if (lines.first.startsWith('|')) {
      List<String> cells(String line) => line.trim().replaceAll(RegExp(r'^\||\|$'), '').split('|');
      out.add(
        table(
          [for (final cell in cells(lines.first)) cell.trim()],
          [
            for (final line in lines.skip(2)) [for (final cell in cells(line)) inline(cell.trim())],
          ],
        ),
      );
    } else {
      out.add('<p>${inline(lines.join(' '))}</p>');
    }
  }
  return out.join('\n');
}

/// Escapes [text] and turns `code` and [links](url) into HTML.
String inline(String text) =>
    escape(text)
        .replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => '<code>${m[1]}</code>')
        .replaceAllMapped(RegExp(r'\[([^\]]+)\]\(([^)\s]+)\)'), (m) => '<a href="${m[2]}">${m[1]}</a>');

String escape(String text) => const HtmlEscape(HtmlEscapeMode.element).convert(text).replaceAll('"', '&quot;');
