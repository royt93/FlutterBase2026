// The QA test-device fleet must stay active in debug AND release (owner
// decision, see CLAUDE.md). Other tests iterate kQaTestDeviceHashes itself, so
// deleting an entry kept them green; this one pins the content.

import 'dart:io';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';

// Update both only when the owner adds or retires a QA device on purpose.
const _expectedCount = 17;
const _expectedSha256 =
    '5cc0609e41c1222b0684771b5a49be0b1d0bdeb35ecfeb2f0041efab71caf8b3';

String _digest(Iterable<String> hashes) {
  final sorted = [...hashes]..sort();
  final d = const DartSha256().hashSync(sorted.join('\n').codeUnits);
  return d.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

String _code(String path) => File(
  path,
).readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');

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

  test('the fleet is not gated by build mode in the code that applies it', () {
    for (final path in [
      'lib/src/config/ad_config.dart',
      'lib/src/adapters/admob_adapter.dart',
      'lib/src/core/ad_consent.dart',
    ]) {
      for (final line in _code(path).split('\n')) {
        if (line.contains('kQaTestDeviceHashes') ||
            line.contains('effectiveTestDeviceIds')) {
          expect(
            line.contains('kDebugMode') || line.contains('kReleaseMode'),
            isFalse,
            reason: '$path gates the QA fleet by build mode: $line',
          );
        }
      }
    }
    final merged = _code('lib/src/config/ad_config.dart');
    expect(merged, contains('...kQaTestDeviceHashes'));
  });
}
