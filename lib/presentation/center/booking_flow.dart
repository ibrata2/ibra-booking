import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/booking_controller.dart';
import '../../core/l10n/tr.dart';
import '../../core/time/time_format.dart';
import '../../domain/entities/entities.dart';
import '../../domain/logic/scheduling.dart';
import '../../services/customer_message.dart';
import '../providers.dart';
import '../screens/appointment_form_screen.dart' show RecurrenceEditor;
import '../widgets/common.dart';

/// مسودة حجز تمر بخطوات Setmore: (خدمة ← زبون ← شاشة الموعد).
class BookingDraft {
  DateTime start;
  DateTime end;
  int? staffId;

  /// true = الوقت حُدِّد بالسحب على الجدول فيبقى كما هو؛ false = تُعتمد مدة الخدمة.
  bool keepRange;
  BookingDraft({required this.start, required this.end, this.staffId, this.keepRange = false});
}

/// صورة/لون الخدمة كدائرة (مثل Setmore).
class ServiceAvatar extends StatelessWidget {
  const ServiceAvatar({super.key, required this.service, this.size = 46});
  final ServiceItem? service;
  final double size;

  @override
  Widget build(BuildContext context) {
    final sv = service;
    final color = Color(sv?.color ?? 0xFF9E9E9E);
    final img = sv?.imagePath ?? '';
    if (img.isNotEmpty && File(img).existsSync()) {
      return ClipOval(
        child: Image.file(File(img), width: size, height: size, fit: BoxFit.cover, cacheWidth: (size * 3).round()),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.18)),
      child: Center(
        child: Container(
          width: size * 0.36,
          height: size * 0.36,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
      ),
    );
  }
}

class CustomerAvatar extends StatelessWidget {
  const CustomerAvatar({super.key, required this.name, this.size = 44});
  final String name;
  final double size;

  static String initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.characters.take(2).toString();
    return '${parts[0].characters.first}${parts[1].characters.first}';
  }

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: size / 2,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Text(
      initials(name),
      style: TextStyle(fontSize: size * 0.32, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface),
    ),
  );
}

// ------------------------------------------------------------------ نافذة النوع

enum BookingKind { service, event }

/// القائمة التي تظهر بعد تحديد الوقت: خدمة / حدث.
Future<BookingKind?> pickBookingKind(BuildContext context) => showModalBottomSheet<BookingKind>(
  context: context,
  builder: (c) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.format_list_bulleted_rounded),
          title: Text(c.t('kind_service'), style: const TextStyle(fontSize: 17)),
          subtitle: Text(c.t('kind_service_hint')),
          onTap: () => Navigator.pop(c, BookingKind.service),
        ),
        ListTile(
          leading: const Icon(Icons.event_busy_rounded),
          title: Text(c.t('kind_event'), style: const TextStyle(fontSize: 17)),
          subtitle: Text(c.t('kind_event_hint')),
          onTap: () => Navigator.pop(c, BookingKind.event),
        ),
        const SizedBox(height: 8),
      ],
    ),
  ),
);

/// يبدأ الحجز من وقت محدد على التقويم (أو من زر +).
Future<void> startCenterBooking(BuildContext context, WidgetRef ref, BookingDraft draft, {bool askKind = true}) async {
  final kind = askKind ? await pickBookingKind(context) : BookingKind.service;
  if (kind == null || !context.mounted) return;
  if (kind == BookingKind.event) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => CenterAppointmentScreen(draft: draft, isEvent: true)));
    return;
  }
  final sv = await Navigator.push<ServiceItem>(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => ServicePickerScreen(staffId: draft.staffId)));
  if (sv == null || !context.mounted) return;
  final cu = await Navigator.push<Customer>(context, MaterialPageRoute(builder: (_) => const CustomerPickerScreen()));
  if (cu == null || !context.mounted) return;
  if (!draft.keepRange) draft.end = draft.start.add(Duration(minutes: sv.durationMin));
  // إذا الموظف المختار ما يقدم الخدمة، أو ماكو موظف: أول موظف يقدمها
  final staff = (ref.read(staffProvider).value ?? const <Staff>[]).where((x) => x.active && sv.offeredBy(x.id)).toList();
  if (draft.staffId == null || !sv.offeredBy(draft.staffId)) {
    if (staff.isNotEmpty && (draft.staffId == null || staff.every((x) => x.id != draft.staffId))) draft.staffId = staff.first.id;
  }
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => CenterAppointmentScreen(draft: draft, service: sv, customer: cu),
    ),
  );
}

// ------------------------------------------------------------------ اختيار الخدمة

class ServicePickerScreen extends ConsumerStatefulWidget {
  const ServicePickerScreen({super.key, this.staffId});
  final int? staffId;
  @override
  ConsumerState<ServicePickerScreen> createState() => _ServicePickerScreenState();
}

class _ServicePickerScreenState extends ConsumerState<ServicePickerScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final sym = ref.watch(settingsProvider).currencySymbol;
    final all = (ref.watch(servicesProvider).value ?? const <ServiceItem>[]).where((x) => x.active).toList();
    final list = all.where((x) => _q.isEmpty || x.name.contains(_q)).toList()
      // خدمات الموظف المختار أولاً
      ..sort((a, b) => (b.offeredBy(widget.staffId) ? 1 : 0) - (a.offeredBy(widget.staffId) ? 1 : 0));
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
        title: Text(context.t('select_service')),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              onChanged: (v) => setState(() => _q = v.trim()),
              decoration: InputDecoration(hintText: context.t('search'), prefixIcon: const Icon(Icons.search_rounded)),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? EmptyState(icon: Icons.design_services_rounded, text: context.t('no_services_hint'))
                : ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (c, i) {
                      final x = list[i];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        leading: ServiceAvatar(service: x, size: 52),
                        title: Text(x.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        subtitle: Text(
                          '${TimeFmt.human(Duration(minutes: x.durationMin), ar: context.ar)} · ${x.price > 0 ? MoneyFmt.format(x.price, sym) : context.t('free')}',
                        ),
                        trailing: Icon(context.ar ? Icons.chevron_left_rounded : Icons.chevron_right_rounded),
                        onTap: () => Navigator.pop(context, x),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ اختيار الزبون

class CustomerPickerScreen extends ConsumerStatefulWidget {
  const CustomerPickerScreen({super.key});
  @override
  ConsumerState<CustomerPickerScreen> createState() => _CustomerPickerScreenState();
}

class _CustomerPickerScreenState extends ConsumerState<CustomerPickerScreen> {
  String _q = '';

  Future<void> _addNew() async {
    final name = TextEditingController(text: _q);
    final phone = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(c.t('add_new_customer')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              decoration: InputDecoration(labelText: c.t('customer_name'), prefixIcon: const Icon(Icons.person_rounded)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: c.t('phone'), prefixIcon: const Icon(Icons.phone_rounded)),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.t('save'))),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    final repo = ref.read(customerRepoProvider);
    final id = await repo.findOrCreate(name: name.text.trim(), phone: phone.text.trim());
    ref.read(dataVersionProvider.notifier).bump();
    final cu = await repo.byId(id);
    if (mounted && cu != null) Navigator.pop(context, cu);
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(customersProvider).value ?? const <Customer>[];
    final list = all.where((c) => _q.isEmpty || c.name.contains(_q) || c.phone.contains(_q)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.t('select_customer'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: TextField(
              autofocus: false,
              onChanged: (v) => setState(() => _q = v.trim()),
              decoration: InputDecoration(hintText: context.t('search'), prefixIcon: const Icon(Icons.search_rounded)),
            ),
          ),
          ListTile(
            leading: const SizedBox(width: 44, child: Icon(Icons.add_rounded)),
            title: Text(context.t('add_new_customer'), style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: _addNew,
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (c, i) {
                final cu = list[i];
                return ListTile(
                  leading: CustomerAvatar(name: cu.name),
                  title: Text(cu.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: cu.phone.isEmpty ? null : Text(cu.phone, textDirection: TextDirection.ltr),
                  trailing: Icon(context.ar ? Icons.chevron_left_rounded : Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(context, cu),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ شاشة الموعد

/// شاشة الموعد (مثل Setmore): الخدمة، الكلفة والمدة، التاريخ، التكرار، الزبون، الملاحظات، الحالة، الموظف، ثم «إنشاء».
class CenterAppointmentScreen extends ConsumerStatefulWidget {
  const CenterAppointmentScreen({super.key, this.draft, this.service, this.customer, this.appointment, this.isEvent = false});
  final BookingDraft? draft;
  final ServiceItem? service;
  final Customer? customer;

  /// للتعديل على موعد موجود.
  final Appointment? appointment;
  final bool isEvent;

  @override
  ConsumerState<CenterAppointmentScreen> createState() => _CenterAppointmentScreenState();
}

class _CenterAppointmentScreenState extends ConsumerState<CenterAppointmentScreen> {
  late DateTime _start;
  late DateTime _end;
  int? _staffId;
  int? _serviceId;
  int? _customerId;
  String _customerName = '';
  String _phone = '';
  late bool _isEvent;
  BookingStatus _status = BookingStatus.confirmed;
  RecurrenceRule _rule = const RecurrenceRule();
  final _fee = TextEditingController();
  final _deposit = TextEditingController();
  final _notes = TextEditingController();
  final _title = TextEditingController();
  bool _sendConfirm = true;
  bool _saving = false;

  bool get _editing => widget.appointment != null;

  @override
  void initState() {
    super.initState();
    final a = widget.appointment;
    final s = ref.read(settingsProvider);
    _sendConfirm = s.askConfirmAfterBooking;
    if (a != null) {
      _start = a.start;
      _end = a.end;
      _staffId = a.staffId;
      _serviceId = a.serviceId;
      _customerId = a.customerId;
      _customerName = a.customerName;
      _phone = a.phone;
      _isEvent = a.isBlock;
      _status = a.status;
      _fee.text = a.fee == 0 ? '' : _numText(a.fee);
      _deposit.text = a.deposit == 0 ? '' : _numText(a.deposit);
      _notes.text = a.notes;
      if (a.isBlock) _title.text = a.customerName;
      _sendConfirm = false;
    } else {
      final d = widget.draft!;
      _start = d.start;
      _end = d.end;
      _staffId = d.staffId;
      _isEvent = widget.isEvent;
      final sv = widget.service;
      _serviceId = sv?.id;
      if (sv != null && sv.price > 0) _fee.text = _numText(sv.price);
      final cu = widget.customer;
      _customerId = cu?.id;
      _customerName = cu?.name ?? '';
      _phone = cu?.phone ?? '';
    }
  }

  static String _numText(double v) => MoneyFmt.number(v).replaceAll(',', '');
  double _num(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '').trim()) ?? 0;

  @override
  void dispose() {
    for (final c in [_fee, _deposit, _notes, _title]) {
      c.dispose();
    }
    super.dispose();
  }

  ServiceItem? get _service => (ref.read(servicesProvider).value ?? const <ServiceItem>[]).where((x) => x.id == _serviceId).firstOrNull;
  Staff? get _staff => (ref.read(staffProvider).value ?? const <Staff>[]).where((x) => x.id == _staffId).firstOrNull;

  Future<void> _changeService() async {
    final sv = await Navigator.push<ServiceItem>(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => ServicePickerScreen(staffId: _staffId)));
    if (sv == null) return;
    final prev = _service;
    setState(() {
      _serviceId = sv.id;
      if (_fee.text.trim().isEmpty || (prev != null && _num(_fee) == prev.price)) _fee.text = sv.price > 0 ? _numText(sv.price) : '';
    });
  }

  Future<void> _changeCustomer() async {
    final cu = await Navigator.push<Customer>(context, MaterialPageRoute(builder: (_) => const CustomerPickerScreen()));
    if (cu == null) return;
    setState(() {
      _customerId = cu.id;
      _customerName = cu.name;
      _phone = cu.phone;
    });
  }

  Future<void> _changeDuration() async {
    const opts = [15, 30, 45, 60, 90, 120, 150, 180, 240, 300, 360, 420];
    final ar = context.ar;
    final m = await showModalBottomSheet<int>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final o in opts)
              ListTile(
                title: Text(TimeFmt.human(Duration(minutes: o), ar: ar)),
                trailing: _end.difference(_start).inMinutes == o ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(c, o),
              ),
          ],
        ),
      ),
    );
    if (m != null) setState(() => _end = _start.add(Duration(minutes: m)));
  }

  Future<void> _changeDate() async {
    final d = await showDatePicker(context: context, initialDate: _start, firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (d == null || !mounted) return;
    final t = await pickTime12(context, TimeOfDay.fromDateTime(_start));
    if (t == null || !mounted) return;
    final dur = _end.difference(_start);
    setState(() {
      _start = DateTime(d.year, d.month, d.day, t.hour, t.minute);
      _end = _start.add(dur);
    });
  }

  Future<void> _changeEnd() async {
    final t = await pickTime12(context, TimeOfDay.fromDateTime(_end));
    if (t == null) return;
    var e = DateTime(_start.year, _start.month, _start.day, t.hour, t.minute);
    if (!e.isAfter(_start)) e = e.add(const Duration(days: 1));
    setState(() => _end = e);
  }

  Future<void> _changeStaff() async {
    final staff = (ref.read(staffProvider).value ?? const <Staff>[]).where((x) => x.active).toList();
    final id = await showModalBottomSheet<int>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final x in staff)
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Color(x.color),
                  child: Text(CustomerAvatar.initials(x.name), style: const TextStyle(color: Colors.white, fontSize: 13)),
                ),
                title: Text(x.name),
                subtitle: x.role.isEmpty ? null : Text(x.role),
                trailing: x.id == _staffId ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(c, x.id),
              ),
          ],
        ),
      ),
    );
    if (id != null) setState(() => _staffId = id);
  }

  Future<void> _changeStatus() async {
    final s = await showModalBottomSheet<BookingStatus>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final s in [
              BookingStatus.confirmed,
              BookingStatus.pending,
              BookingStatus.completed,
              BookingStatus.postponed,
              BookingStatus.cancelled,
              BookingStatus.noShow,
            ])
              ListTile(
                leading: Icon(statusIcon(s), color: statusColor(s)),
                title: Text(c.t('st_${s.name}')),
                trailing: _status == s ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(c, s),
              ),
          ],
        ),
      ),
    );
    if (s != null) setState(() => _status = s);
  }

  Future<void> _changeRepeat() async {
    var rule = _rule;
    final r = await showModalBottomSheet<RecurrenceRule>(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RecurrenceEditor(rule: rule, start: _start, onChanged: (v) => set(() => rule = v)),
                const SizedBox(height: 12),
                FilledButton(onPressed: () => Navigator.pop(c, rule), child: Text(c.t('ok'))),
              ],
            ),
          ),
        ),
      ),
    );
    if (r != null) setState(() => _rule = r);
  }

  Appointment _build() {
    final now = DateTime.now();
    final base = widget.appointment;
    final event = _isEvent;
    if (base != null) {
      // تعديل: نحافظ على بقية الحقول (المكان، الإحداثيات، الصوت...)
      return base.copyWith(
        customerId: event ? null : _customerId,
        staffId: _staffId,
        clearStaff: _staffId == null,
        serviceId: event ? null : _serviceId,
        clearService: event || _serviceId == null,
        customerName: event ? (_title.text.trim().isEmpty ? context.t('kind_event') : _title.text.trim()) : _customerName,
        phone: event ? '' : _phone,
        start: _start,
        end: _end,
        fee: event ? 0 : _num(_fee),
        deposit: event ? 0 : _num(_deposit),
        notes: _notes.text.trim(),
        status: _status,
        isBlock: event,
        updatedAt: now,
      );
    }
    return Appointment(
      id: base?.id,
      customerId: event ? null : _customerId,
      staffId: _staffId,
      serviceId: event ? null : _serviceId,
      customerName: event ? (_title.text.trim().isEmpty ? context.t('kind_event') : _title.text.trim()) : _customerName,
      phone: event ? '' : _phone,
      phone2: base?.phone2 ?? '',
      categoryId: base?.categoryId,
      start: _start,
      end: _end,
      fee: event ? 0 : _num(_fee),
      deposit: event ? 0 : _num(_deposit),
      notes: _notes.text.trim(),
      status: _status,
      recurrenceId: base?.recurrenceId,
      reminderOverride: base?.reminderOverride,
      soundKey: base?.soundKey,
      isBlock: event,
      confirmSentAt: base?.confirmSentAt,
      reminderSentAt: base?.reminderSentAt,
      createdAt: base?.createdAt ?? now,
      updatedAt: now,
    );
  }

  Future<void> _save() async {
    if (!_isEvent && _customerName.trim().isEmpty) {
      toast(context, context.t('select_customer'));
      return;
    }
    final staffList = (ref.read(staffProvider).value ?? const <Staff>[]).where((x) => x.active).toList();
    if (staffList.isNotEmpty && _staffId == null) {
      toast(context, context.t('staff_required'));
      return;
    }
    final a = _build();
    final ctrl = ref.read(bookingControllerProvider);
    final st = _staff;
    if (st != null && !_isEvent && !st.hours.covers(a.start, a.end)) {
      final go = await confirmDialog(
        context,
        title: context.t('outside_hours_title'),
        message: context.t('outside_hours_msg', {'name': st.name}),
        ok: context.t('save_anyway'),
      );
      if (!go || !mounted) return;
    }
    setState(() => _saving = true);
    try {
      final starts = !_editing && !_rule.isNone ? _rule.expand(a.start) : [a.start];
      final found = <ConflictInfo>[];
      for (final s in starts.take(60)) {
        found.addAll(await ctrl.conflicts(s, s.add(a.duration), ignoreIds: {if (a.id != null) a.id!}, staffId: _staffId));
      }
      if (found.isNotEmpty && mounted) {
        final ar = context.ar;
        final go = await confirmDialog(
          context,
          title: context.t('conflict_title'),
          message: found
              .take(6)
              .map((c) => '• ${c.other.customerName} — ${TimeFmt.date(c.other.start, ar: ar)} ${TimeFmt.range(c.other.start, c.other.end, ar: ar)}')
              .join('\n'),
          ok: context.t('save_anyway'),
        );
        if (!go) {
          setState(() => _saving = false);
          return;
        }
      }
      var applySeries = false;
      if (_editing && a.recurrenceId != null && mounted) {
        final r = await showDialog<int>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(c.t('recurring_edit_title')),
            content: Text(c.t('recurring_edit_msg')),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(c, 1), child: Text(c.t('this_only'))),
              FilledButton(onPressed: () => Navigator.pop(c, 2), child: Text(c.t('all_series'))),
            ],
          ),
        );
        applySeries = r == 2;
      }
      final id = await ctrl.save(a, rule: _editing ? null : _rule, applyToSeries: applySeries);
      if (!mounted) return;
      toast(context, context.t(_editing ? 'saved' : 'booking_added'));
      if (_sendConfirm && !_isEvent && _phone.trim().isNotEmpty) {
        final saved = await ref.read(appointmentRepoProvider).byId(id);
        if (saved != null && mounted) await sendCustomerMessage(context, ref, saved, CustomerMessageKind.confirm);
      }
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) toast(context, '${context.t('error')}: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.ar;
    final settings = ref.watch(settingsProvider);
    ref.watch(servicesProvider);
    ref.watch(staffProvider);
    final sv = _service;
    final st = _staff;
    final chevron = Icon(ar ? Icons.chevron_left_rounded : Icons.chevron_right_rounded);
    final label = TextStyle(color: Theme.of(context).hintColor, fontSize: 13);
    const value = TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600);
    Widget row({required Widget leading, required String title, required String text, VoidCallback? onTap, Widget? trailing}) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          children: [
            SizedBox(width: 36, child: Center(child: leading)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: label),
                  const SizedBox(height: 2),
                  Text(text, style: value),
                ],
              ),
            ),
            ?trailing ?? (onTap == null ? null : chevron),
          ],
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
        title: Text(context.t(_isEvent ? 'kind_event' : 'appointment')),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.t(_editing ? 'save' : 'create')),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          if (_isEvent)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
              child: TextField(
                controller: _title,
                autofocus: !_editing,
                decoration: InputDecoration(labelText: context.t('event_title'), hintText: context.t('event_title_hint')),
              ),
            )
          else ...[
            row(
              leading: ServiceAvatar(service: sv, size: 28),
              title: context.t('service'),
              text: sv?.name ?? context.t('choose_service'),
              onTap: _changeService,
            ),
            if (settings.showFinance)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(68, 0, 18, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _fee,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: context.t('cost'), suffixText: settings.currencySymbol, isDense: true),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _deposit,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: context.t('deposit'), suffixText: settings.currencySymbol, isDense: true),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          row(
            leading: const Icon(Icons.timelapse_rounded),
            title: context.t('duration'),
            text: TimeFmt.human(_end.difference(_start), ar: ar),
            onTap: _changeDuration,
          ),
          row(
            leading: const Icon(Icons.schedule_rounded),
            title: context.t('date_time'),
            text: '${TimeFmt.dateLong(_start, ar: ar)}\n${TimeFmt.range(_start, _end, ar: ar)}',
            onTap: _changeDate,
            trailing: IconButton(tooltip: context.t('end_time'), onPressed: _changeEnd, icon: const Icon(Icons.more_time_rounded)),
          ),
          if (!_editing)
            row(
              leading: const Icon(Icons.repeat_rounded),
              title: context.t('repeat'),
              text: _rule.isNone
                  ? context.t('rec_none')
                  : '${context.t('rec_${_rule.type.name}')} • ${context.t('occurrences', {'n': _rule.expand(_start).length})}',
              onTap: _changeRepeat,
            ),
          if (!_isEvent) ...[
            row(leading: const Icon(Icons.person_outline_rounded), title: context.t('customer'), text: context.t('select_customer'), onTap: _changeCustomer),
            if (_customerName.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(68, 0, 8, 8),
                child: Row(
                  children: [
                    CustomerAvatar(name: _customerName),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_customerName, style: value),
                          if (_phone.isNotEmpty) Text(_phone, textDirection: TextDirection.ltr, style: label),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() {
                        _customerId = null;
                        _customerName = '';
                        _phone = '';
                      }),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
            child: TextField(
              controller: _notes,
              minLines: 1,
              maxLines: 4,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.notes_rounded), hintText: context.t('notes_hint')),
            ),
          ),
          if (!_isEvent)
            row(
              leading: Icon(statusIcon(_status), color: statusColor(_status)),
              title: context.t('status'),
              text: context.t('st_${_status.name}'),
              onTap: _changeStatus,
            ),
          row(
            leading: CircleAvatar(
              radius: 15,
              backgroundColor: Color(st?.color ?? 0xFF9E9E9E),
              child: Text(st == null ? '?' : CustomerAvatar.initials(st.name), style: const TextStyle(color: Colors.white, fontSize: 11)),
            ),
            title: context.t('staff_member'),
            text: st?.name ?? context.t('unassigned'),
            onTap: _changeStaff,
          ),
          if (!_isEvent && !_editing && _phone.trim().isNotEmpty)
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18),
              secondary: const Icon(Icons.mark_chat_read_rounded, color: Color(0xFF25D366)),
              value: _sendConfirm,
              title: Text(context.t('send_confirm_after')),
              subtitle: Text(context.t('send_confirm_after_hint')),
              onChanged: (v) => setState(() => _sendConfirm = v),
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ إرسال الرسائل

/// يجهز رسالة التأكيد أو التذكير، يعرضها للمراجعة، يرسلها، ويسجل وقت الإرسال.
Future<void> sendCustomerMessage(BuildContext context, WidgetRef ref, Appointment a, CustomerMessageKind kind) async {
  if (a.phone.trim().isEmpty) {
    toast(context, context.t('no_phone'));
    return;
  }
  final s = ref.read(settingsProvider);
  final sv = (ref.read(servicesProvider).value ?? const <ServiceItem>[]).where((x) => x.id == a.serviceId).firstOrNull;
  final st = (ref.read(staffProvider).value ?? const <Staff>[]).where((x) => x.id == a.staffId).firstOrNull;
  final ctrl = TextEditingController(
    text: MessageTemplate.render(template: MessageTemplate.template(kind, s), appt: a, settings: s, service: sv, staff: st),
  );
  final go = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (c) => Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(c).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              c.t(kind == CustomerMessageKind.confirm ? 'send_confirm' : 'send_reminder'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text('${a.customerName} • ${a.phone}', style: TextStyle(color: Theme.of(c).hintColor)),
            const SizedBox(height: 10),
            TextField(controller: ctrl, minLines: 5, maxLines: 12),
            if (s.centerAddress.isEmpty || s.centerName.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(c.t('center_info_missing'), style: const TextStyle(color: Colors.orange, fontSize: 12.5)),
              ),
            const SizedBox(height: 12),
            Builder(
              builder: (c) {
                final wa = s.msgChannel != 'sms';
                final waBtn = wa
                    ? FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: const Color(0xFF25D366)),
                        onPressed: () => Navigator.pop(c, 'whatsapp'),
                        icon: const Icon(Icons.chat_rounded),
                        label: Text(c.t('whatsapp')),
                      )
                    : OutlinedButton.icon(onPressed: () => Navigator.pop(c, 'whatsapp'), icon: const Icon(Icons.chat_rounded), label: Text(c.t('whatsapp')));
                final smsBtn = wa
                    ? OutlinedButton.icon(onPressed: () => Navigator.pop(c, 'sms'), icon: const Icon(Icons.sms_rounded), label: Text(c.t('sms_msg')))
                    : FilledButton.icon(onPressed: () => Navigator.pop(c, 'sms'), icon: const Icon(Icons.sms_rounded), label: Text(c.t('sms_msg')));
                return Row(
                  children: [
                    Expanded(child: wa ? waBtn : smsBtn),
                    const SizedBox(width: 10),
                    Expanded(child: wa ? smsBtn : waBtn),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
  if (go == null || !context.mounted) return;
  final ok = await CustomerMessage.send(context, phone: a.phone, text: ctrl.text, channel: go);
  if (!ok) {
    if (context.mounted) toast(context, context.t('send_failed'));
    return;
  }
  final now = DateTime.now();
  final upd = kind == CustomerMessageKind.confirm ? a.copyWith(confirmSentAt: now) : a.copyWith(reminderSentAt: now);
  await ref.read(appointmentRepoProvider).save(upd);
  ref.read(dataVersionProvider.notifier).bump();
}
