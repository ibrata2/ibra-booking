import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/booking_controller.dart';
import '../../core/l10n/tr.dart';
import '../../core/time/time_format.dart';
import '../../domain/entities/entities.dart';
import '../providers.dart';
import '../screens/appointment_details_screen.dart';
import '../screens/search_screen.dart';
import '../widgets/common.dart';
import 'booking_flow.dart';

/// عروض تقويم المركز: يوم، 3 أيام (الافتراضي مثل Setmore)، أسبوع، وعمود لكل موظف.
enum CenterView { day, three, week, staff }

CenterView centerViewOf(String v) => switch (v) {
  'day' => CenterView.day,
  'week' => CenterView.week,
  'staff' => CenterView.staff,
  _ => CenterView.three,
};

String centerViewKey(CenterView v) => switch (v) {
  CenterView.day => 'day',
  CenterView.three => '3day',
  CenterView.week => 'week',
  CenterView.staff => 'staff',
};

class _CCol {
  final DateTime day;
  final int? staffId;
  final bool byStaff;
  final String title;
  final Color? color;
  final List<WorkHours> hours;
  const _CCol({required this.day, this.staffId, this.byStaff = false, this.title = '', this.color, this.hours = const []});
}

/// التحديد على الجدول (بالدقائق من بداية اليوم).
class _Sel {
  final int col;
  final double start;
  final double end;
  const _Sel(this.col, this.start, this.end);
  _Sel copy({double? start, double? end}) => _Sel(col, start ?? this.start, end ?? this.end);
}

/// الشاشة الرئيسية لنسخة المركز: جدول ساعات وأيام مثل Setmore.
/// نقرة على خانة = تحديد ساعة؛ مقبضان لتعديل البداية والنهاية؛ ضغطة مطوّلة ثم سحب = تحديد عدة ساعات.
class CenterCalendarScreen extends ConsumerStatefulWidget {
  const CenterCalendarScreen({super.key});
  @override
  ConsumerState<CenterCalendarScreen> createState() => _CenterCalendarScreenState();
}

class _CenterCalendarScreenState extends ConsumerState<CenterCalendarScreen> {
  static const hourH = 66.0;
  static const labelW = 52.0;
  static const minStaffColW = 120.0;
  static const snap = 15.0;

  DateTime _focus = TimeFmt.dayStart(DateTime.now());
  _Sel? _sel;
  bool _ranged = false;
  double? _anchor;
  ({int col, double minute})? _hover;
  final _colKeys = <int, GlobalKey>{};
  late final ScrollController _scroll;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final h = math.max(0, math.min(now.hour - 1, 8));
    _scroll = ScrollController(initialScrollOffset: hourH * (now.hour >= 8 ? math.max(0, now.hour - 1) : h));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  CenterView get _view => centerViewOf(ref.read(settingsProvider).calView);

  int get _days => switch (_view) {
    CenterView.day || CenterView.staff => 1,
    CenterView.three => 3,
    CenterView.week => 7,
  };

  void _setView(CenterView v) {
    final s = ref.read(settingsProvider);
    ref.read(settingsProvider.notifier).set(s.copyWith(calView: centerViewKey(v)));
    setState(() => _sel = null);
  }

  void _shift(int dir) => setState(() {
    _focus = DateTime(_focus.year, _focus.month, _focus.day + dir * _days);
    _sel = null;
  });

  Future<void> _jump() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _focus,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );
    if (d != null) {
      setState(() {
        _focus = TimeFmt.dayStart(d);
        _sel = null;
      });
    }
  }

  void _today() => setState(() {
    _focus = TimeFmt.dayStart(DateTime.now());
    _sel = null;
    final h = DateTime.now().hour;
    if (_scroll.hasClients) {
      _scroll.animateTo(
        (hourH * math.max(0, h - 1)).clamp(0, _scroll.position.maxScrollExtent),
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
  });

  double _snapDown(double m) => (m / snap).floorToDouble() * snap;
  double _snapRound(double m) => (m / snap).roundToDouble() * snap;

  // ---------------------------------------------------------------- الحجز

  Future<void> _book(List<_CCol> cols) async {
    final s = _sel;
    if (s == null || s.col >= cols.length) return;
    final col = cols[s.col];
    final ds = TimeFmt.dayStart(col.day);
    final start = ds.add(Duration(minutes: _snapRound(s.start).round()));
    final end = ds.add(Duration(minutes: math.max(_snapRound(s.end), _snapRound(s.start) + snap).round()));
    final filter = ref.read(staffFilterProvider);
    final draft = BookingDraft(start: start, end: end, staffId: col.byStaff ? col.staffId : filter, keepRange: _ranged);
    await startCenterBooking(context, ref, draft);
    if (mounted) setState(() => _sel = null);
  }

  void _open(Appointment a) => Navigator.push(context, MaterialPageRoute(builder: (_) => AppointmentDetailsScreen(appointmentId: a.id!)));

  /// نقل حجز بالسحب والإفلات مع طلب التأكيد وفحص التعارض.
  Future<void> _move(Appointment a, DateTime newStart, int? toStaff) async {
    final staffChanged = toStaff != a.staffId;
    if (newStart == a.start && !staffChanged) return;
    final ar = context.ar;
    final ok = await confirmDialog(
      context,
      title: context.t('move_booking'),
      message: context.t(staffChanged ? 'move_confirm_staff' : 'move_confirm', {
        'staff': (ref.read(staffProvider).value ?? const <Staff>[]).where((x) => x.id == toStaff).firstOrNull?.name ?? context.t('unassigned'),
        'name': a.customerName,
        'date': TimeFmt.dateLong(newStart, ar: ar),
        'time': TimeFmt.range(newStart, newStart.add(a.duration), ar: ar),
      }),
      ok: context.t('move'),
    );
    if (!ok || !mounted) return;
    final ctrl = ref.read(bookingControllerProvider);
    final conflicts = await ctrl.conflicts(newStart, newStart.add(a.duration), ignoreIds: {a.id!}, staffId: toStaff);
    if (conflicts.isNotEmpty && mounted) {
      final go = await confirmDialog(
        context,
        title: context.t('conflict_title'),
        message: conflicts.map((c) => '• ${c.other.customerName} — ${TimeFmt.range(c.other.start, c.other.end, ar: ar)}').join('\n'),
        ok: context.t('save_anyway'),
      );
      if (!go) return;
    }
    await ctrl.move(a, newStart, staffId: toStaff, changeStaff: staffChanged);
    if (mounted) toast(context, context.t('moved'));
  }

  // ---------------------------------------------------------------- البناء

  @override
  Widget build(BuildContext context) {
    final ar = context.ar;
    final settings = ref.watch(settingsProvider);
    final view = centerViewOf(settings.calView);
    final appts = ref.watch(appointmentsProvider).value ?? const <Appointment>[];
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final staff = (ref.watch(staffProvider).value ?? const <Staff>[]).where((x) => x.active).toList();
    final services = ref.watch(servicesProvider).value ?? const <ServiceItem>[];
    final filter = ref.watch(staffFilterProvider);
    final staffMap = {for (final x in staff) x.id: x};
    final svcMap = {for (final x in services) x.id: x};
    final filtered = filter == null ? null : staffMap[filter];

    final cols = <_CCol>[];
    if (view == CenterView.staff && staff.isNotEmpty) {
      final list = filtered == null ? staff : [filtered];
      for (final x in list) {
        cols.add(_CCol(day: _focus, staffId: x.id, byStaff: true, title: x.name, color: Color(x.color), hours: [x.hours]));
      }
      final orphan = filtered == null && appts.any((a) => (a.staffId == null || !staffMap.containsKey(a.staffId)) && _segment(a, _focus) != null);
      if (orphan) cols.add(_CCol(day: _focus, byStaff: true, title: context.t('unassigned'), color: Colors.grey));
    } else {
      final hours = filtered != null ? [filtered.hours] : [for (final x in staff) x.hours];
      for (var i = 0; i < (view == CenterView.staff ? 1 : _days); i++) {
        cols.add(_CCol(day: DateTime(_focus.year, _focus.month, _focus.day + i), hours: hours));
      }
    }
    _lastCols = cols;
    final shown = (view == CenterView.staff || filter == null) ? appts : appts.where((a) => a.staffId == filter).toList();

    Color colorOf(Appointment a) {
      if (a.isBlock) return const Color(0xFF8E8E93);
      final sv = svcMap[a.serviceId];
      if (sv != null) return Color(sv.color);
      final st = staffMap[a.staffId];
      if (st != null) return Color(st.color);
      return Theme.of(context).colorScheme.primary;
    }

    final lastDay = cols.isEmpty ? _focus : cols.last.day;
    final title = view == CenterView.day || view == CenterView.staff || lastDay.month == _focus.month
        ? TimeFmt.monthYear(_focus, ar: ar)
        : '${TimeFmt.monthShort(_focus.month, ar: ar)} - ${TimeFmt.monthYear(lastDay, ar: ar)}';

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _topBar(context, title, view, staff, filtered),
          Expanded(
            child: GestureDetector(
              onHorizontalDragEnd: view == CenterView.staff && cols.length > 2
                  ? null
                  : (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v.abs() < 250) return;
                      // في العربي السحب لليمين = الأيام التالية
                      final forward = ar ? v > 0 : v < 0;
                      _shift(forward ? 1 : -1);
                    },
              child: _grid(context, cols, shown, colorOf, now, svcMap, staffMap, view),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topBar(BuildContext context, String title, CenterView view, List<Staff> staff, Staff? filtered) {
    final ar = context.ar;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: _jump,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down_rounded),
                  ],
                ),
              ),
            ),
          ),
          IconButton(tooltip: context.t('previous'), onPressed: () => _shift(-1), icon: Icon(ar ? Icons.chevron_right_rounded : Icons.chevron_left_rounded)),
          TextButton(onPressed: _today, child: Text(context.t('today'))),
          IconButton(tooltip: context.t('next'), onPressed: () => _shift(1), icon: Icon(ar ? Icons.chevron_left_rounded : Icons.chevron_right_rounded)),
          PopupMenuButton<CenterView>(
            tooltip: context.t('calendar_view'),
            icon: Icon(switch (view) {
              CenterView.day => Icons.view_day_rounded,
              CenterView.three => Icons.view_column_rounded,
              CenterView.week => Icons.view_week_rounded,
              CenterView.staff => Icons.groups_rounded,
            }),
            onSelected: _setView,
            itemBuilder: (c) => [
              for (final v in CenterView.values)
                CheckedPopupMenuItem(
                  value: v,
                  checked: v == view,
                  child: Text(
                    c.t(switch (v) {
                      CenterView.day => 'view_day',
                      CenterView.three => 'view_3day',
                      CenterView.week => 'view_week',
                      CenterView.staff => 'view_staff_cols',
                    }),
                  ),
                ),
            ],
          ),
          if (staff.isNotEmpty)
            PopupMenuButton<int>(
              tooltip: context.t('staff'),
              onSelected: (id) => ref.read(staffFilterProvider.notifier).set(id < 0 ? null : id),
              itemBuilder: (c) => [
                CheckedPopupMenuItem(value: -1, checked: filtered == null, child: Text(c.t('all_staff'))),
                for (final x in staff) CheckedPopupMenuItem(value: x.id!, checked: filtered?.id == x.id, child: Text(x.name)),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: filtered == null ? Theme.of(context).colorScheme.primary : Color(filtered.color),
                  child: filtered == null
                      ? const Icon(Icons.groups_rounded, color: Colors.white, size: 18)
                      : Text(CustomerAvatar.initials(filtered.name), style: const TextStyle(color: Colors.white, fontSize: 12)),
                ),
              ),
            ),
          IconButton(
            tooltip: context.t('search'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchScreen())),
            icon: const Icon(Icons.search_rounded),
          ),
        ],
      ),
    );
  }

  Widget _grid(
    BuildContext context,
    List<_CCol> cols,
    List<Appointment> appts,
    Color Function(Appointment) colorOf,
    DateTime now,
    Map<int?, ServiceItem> svcMap,
    Map<int?, Staff> staffMap,
    CenterView view,
  ) {
    final ar = context.ar;
    return LayoutBuilder(
      builder: (context, box) {
        final staffMode = cols.any((c) => c.byStaff);
        final need = labelW + cols.length * minStaffColW;
        final width = staffMode && need > box.maxWidth ? need : box.maxWidth;
        final content = SizedBox(
          width: width,
          height: box.maxHeight,
          child: Stack(
            children: [
              Column(
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: labelW),
                    child: Row(children: [for (final c in cols) Expanded(child: _header(context, c, now, view))]),
                  ),
                  Divider(height: 1, color: Theme.of(context).dividerColor.withValues(alpha: 0.4)),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: const EdgeInsets.only(bottom: 130, top: 8),
                      child: SizedBox(
                        height: hourH * 24,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: labelW,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  for (var h = 1; h < 24; h++)
                                    PositionedDirectional(
                                      top: h * hourH - 7,
                                      end: 6,
                                      child: Text(_hourLabel(h, ar), style: TextStyle(fontSize: 10.5, color: Theme.of(context).hintColor)),
                                    ),
                                ],
                              ),
                            ),
                            for (var i = 0; i < cols.length; i++) Expanded(child: _column(context, i, cols, appts, colorOf, now, svcMap)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_sel != null && _sel!.col < cols.length) PositionedDirectional(bottom: 104, start: 16, end: 16, child: _selectionBar(context, cols)),
            ],
          ),
        );
        if (width <= box.maxWidth) return content;
        return SingleChildScrollView(scrollDirection: Axis.horizontal, child: content);
      },
    );
  }

  String _hourLabel(int h, bool ar) {
    final h12 = h % 12 == 0 ? 12 : h % 12;
    final p = h < 12 ? (ar ? 'ص' : 'AM') : (ar ? 'م' : 'PM');
    return '$h12 $p';
  }

  Widget _header(BuildContext context, _CCol c, DateTime now, CenterView view) {
    final ar = context.ar;
    final primary = Theme.of(context).colorScheme.primary;
    if (c.byStaff) {
      final color = c.color ?? primary;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Column(
          children: [
            CircleAvatar(
              radius: 15,
              backgroundColor: color,
              child: Text(
                CustomerAvatar.initials(c.title),
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              c.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
            ),
          ],
        ),
      );
    }
    final d = c.day;
    final today = TimeFmt.sameDay(d, now);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: view == CenterView.day
          ? null
          : () {
              setState(() => _focus = TimeFmt.dayStart(d));
              _setView(CenterView.day);
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [
            Text(
              ar ? TimeFmt.weekday(d.weekday, ar: true) : TimeFmt.weekdayShort(d.weekday, ar: false),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: today ? primary : Theme.of(context).hintColor, fontWeight: today ? FontWeight.w800 : FontWeight.w500),
            ),
            const SizedBox(height: 3),
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: today ? primary : null),
              child: Text(
                '${d.day}',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: today ? Colors.white : null),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _selectionBar(BuildContext context, List<_CCol> cols) {
    final ar = context.ar;
    final s = _sel!;
    final ds = TimeFmt.dayStart(cols[s.col].day);
    final a = ds.add(Duration(minutes: _snapRound(s.start).round()));
    final b = ds.add(Duration(minutes: _snapRound(s.end).round()));
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(18),
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
        child: Row(
          children: [
            IconButton(onPressed: () => setState(() => _sel = null), icon: const Icon(Icons.close_rounded)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    TimeFmt.range(a, b, ar: ar),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  Text(
                    '${TimeFmt.weekday(a.weekday, ar: ar)} ${a.day} • ${TimeFmt.human(b.difference(a), ar: ar)}',
                    style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12),
                  ),
                ],
              ),
            ),
            FilledButton.icon(onPressed: () => _book(cols), icon: const Icon(Icons.add_rounded), label: Text(context.t('book_now'))),
          ],
        ),
      ),
    );
  }

  Widget _column(
    BuildContext context,
    int index,
    List<_CCol> cols,
    List<Appointment> appts,
    Color Function(Appointment) colorOf,
    DateTime now,
    Map<int?, ServiceItem> svcMap,
  ) {
    final col = cols[index];
    final day = col.day;
    final ds = TimeFmt.dayStart(day);
    final segs = <({Appointment a, DateTime s, DateTime e})>[];
    for (final a in appts) {
      if (col.byStaff && a.staffId != col.staffId) continue;
      final g = _segment(a, day);
      if (g != null) segs.add((a: a, s: g.s, e: g.e));
    }
    segs.sort((x, y) => x.s.compareTo(y.s));
    final lanes = <DateTime>[];
    final laneOf = <int>[];
    for (final s in segs) {
      var lane = lanes.indexWhere((end) => !end.isAfter(s.s));
      if (lane < 0) {
        lanes.add(s.e);
        lane = lanes.length - 1;
      } else {
        lanes[lane] = s.e;
      }
      laneOf.add(lane);
    }
    final laneCount = math.max(1, lanes.length);

    // خارج الدوام: الدقائق التي لا يغطيها أي موظف من الموظفين المعروضين
    final work = List<bool>.filled(96, col.hours.isEmpty);
    for (final h in col.hours) {
      for (final sp in h.forDay(day.weekday)) {
        for (var q = (sp.start / 15).floor(); q < (sp.end / 15).ceil() && q < 96; q++) {
          if (q >= 0) work[q] = true;
        }
      }
    }
    final off = <(int, int)>[];
    int? runStart;
    for (var q = 0; q <= 96; q++) {
      final isOff = q < 96 && !work[q];
      if (isOff && runStart == null) runStart = q;
      if (!isOff && runStart != null) {
        off.add((runStart * 15, q * 15));
        runStart = null;
      }
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shade = dark ? Colors.black.withValues(alpha: 0.30) : const Color(0xFF000000).withValues(alpha: 0.045);
    final line = Theme.of(context).dividerColor.withValues(alpha: dark ? 0.25 : 0.35);
    final key = _colKeys.putIfAbsent(index, GlobalKey.new);
    final primary = Theme.of(context).colorScheme.primary;
    final sel = _sel?.col == index ? _sel : null;
    final hover = _hover?.col == index ? _hover : null;

    double localDy(Offset global) {
      final rb = key.currentContext?.findRenderObject() as RenderBox?;
      return rb == null ? 0 : rb.globalToLocal(global).dy;
    }

    return DragTarget<Appointment>(
      onWillAcceptWithDetails: (_) => true,
      onMove: (d) {
        final m = _snapRound(localDy(d.offset) / hourH * 60).clamp(0.0, 1440 - snap);
        if (_hover?.col != index || _hover?.minute != m) setState(() => _hover = (col: index, minute: m));
      },
      onLeave: (_) => setState(() => _hover = null),
      onAcceptWithDetails: (d) {
        final m = _snapRound(localDy(d.offset) / hourH * 60).clamp(0.0, 1440 - snap);
        setState(() => _hover = null);
        final target = col.byStaff ? col.staffId : d.data.staffId;
        _move(d.data, ds.add(Duration(minutes: m.round())), target);
      },
      builder: (context, cand, _) => LayoutBuilder(
        key: key,
        builder: (context, box) {
          final w = box.maxWidth;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              // الخلفية: خطوط الساعات وتظليل خارج الدوام، ومنطقة النقر والتحديد
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    final m = d.localPosition.dy / hourH * 60;
                    if (sel != null && m >= sel.start && m <= sel.end) {
                      _book(cols);
                      return;
                    }
                    HapticFeedback.selectionClick();
                    final start = ((m / 30).floorToDouble() * 30).clamp(0.0, 1440.0 - 60);
                    setState(() {
                      _sel = _Sel(index, start, start + 60);
                      _ranged = false;
                    });
                  },
                  onLongPressStart: (d) {
                    HapticFeedback.mediumImpact();
                    final m = _snapDown(d.localPosition.dy / hourH * 60).clamp(0.0, 1440 - snap);
                    setState(() {
                      _anchor = m;
                      _sel = _Sel(index, m, m + snap * 2);
                      _ranged = true;
                    });
                  },
                  onLongPressMoveUpdate: (d) {
                    final a = _anchor;
                    if (a == null) return;
                    final m = (d.localPosition.dy / hourH * 60).clamp(0.0, 1440.0);
                    final lo = math.min(a, _snapDown(m));
                    final hi = math.max(a + snap, _snapDown(m) + snap);
                    setState(() => _sel = _Sel(index, lo, hi.clamp(snap, 1440)));
                  },
                  onLongPressEnd: (_) => _anchor = null,
                  child: CustomPaint(
                    painter: _GridPainter(hourH: hourH, line: line, off: off, shade: shade, drawStart: index > 0 || cols.length > 1),
                  ),
                ),
              ),
              if (cand.isNotEmpty && hover != null)
                Positioned(
                  top: hover.minute / 60 * hourH,
                  left: 0,
                  right: 0,
                  height: math.max(snap, cand.first!.duration.inMinutes.toDouble()) / 60 * hourH,
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        color: primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: primary, width: 1.5),
                      ),
                    ),
                  ),
                ),
              if (TimeFmt.sameDay(day, now))
                Positioned(
                  top: (now.hour * 60 + now.minute) / 60 * hourH - 1,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
                        ),
                        Expanded(child: Container(height: 2, color: Colors.redAccent)),
                      ],
                    ),
                  ),
                ),
              for (var i = 0; i < segs.length; i++)
                Positioned.directional(
                  textDirection: Directionality.of(context),
                  top: segs[i].s.difference(ds).inMinutes / 60 * hourH + 1,
                  height: math.max(24, segs[i].e.difference(segs[i].s).inMinutes / 60 * hourH - 2),
                  start: laneOf[i] * (w / laneCount) + 2,
                  width: w / laneCount - 4,
                  child: _Block(
                    appt: segs[i].a,
                    service: svcMap[segs[i].a.serviceId],
                    color: colorOf(segs[i].a),
                    width: w / laneCount - 4,
                    height: math.max(24, segs[i].e.difference(segs[i].s).inMinutes / 60 * hourH - 2),
                    onTap: () => _open(segs[i].a),
                  ),
                ),
              if (sel != null) ..._selection(context, sel, w),
            ],
          );
        },
      ),
    );
  }

  /// مستطيل التحديد مع مقبضين (أعلى البداية وأسفل النهاية) كما في Setmore.
  List<Widget> _selection(BuildContext context, _Sel sel, double w) {
    final primary = Theme.of(context).colorScheme.primary;
    final top = _snapRound(sel.start) / 60 * hourH;
    final bottom = _snapRound(sel.end) / 60 * hourH;
    const handle = 22.0;
    Widget knob() => Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        shape: BoxShape.circle,
        border: Border.all(color: primary, width: 2.5),
      ),
    );
    return [
      Positioned(
        top: top,
        left: 1,
        right: 1,
        height: math.max(8, bottom - top),
        child: GestureDetector(
          onTap: () => _book(_lastCols),
          onVerticalDragUpdate: (d) {
            final dm = d.delta.dy / hourH * 60;
            final len = _sel!.end - _sel!.start;
            final ns = (_sel!.start + dm).clamp(0.0, 1440 - len);
            setState(() {
              _sel = _sel!.copy(start: ns, end: ns + len);
              _ranged = true;
            });
          },
          child: Container(
            decoration: BoxDecoration(
              color: primary.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: primary, width: 2),
            ),
            alignment: AlignmentDirectional.topStart,
            padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 8, 0),
            child: bottom - top >= 30 ? Icon(Icons.add_rounded, color: primary, size: 20) : null,
          ),
        ),
      ),
      // المقبض العلوي (بداية الوقت) عند الحافة العليا من جهة البداية
      PositionedDirectional(
        top: top - handle / 2,
        start: 2,
        width: handle * 2,
        height: handle,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: (d) {
            final ns = (_sel!.start + d.delta.dy / hourH * 60).clamp(0.0, _sel!.end - snap);
            setState(() {
              _sel = _sel!.copy(start: ns);
              _ranged = true;
            });
          },
          onVerticalDragEnd: (_) => setState(() => _sel = _sel!.copy(start: _snapRound(_sel!.start))),
          child: Align(alignment: AlignmentDirectional.centerStart, child: knob()),
        ),
      ),
      // المقبض السفلي (نهاية الوقت) عند الحافة السفلى من جهة النهاية
      PositionedDirectional(
        top: bottom - handle / 2,
        end: 2,
        width: handle * 2,
        height: handle,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: (d) {
            final ne = (_sel!.end + d.delta.dy / hourH * 60).clamp(_sel!.start + snap, 1440.0);
            setState(() {
              _sel = _sel!.copy(end: ne);
              _ranged = true;
            });
          },
          onVerticalDragEnd: (_) => setState(() => _sel = _sel!.copy(end: _snapRound(_sel!.end))),
          child: Align(alignment: AlignmentDirectional.centerEnd, child: knob()),
        ),
      ),
    ];
  }

  List<_CCol> _lastCols = const [];
}

/// يرسم خطوط الساعات وأنصافها وتظليل ساعات خارج الدوام.
class _GridPainter extends CustomPainter {
  _GridPainter({required this.hourH, required this.line, required this.off, required this.shade, required this.drawStart});
  final double hourH;
  final Color line;
  final List<(int, int)> off;
  final Color shade;
  final bool drawStart;

  @override
  void paint(Canvas canvas, Size size) {
    final sp = Paint()..color = shade;
    for (final o in off) {
      canvas.drawRect(Rect.fromLTRB(0, o.$1 / 60 * hourH, size.width, o.$2 / 60 * hourH), sp);
    }
    final p = Paint()
      ..color = line
      ..strokeWidth = 1;
    final half = Paint()
      ..color = line.withValues(alpha: line.a * 0.45)
      ..strokeWidth = 1;
    for (var h = 0; h <= 24; h++) {
      final y = h * hourH;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
      if (h < 24) canvas.drawLine(Offset(0, y + hourH / 2), Offset(size.width, y + hourH / 2), half);
    }
    if (drawStart) {
      canvas.drawLine(const Offset(0, 0), Offset(0, size.height), p);
      canvas.drawLine(Offset(size.width, 0), Offset(size.width, size.height), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.off != off || old.line != line || old.shade != shade || old.hourH != hourH;
}

class _Block extends StatelessWidget {
  const _Block({required this.appt, required this.service, required this.color, required this.width, required this.height, required this.onTap});
  final Appointment appt;
  final ServiceItem? service;
  final Color color;
  final double width;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ar = context.ar;
    final faded = appt.status == BookingStatus.cancelled || appt.status == BookingStatus.noShow;
    final done = appt.status == BookingStatus.completed;
    Widget box({double opacity = 1}) => Opacity(
      opacity: opacity,
      child: Container(
        width: width,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          color: appt.isBlock ? color.withValues(alpha: 0.28) : color.withValues(alpha: faded ? 0.28 : 0.9),
          border: BorderDirectional(start: BorderSide(color: appt.isBlock ? color : Colors.white.withValues(alpha: 0.85), width: 3)),
        ),
        child: ClipRect(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (appt.isBlock) const Padding(padding: EdgeInsetsDirectional.only(end: 3), child: Icon(Icons.block_rounded, size: 12)),
                  Expanded(
                    child: Text(
                      appt.customerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: appt.isBlock ? null : Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        decoration: faded ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                  if (done) const Icon(Icons.check_circle_rounded, size: 12, color: Colors.white),
                  if (appt.confirmSentAt != null) const Icon(Icons.done_all_rounded, size: 12, color: Colors.white),
                  if (appt.reminderSentAt != null) const Icon(Icons.notifications_active_rounded, size: 12, color: Colors.white),
                ],
              ),
              if (height > 40 && service != null)
                Text(
                  service!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: 11),
                ),
              if (height > 56)
                Text(
                  TimeFmt.range(appt.start, appt.end, ar: ar),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: appt.isBlock ? null : Colors.white.withValues(alpha: 0.85), fontSize: 10.5),
                ),
            ],
          ),
        ),
      ),
    );
    return LongPressDraggable<Appointment>(
      data: appt,
      feedback: Material(color: Colors.transparent, elevation: 6, child: box()),
      childWhenDragging: box(opacity: 0.3),
      onDragStarted: () => HapticFeedback.mediumImpact(),
      child: GestureDetector(onTap: onTap, child: box()),
    );
  }
}

({DateTime s, DateTime e})? _segment(Appointment a, DateTime day) {
  final ds = TimeFmt.dayStart(day), de = TimeFmt.dayEnd(day);
  if (!a.start.isBefore(de) || !a.end.isAfter(ds)) return null;
  return (s: a.start.isBefore(ds) ? ds : a.start, e: a.end.isAfter(de) ? de : a.end);
}
