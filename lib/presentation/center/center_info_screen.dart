import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/tr.dart';
import '../../domain/entities/entities.dart';
import '../../services/customer_message.dart';
import '../providers.dart';
import '../widgets/common.dart';

/// معلومات المركز (الاسم، العنوان، رابط الموقع) ونصوص رسائل التأكيد والتذكير التي تُرسل للزبون.
class CenterInfoScreen extends ConsumerStatefulWidget {
  const CenterInfoScreen({super.key});
  @override
  ConsumerState<CenterInfoScreen> createState() => _CenterInfoScreenState();
}

class _CenterInfoScreenState extends ConsumerState<CenterInfoScreen> {
  late final AppSettings _s0 = ref.read(settingsProvider);
  late final _name = TextEditingController(text: _s0.centerName);
  late final _address = TextEditingController(text: _s0.centerAddress);
  late final _map = TextEditingController(text: _s0.centerMapUrl);
  late final _confirm = TextEditingController(text: MessageTemplate.template(CustomerMessageKind.confirm, _s0));
  late final _reminder = TextEditingController(text: MessageTemplate.template(CustomerMessageKind.reminder, _s0));
  late int _early = _s0.arriveEarlyMin;
  late String _channel = _s0.msgChannel;
  late bool _ask = _s0.askConfirmAfterBooking;
  TextEditingController? _focused;

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _address, _map, _confirm, _reminder]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _address, _map, _confirm, _reminder]) {
      c.dispose();
    }
    super.dispose();
  }

  AppSettings _current() {
    final ar = context.ar;
    String keep(TextEditingController c, CustomerMessageKind k) {
      final t = c.text.trim();
      // إذا بقي النص الافتراضي نحفظه فارغاً ليتبع اللغة
      return t == MessageTemplate.defaultTemplate(k, ar).trim() ? '' : t;
    }

    return ref
        .read(settingsProvider)
        .copyWith(
          centerName: _name.text.trim(),
          centerAddress: _address.text.trim(),
          centerMapUrl: _map.text.trim(),
          arriveEarlyMin: _early,
          msgChannel: _channel,
          askConfirmAfterBooking: _ask,
          confirmTemplate: keep(_confirm, CustomerMessageKind.confirm),
          reminderTemplate: keep(_reminder, CustomerMessageKind.reminder),
        );
  }

  Future<void> _save() async {
    await ref.read(settingsProvider.notifier).set(_current());
    if (mounted) {
      toast(context, context.t('saved'));
      Navigator.pop(context);
    }
  }

  void _insert(String token) {
    final c = _focused ?? _confirm;
    final sel = c.selection;
    final text = c.text;
    final at = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    c.value = TextEditingValue(
      text: text.replaceRange(at, end, token),
      selection: TextSelection.collapsed(offset: at + token.length),
    );
  }

  String _preview(TextEditingController c) {
    final s = _current();
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day + 1, 16, 0);
    final a = Appointment(
      customerName: context.ar ? 'سارة' : 'Sara',
      phone: '07700000000',
      start: start,
      end: start.add(const Duration(hours: 1)),
      createdAt: now,
      updatedAt: now,
    );
    final sv = ServiceItem(name: context.ar ? 'تنظيف بشرة' : 'Facial', durationMin: 60);
    final st = Staff(name: context.ar ? 'روسم' : 'Rawsam', hours: WorkHours.standard(), createdAt: now);
    return MessageTemplate.render(template: c.text, appt: a, settings: s, service: sv, staff: st, now: now);
  }

  Widget _templateBox(String title, TextEditingController c, CustomerMessageKind kind) {
    return Glass(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ),
              TextButton.icon(
                onPressed: () => c.text = MessageTemplate.defaultTemplate(kind, context.ar),
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: Text(context.t('reset_default')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Focus(
            onFocusChange: (f) {
              if (f) _focused = c;
            },
            child: TextField(controller: c, minLines: 4, maxLines: 10),
          ),
          const SizedBox(height: 8),
          Text(context.t('preview'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5)),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFF25D366).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: Text(_preview(c), style: const TextStyle(height: 1.45)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('center_info')),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: FilledButton(onPressed: _save, child: Text(context.t('save'))),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          Glass(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: _name,
                  decoration: InputDecoration(labelText: context.t('center_name'), prefixIcon: const Icon(Icons.storefront_rounded)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _address,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: context.t('center_address'),
                    hintText: context.t('center_address_hint'),
                    prefixIcon: const Icon(Icons.place_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _map,
                  keyboardType: TextInputType.url,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: context.t('center_map_url'),
                    hintText: 'https://maps.app.goo.gl/...',
                    prefixIcon: const Icon(Icons.map_rounded),
                  ),
                ),
              ],
            ),
          ),
          Glass(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.t('arrive_early'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final m in [0, 5, 10, 15, 20, 30])
                      ChoiceChip(
                        label: Text(m == 0 ? context.t('none') : context.t('minutes_n', {'n': m})),
                        selected: _early == m,
                        onSelected: (_) => setState(() => _early = m),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(context.t('send_channel'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: 'whatsapp', label: Text(context.t('whatsapp')), icon: const Icon(Icons.chat_rounded)),
                    ButtonSegment(value: 'sms', label: Text(context.t('sms_msg')), icon: const Icon(Icons.sms_rounded)),
                    ButtonSegment(value: 'ask', label: Text(context.t('ask_each_time'))),
                  ],
                  selected: {_channel},
                  onSelectionChanged: (v) => setState(() => _channel = v.first),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _ask,
                  title: Text(context.t('send_confirm_after')),
                  subtitle: Text(context.t('send_confirm_after_hint')),
                  onChanged: (v) => setState(() => _ask = v),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(context.t('placeholders_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5)),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final p in MessageTemplate.placeholders) ActionChip(label: Text(p), onPressed: () => _insert(p))],
          ),
          const SizedBox(height: 12),
          _templateBox(context.t('confirm_template'), _confirm, CustomerMessageKind.confirm),
          _templateBox(context.t('reminder_template'), _reminder, CustomerMessageKind.reminder),
        ],
      ),
    );
  }
}
