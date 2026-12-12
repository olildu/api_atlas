import 'dart:math';

import 'package:path/path.dart' as p;

import '../inventory/operation.dart';
import '../privacy/privacy.dart';
import 'style.dart';

/// `privacy` as text: third-party hosts, first-party hosts and SDKs, each
/// host with its methods and where it is called from.
///
/// ```
/// my_app  2 third-party and 1 first-party hosts, 3 SDKs known to collect data
///
/// Third-party hosts  2
///   api.stripe.com   Stripe   2 calls  POST
///     payments/stripe_client.dart:14, payments/refunds.dart:9
/// ```
String renderPrivacy(PrivacyReport report, {Style style = Style.plain}) {
  final third = report.thirdParty.toList();
  final first = report.firstParty.toList();
  final name = p.basename(report.root);
  final summary =
      '${thousands(third.length)} third-party and ${thousands(first.length)} first-party '
      '${report.hosts.length == 1 ? 'host' : 'hosts'}, ${plural(report.sdks.length, 'SDK')} known to collect data';
  final out = StringBuffer()..writeln('${style.bold(name)}  ${style.dim(fit(summary, style.width - name.length - 2))}');

  final countWidth = report.hosts.fold(0, (w, h) => max(w, plural(h.calls.length, 'call').length));
  final nameWidth = min(report.hosts.fold(0, (w, h) => max(w, h.name.length)), style.width ~/ 3);
  // Room for at least one method after the count.
  final labelRoom = max(8, min(24, style.width - 2 - nameWidth - 2 - 2 - countWidth - 2 - 6));
  final labelWidth = min(report.hosts.fold(0, (w, h) => max(w, _label(h).length)), labelRoom);
  void writeHosts(String heading, List<HostUse> hosts) {
    if (hosts.isEmpty) return;
    out
      ..writeln()
      ..writeln('${style.bold(heading)}  ${style.dim('${hosts.length}')}');
    for (final host in hosts) {
      final line = StringBuffer('  ${cell(host.name, nameWidth)}  ${style.dim(cell(_label(host), labelWidth))}  ');
      if (host.excluded && host.calls.isEmpty) {
        line.write(style.dim(fit('left out by exclude_hosts', style.width - 2 - nameWidth - 2 - labelWidth - 2)));
      } else {
        line
          ..write(style.dim(plural(host.calls.length, 'call').padLeft(countWidth)))
          ..write('  ')
          ..write(_methods(host.methods, style, style.width - 2 - nameWidth - 2 - labelWidth - 2 - countWidth - 2));
      }
      out.writeln(line.toString().trimRight());
      if (host.calls.isNotEmpty) out.writeln(style.dim('    ${_from(host.calls, style.width - 4)}'));
    }
  }

  writeHosts('Third-party hosts', third);
  writeHosts('First-party hosts', first);

  if (report.sdks.isNotEmpty) {
    final packageWidth = report.sdks.fold(0, (w, s) => max(w, s.package.length));
    final vendorWidth = report.sdks.fold(0, (w, s) => max(w, _vendor(s).length)).clamp(0, 24);
    out
      ..writeln()
      ..writeln('${style.bold('SDKs that collect data')}  ${style.dim('${report.sdks.length}')}');
    var indirect = false;
    for (final sdk in report.sdks) {
      if (!sdk.isDirect && !indirect) {
        indirect = true;
        out.writeln(style.dim('  Pulled in by other packages:'));
      }
      final used = 2 + packageWidth + 2 + vendorWidth + 2;
      out.writeln(
        '  ${sdk.package.padRight(packageWidth)}  ${style.dim(cell(_vendor(sdk), vendorWidth))}  '
                '${fit(sdk.sdk.collects.join(', '), style.width - used)}'
            .trimRight(),
      );
    }
  }

  out
    ..writeln()
    ..writeln(
      style.dim(fit('A starting point for the store privacy forms, not legal advice. --md for a report.', style.width)),
    );
  return out.toString();
}

/// `privacy --md`: a report to work from while filling in Google Play's Data
/// safety form and Apple's App Privacy details.
String renderPrivacyMarkdown(PrivacyReport report) {
  final third = report.thirdParty.toList();
  final first = report.firstParty.toList();
  final out = StringBuffer()
    ..writeln('# Privacy starting point: ${p.basename(report.root)}')
    ..writeln()
    ..writeln(
      'What api_atlas found in the code: the hosts the app sends requests to, and the packages in it that are known '
      "to collect data. Use it as a starting point for Google Play's Data safety form and Apple's App Privacy "
      "details. It is not legal advice, and it is not complete: a static scan can't see requests made from native "
      'code or web views, or what an SDK sends to its own servers, so check each SDK\'s own disclosure too.',
    );

  out
    ..writeln()
    ..writeln('## Third-party hosts')
    ..writeln();
  if (third.isEmpty) {
    out.writeln('None found.');
  } else {
    out
      ..writeln('| Host | Vendor | Calls | Methods |')
      ..writeln('| --- | --- | --- | --- |');
    for (final host in third) {
      _row(out, [
        _code(host.name),
        host.vendor ?? 'unknown',
        host.excluded && host.calls.isEmpty ? 'left out by `exclude_hosts`' : '${host.calls.length}',
        host.methods.join(' '),
      ]);
    }
    for (final host in third.where((h) => h.calls.isNotEmpty)) {
      out
        ..writeln()
        ..writeln('### ${_code(host.name)}${host.vendor == null ? '' : ' (${host.vendor})'}')
        ..writeln()
        ..writeln('| Method | Path | Where |')
        ..writeln('| --- | --- | --- |');
      for (final op in host.calls) {
        _row(out, [
          op.method,
          _code(op.path.isEmpty ? '(URL known only at runtime)' : op.path),
          _code('${op.location}'),
        ]);
      }
    }
  }

  out
    ..writeln()
    ..writeln('## SDKs that collect data')
    ..writeln();
  if (report.sdks.isEmpty) {
    out.writeln('None of the packages api_atlas knows about.');
  } else {
    out
      ..writeln(
        'Packages the scanned code lists under `dependencies:`, then known packages pulled in by another '
        'dependency. What each usually collects is a general description; the vendor\'s documentation has the exact list.',
      )
      ..writeln()
      ..writeln('| Package | Vendor | Usually collects | Listed in |')
      ..writeln('| --- | --- | --- | --- |');
    for (final sdk in report.sdks) {
      _row(out, [
        _code(sdk.package),
        _vendor(sdk),
        sdk.sdk.collects.join(', '),
        sdk.isDirect ? sdk.declaredIn.join(', ') : 'another package',
      ]);
    }
  }

  out
    ..writeln()
    ..writeln('## First-party hosts')
    ..writeln();
  if (first.isEmpty) {
    out.writeln('None found.');
  } else {
    out
      ..writeln('| Host | Why first-party | Calls | Methods | Sent from |')
      ..writeln('| --- | --- | --- | --- | --- |');
    for (final host in first) {
      final locations = _locations(host.calls);
      final shown = [for (final l in locations.take(3)) _code(l)].join(', ');
      _row(out, [
        _code(host.name),
        host.firstParty!,
        '${host.calls.length}',
        host.methods.join(' '),
        locations.length > 3 ? '$shown and ${locations.length - 3} more' : shown,
      ]);
    }
  }

  out
    ..writeln()
    ..writeln('## To fill in by hand')
    ..writeln()
    ..writeln(
      '- [ ] For each third-party host and SDK: what data it gets, and whether it is shared or only processed on '
      "the app's behalf (Play: data collected and data shared; Apple: data linked to the user, and data used to track).",
    )
    ..writeln(
      "- [ ] Hosts with an unknown vendor: find out who runs them, or add the app's own to `first_party_hosts`.",
    )
    ..writeln(
      "- [ ] What the app's own backend collects: account details, content users create, anything sent in request "
      'bodies.',
    )
    ..writeln('- [ ] Whether data is encrypted in transit, and whether users can ask for it to be deleted.');
  return out.toString();
}

/// As many of [methods] as fit in [width], coloured.
String _methods(List<String> methods, Style style, int width) {
  final shown = <String>[];
  var used = 0;
  for (final method in methods) {
    final next = used + (shown.isEmpty ? 0 : 1) + method.length;
    if (next > width - (method == methods.last ? 0 : 2)) {
      shown.add('…');
      break;
    }
    shown.add(style.method(method));
    used = next;
  }
  return shown.join(' ');
}

String _label(HostUse host) => host.firstParty ?? host.vendor ?? 'unknown vendor';

String _vendor(SdkUse sdk) => sdk.sdk.vendor ?? 'on device';

/// Distinct places [calls] are made from, in order.
List<String> _locations(List<Operation> calls) {
  final sorted = [...calls]
    ..sort((a, b) {
      final byPath = a.location.path.compareTo(b.location.path);
      return byPath != 0 ? byPath : a.location.line.compareTo(b.location.line);
    });
  return {for (final o in sorted) shortLocation(o.location)}.toList();
}

/// As many locations as fit in [width], then how many more there are.
String _from(List<Operation> calls, int width) {
  final locations = _locations(calls);
  final shown = <String>[];
  var used = 0;
  for (final (i, location) in locations.indexed) {
    final rest = locations.length - i - 1;
    final more = rest == 0 ? '' : ', +$rest more';
    final next = used + (shown.isEmpty ? 0 : 2) + location.length;
    if (next + more.length > width && shown.isNotEmpty) {
      return '${shown.join(', ')}, +${locations.length - shown.length} more';
    }
    shown.add(location);
    used = next;
  }
  return fit(shown.join(', '), width);
}

String _code(String s) => '`${s.replaceAll('`', "'")}`';

void _row(StringBuffer out, List<String> cells) =>
    out.writeln('| ${cells.map((c) => c.replaceAll('|', r'\|').replaceAll('\n', ' ')).join(' | ')} |');
