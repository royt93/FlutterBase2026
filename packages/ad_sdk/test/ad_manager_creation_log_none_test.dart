import 'dart:async';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

// The cold-start line is emitted once, when the singleton is first touched.
// Each test therefore lives in its own file (one process per file).
List<String> _captureFirstAccess() {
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
  return lines;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AdLogLevel.none silences the AdManager cold-start line', () {
    SafeLogger.configure(level: AdLogLevel.none);
    final lines = _captureFirstAccess();
    expect(lines.where((l) => l.contains('singleton CREATED')), isEmpty);
  });
}
