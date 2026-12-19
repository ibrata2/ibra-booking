import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ibra_native/ibra_native.dart';

import '../core/edition.dart';
import '../domain/entities/entities.dart';
import '../presentation/providers.dart';

/// ويدجيت الآيفون (نسخة المركز): يرسل الحجوزات القريبة لمجموعة التطبيق حتى يعرضها الويدجيت
/// — اليوم، باچر، وعقب باچر — بدون ما يحتاج يفتح التطبيق.
class HomeWidgetSync {
  HomeWidgetSync._();

  static const appGroup = 'group.com.ibraprogram.ibraCenter';
  static bool get supported => Edition.isCenter && Platform.isIOS;

  static Future<void> push(Ref ref) async {
    if (!supported) return;
    try {
      final now = DateTime.now();
      final from = DateTime(now.year, now.month, now.day);
      // 7 أيام حتى يبقى الويدجيت صحيح لو ما انفتح التطبيق كم يوم
      final to = from.add(const Duration(days: 7));
      final appts = await ref.read(appointmentRepoProvider).between(from, to);
      final staff = {for (final s in await ref.read(staffRepoProvider).all()) s.id: s};
      final services = {for (final s in await ref.read(serviceRepoProvider).all()) s.id: s.name};
      final items = appts.where((a) => !a.status.isClosed && !a.end.isBefore(from) && a.start.isBefore(to)).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      final data = {
        'v': 2,
        'updated': now.millisecondsSinceEpoch,
        // قائمة الموظفين حتى يختار منها بإعدادات الويدجيت
        'staff': [
          for (final s in staff.values)
            if (s.active && s.id != null) {'id': s.id, 'n': s.name, 'c': s.color},
        ],
        'items': [
          for (final a in items.take(150))
            {
              's': a.start.millisecondsSinceEpoch,
              'e': a.end.millisecondsSinceEpoch,
              'n': a.isBlock ? (a.notes.trim().isEmpty ? 'وقت محجوز' : a.notes.trim()) : a.customerName.trim(),
              'sv': services[a.serviceId] ?? '',
              'st': staff[a.staffId]?.name ?? '',
              'sid': a.staffId ?? 0,
              'c': staff[a.staffId]?.color ?? 0xFF2F6BFF,
              'b': a.isBlock,
              'p': a.status == BookingStatus.pending,
            },
        ],
      };
      await IbraNative.saveWidgetData(appGroup, jsonEncode(data));
    } catch (_) {}
  }
}
