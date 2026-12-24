import 'dart:async';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

// Positive control for ad_manager_creation_log_none_test.dart: proves the
// capture sees the cold-start line when logging is on.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('verbose level still logs the AdManager cold-start line once', () {
    SafeLogger.configure(level: AdLogLevel.verbose);
    final lines = <String>[];
    final oldDebugPrint = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => lines.add(m ?? '');
    try {
      runZoned(
        () => AdManager(),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) => lines.add(line),
        ),
      );
    } finally {
      debugPrint = oldDebugPrint;
    }
    expect(lines.where((l) => l.contains('singleton CREATED')), hasLength(1));
  });
}
