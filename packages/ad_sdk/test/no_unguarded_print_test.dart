// `print` and `debugPrint` ignore AdLogLevel.none; `print` also runs in
// release. Any direct call in lib/ must sit behind kDebugMode, except the
// logger itself, which gates `debugPrint` by log level. Text scan: it catches
// the shapes below, it is not proof about a release build.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _loggerFile = 'lib/src/utils/safe_logger.dart';
final _call = RegExp(r'(^|[^\w.])(print|debugPrint)\(');

/// 1-based line numbers of direct print/debugPrint calls with no `kDebugMode`
/// on the same line or in the three lines before.
List<int> unguardedPrints(String source) {
  final lines = source.split('\n');
  final found = <int>[];
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i].trimLeft();
    if (l.startsWith('//')) continue;
    if (!_call.hasMatch(l)) continue;
    final guarded =
        l.contains('kDebugMode') ||
        lines
            .sublist((i - 3).clamp(0, i), i)
            .any((p) => p.contains('kDebugMode'));
    if (!guarded) found.add(i + 1);
  }
  return found;
}

void main() {
  test('every direct print( / debugPrint( in lib/ is guarded by kDebugMode', () {
    final offenders = <String>[];
    for (final f
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart') && f.path != _loggerFile)) {
      for (final n in unguardedPrints(f.readAsStringSync())) {
        offenders.add('${f.path}:$n');
      }
    }
    expect(offenders, isEmpty);
  });

  test('the logger is the only place allowed to call debugPrint unguarded', () {
    expect(File(_loggerFile).existsSync(), isTrue);
    expect(unguardedPrints(File(_loggerFile).readAsStringSync()), isNotEmpty);
  });

  group('the scan itself (mutated sources, repository untouched)', () {
    test('flags print and debugPrint with no guard', () {
      expect(unguardedPrints("print('a');"), [1]);
      expect(unguardedPrints("debugPrint('a');"), [1]);
    });

    test('accepts a guard on the same line or just above', () {
      expect(unguardedPrints("if (kDebugMode) print('a');"), isEmpty);
      expect(unguardedPrints("if (kDebugMode) {\n  debugPrint('a');\n}"), isEmpty);
    });

    test('a guard more than three lines above does not count', () {
      expect(
        unguardedPrints("if (kDebugMode) {}\nx();\ny();\nz();\ndebugPrint('a');"),
        [5],
      );
    });

    test('ignores comments and member calls like logger.print(', () {
      expect(unguardedPrints("// print('a');"), isEmpty);
      expect(unguardedPrints("sink.print('a');"), isEmpty);
    });
  });
}
