// `print` ignores AdLogLevel.none and runs in release; any direct print in
// lib/ must sit behind kDebugMode (route normal logs through SafeLogger).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every direct print( in lib/ is guarded by kDebugMode', () {
    final offenders = <String>[];
    for (final f
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].trimLeft();
        if (l.startsWith('//') || l.startsWith('///')) continue;
        if (!RegExp(r'(^|[^\w.])print\(').hasMatch(l)) continue;
        final guarded =
            l.contains('kDebugMode') ||
            lines
                .sublist((i - 3).clamp(0, i), i)
                .any((p) => p.contains('kDebugMode'));
        if (!guarded) offenders.add('${f.path}:${i + 1}');
      }
    }
    expect(offenders, isEmpty);
  });
}
