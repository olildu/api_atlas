import 'package:yaml/yaml.dart';

/// One input or output of the GitHub Action, as declared in `action.yml`.
typedef ActionField = ({String name, String description, String defaultValue});

/// The entries under [section] (`inputs` or `outputs`) of `action.yml`.
List<ActionField> parseActionFields(String actionYaml, String section) {
  final fields = (loadYaml(actionYaml) as YamlMap)[section] as YamlMap;
  return [
    for (final MapEntry(:key, :value) in fields.entries)
      (
        name: '$key',
        description: '${(value as YamlMap)['description'] ?? ''}'.trim(),
        defaultValue: '${value['default'] ?? ''}',
      ),
  ];
}

/// The body of the `## [heading]` section of a Markdown document.
String markdownSection(String markdown, String heading) {
  final lines = markdown.split('\n');
  final start = lines.indexOf('## $heading');
  if (start < 0) throw StateError('No "## $heading" section.');
  final end = lines.indexWhere((line) => line.startsWith('## '), start + 1);
  return lines.sublist(start + 1, end < 0 ? lines.length : end).join('\n').trim();
}

/// The contents of the first fenced code block in [markdown] whose info string is [language].
String fencedBlock(String markdown, String language) {
  final match = RegExp('^```$language\\n(.*?)\\n```', multiLine: true, dotAll: true).firstMatch(markdown);
  if (match == null) throw StateError('No ```$language block.');
  return match.group(1)!;
}
