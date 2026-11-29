import 'dart:math' as math;
import 'package:flutter/painting.dart';

/// Canonical tokens from design/01-system.md (sampled from the six reference PNGs).
class Rs {
  static const bg = Color(0xFF101411);
  static const surface = Color(0xFF262C28);
  static const surfaceLow = Color(0xFF1A1F1C);
  static const lime = Color(0xFFC7FA59);
  static const onLime = Color(0xFF101411);
  static const text = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFFA7B0A9);
  static const danger = Color(0xFFFF6B6B);
  static const outline = Color(0xFF3A423D);

  static const s1 = 4.0, s2 = 8.0, s3 = 12.0, s4 = 16.0, s5 = 20.0, s6 = 24.0, s8 = 32.0;
  static const rSm = 12.0, rMd = 16.0, rLg = 20.0;
  static const minTarget = 48.0;
}

double _lin(double c) => c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
double luminance(Color c) => 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b);

/// WCAG contrast ratio.
double contrastRatio(Color a, Color b) {
  final l1 = luminance(a), l2 = luminance(b);
  final hi = math.max(l1, l2), lo = math.min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}
