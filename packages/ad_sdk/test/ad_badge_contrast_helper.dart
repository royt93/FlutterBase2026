import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A1 — WCAG contrast of the "Ad" compliance badge text on its own background.
double adBadgeContrast(WidgetTester tester) {
  final text = tester.widget<Text>(find.text('Ad'));
  final box = tester
      .widgetList<Container>(find.ancestor(
          of: find.text('Ad'), matching: find.byType(Container)))
      .map((c) => c.decoration)
      .whereType<BoxDecoration>()
      .first;
  double lum(Color c) {
    double f(double v) =>
        v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
  }
  final a = lum(text.style!.color!), b = lum(box.color!);
  final hi = a > b ? a : b, lo = a > b ? b : a;
  return (hi + 0.05) / (lo + 0.05);
}
