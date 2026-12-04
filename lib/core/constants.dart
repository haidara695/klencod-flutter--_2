import 'package:flutter/material.dart';

/// تصنيفات السداد وألوانها (ستصبح قابلة للتخصيص من الإعدادات لاحقاً).
const classLabels = {
  'paid': 'مسدد بالكامل', 'partial': 'مسدد جزئياً', 'late': 'متأخر',
  'unpaid': 'غير مسدد', 'exempt': 'معفى / منحة',
};
const classColors = {
  'paid': Color(0xFF16A34A), 'partial': Color(0xFF2563EB), 'late': Color(0xFFEA580C),
  'unpaid': Color(0xFFDC2626), 'exempt': Color(0xFF7C3AED),
};

double r2(double v) => (v * 100).roundToDouble() / 100;
String money(num v) => v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2);
String today() => DateTime.now().toIso8601String().substring(0, 10);
