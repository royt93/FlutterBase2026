// The QA test-device fleet must stay active in debug AND release (owner
// decision, see CLAUDE.md). Other tests iterate kQaTestDeviceHashes itself, so
// deleting an entry kept them green; this one pins the content.
//
// The source scan below is a heuristic on text, not proof about a release
// build (see doc/task T301); it only catches the shapes it knows.

import 'dart:io';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';

// Update both only when the owner adds or retires a QA device on purpose.
const _expectedCount = 17;
const _expectedSha256 =
    '5cc0609e41c1222b0684771b5a49be0b1d0bdeb35ecfeb2f0041efab71caf8b3';

// Every lib file allowed to mention the fleet. A new file fails the test until
// someone reviews it and adds it here.
const _knownUsers = {
  'lib/src/config/ad_config.dart',
  'lib/src/adapters/admob_adapter.dart',
  'lib/src/core/ad_consent.dart',
};

final _buildMode = RegExp(r'kDebugMode|kReleaseMode|kProfileMode');
final _fleet = RegExp(r'kQaTestDeviceHashes|effectiveTestDeviceIds');

String _digest(Iterable<String> hashes) {
  final sorted = [...hashes]..sort();
  final d = const DartSha256().hashSync(sorted.join('\n').codeUnits);
  return d.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

List<String> _codeLines(String source) =>
    source.split('\n').where((l) => !l.trimLeft().startsWith('//')).toList();

/// Lines that mention the fleet while a build-mode constant sits on the same
/// line or in the two code lines before it (catches `if (!kReleaseMode)` or a
/// ternary split over several lines).
List<String> gatedFleetLines(String source) {
  final lines = _codeLines(source);
  final found = <String>[];
  for (var i = 0; i < lines.length; i++) {
    if (!_fleet.hasMatch(lines[i])) continue;
    final window = lines.sublist((i - 2).clamp(0, i), i + 1).join('\n');
    if (_buildMode.hasMatch(window)) found.add(lines[i].trim());
  }
  return found;
}

void main() {
  test('kQaTestDeviceHashes content is pinned (count and digest)', () {
    expect(kQaTestDeviceHashes, hasLength(_expectedCount));
    expect(
      kQaTestDeviceHashes.toSet(),
      hasLength(_expectedCount),
      reason: 'no duplicates',
    );
    expect(
      _digest(kQaTestDeviceHashes),
      _expectedSha256,
      reason:
          'QA test-device list changed: removing a hash exposes that '
          'device to real ads. If intentional, update the pin.',
    );
  });

  test('every effective AdMob list contains the whole QA fleet, even with '
      'no host testDeviceIds', () {
    const cfg = AdMobConfig(bannerId: 'b', interstitialId: 'i', appOpenId: 'a');
    expect(cfg.effectiveTestDeviceIds, containsAll(kQaTestDeviceHashes));
  });

  test('only the reviewed lib files mention the fleet', () {
    final users = <String>{};
    for (final f
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      if (_fleet.hasMatch(_codeLines(f.readAsStringSync()).join('\n'))) {
        users.add(f.path);
      }
    }
    expect(users, _knownUsers);
  });

  test('the fleet is not gated by build mode in the code that applies it', () {
    for (final path in _knownUsers) {
      expect(
        gatedFleetLines(File(path).readAsStringSync()),
        isEmpty,
        reason: '$path gates the QA fleet by build mode',
      );
    }
    final merged = _codeLines(
      File('lib/src/config/ad_config.dart').readAsStringSync(),
    ).join('\n');
    expect(merged, contains('...kQaTestDeviceHashes'));
  });

  group('the scan itself (mutated sources, repository untouched)', () {
    test('catches a gate on the same line', () {
      expect(
        gatedFleetLines('final x = kDebugMode ? kQaTestDeviceHashes : [];'),
        isNotEmpty,
      );
    });

    test('catches a gate split over several lines', () {
      const src = '''
final ids = [
  if (!kReleaseMode)
    ...kQaTestDeviceHashes,
];''';
      expect(gatedFleetLines(src), isNotEmpty);
    });

    test('catches a gated read of effectiveTestDeviceIds', () {
      const src = '''
if (kDebugMode) {
  apply(cfg.effectiveTestDeviceIds);
}''';
      expect(gatedFleetLines(src), isNotEmpty);
    });

    test('ignores comments and unrelated build-mode checks far away', () {
      const src = '''
// if (kDebugMode) kQaTestDeviceHashes
if (kDebugMode) {
  log('a');
}
final a = 1;
final b = 2;
final c = 3;
final ids = {...testDeviceIds, ...kQaTestDeviceHashes};''';
      expect(gatedFleetLines(src), isEmpty);
    });
  });
}
