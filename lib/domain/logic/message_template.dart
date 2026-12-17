import '../../core/time/time_format.dart';
import '../entities/entities.dart';

enum CustomerMessageKind { confirm, reminder }

/// رسائل الزبون (تأكيد الحجز والتذكير) عبر واتساب أو SMS — نسخة المركز.
///
/// القوالب تستخدم كلمات بين قوسين تُعوَّض تلقائياً:
/// {الاسم} {المركز} {الخدمة} {الموظف} {اليوم} {التاريخ} {الوقت} {النهاية} {متى} {قبل} {العنوان} {الموقع}
class MessageTemplate {
  MessageTemplate._();

  static const placeholders = ['{الاسم}', '{المركز}', '{الخدمة}', '{الموظف}', '{متى}', '{اليوم}', '{التاريخ}', '{الوقت}', '{قبل}', '{العنوان}', '{الموقع}'];

  static String defaultConfirm(bool ar) => ar
      ? 'مرحباً {الاسم} 🌸\n'
            'تم تأكيد حجزك في {المركز} ✅\n'
            '📅 يوم {اليوم} {التاريخ}\n'
            '⏰ الساعة {الوقت}\n'
            '💅 الخدمة: {الخدمة}\n'
            '⚠️ يرجى التواجد قبل الموعد بـ {قبل} دقيقة\n'
            '📍 العنوان: {العنوان}\n'
            '🗺 الموقع: {الموقع}'
      : 'Hello {الاسم} 🌸\n'
            'Your booking at {المركز} is confirmed ✅\n'
            '📅 {اليوم} {التاريخ}\n'
            '⏰ {الوقت}\n'
            '💅 Service: {الخدمة}\n'
            '⚠️ Please arrive {قبل} minutes early\n'
            '📍 Address: {العنوان}\n'
            '🗺 Location: {الموقع}';

  static String defaultReminder(bool ar) => ar
      ? 'تذكير 🔔\n'
            'مرحباً {الاسم}، لديكم حجز {متى} في {المركز}\n'
            '⏰ الساعة {الوقت}\n'
            '💅 الخدمة: {الخدمة}\n'
            '⚠️ يرجى التواجد قبل الموعد بـ {قبل} دقيقة\n'
            '📍 العنوان: {العنوان}\n'
            '🗺 الموقع: {الموقع}'
      : 'Reminder 🔔\n'
            'Hello {الاسم}, you have a booking {متى} at {المركز}\n'
            '⏰ {الوقت}\n'
            '💅 Service: {الخدمة}\n'
            '⚠️ Please arrive {قبل} minutes early\n'
            '📍 Address: {العنوان}\n'
            '🗺 Location: {الموقع}';

  static String defaultTemplate(CustomerMessageKind k, bool ar) => k == CustomerMessageKind.confirm ? defaultConfirm(ar) : defaultReminder(ar);

  static String template(CustomerMessageKind k, AppSettings s) {
    final custom = k == CustomerMessageKind.confirm ? s.confirmTemplate : s.reminderTemplate;
    if (custom.trim().isNotEmpty) return custom;
    return k == CustomerMessageKind.confirm ? defaultConfirm(s.isArabic) : defaultReminder(s.isArabic);
  }

  /// «اليوم» / «غداً» / «يوم الخميس 17 كانون الأول».
  static String when(DateTime start, DateTime now, bool ar) {
    final d = TimeFmt.dayStart(start).difference(TimeFmt.dayStart(now)).inDays;
    if (d == 0) return ar ? 'اليوم' : 'today';
    if (d == 1) return ar ? 'غداً' : 'tomorrow';
    return ar ? 'يوم ${TimeFmt.weekday(start.weekday)} ${TimeFmt.date(start)}' : 'on ${TimeFmt.dateLong(start, ar: false)}';
  }

  /// يعوّض الكلمات، ويحذف الأسطر التي بقيت قيمتها فارغة (مثل الموقع إذا لم يُضبط).
  static String render({
    required String template,
    required Appointment appt,
    required AppSettings settings,
    ServiceItem? service,
    Staff? staff,
    DateTime? now,
  }) {
    final ar = settings.isArabic;
    final values = <String, String>{
      '{الاسم}': appt.customerName.trim(),
      '{المركز}': settings.centerName.trim(),
      '{الخدمة}': service?.name ?? '',
      '{الموظف}': staff?.name ?? '',
      '{متى}': when(appt.start, now ?? DateTime.now(), ar),
      '{اليوم}': TimeFmt.weekday(appt.start.weekday, ar: ar),
      '{التاريخ}': TimeFmt.date(appt.start, ar: ar),
      '{الوقت}': TimeFmt.time(appt.start, ar: ar),
      '{النهاية}': TimeFmt.time(appt.end, ar: ar),
      '{قبل}': '${settings.arriveEarlyMin}',
      '{العنوان}': settings.centerAddress.trim(),
      '{الموقع}': settings.centerMapUrl.trim(),
    };
    // أسطر تُحذف إذا كانت قيمتها فارغة (مثلاً لم يُضبط الموقع)
    const optional = {'{الخدمة}', '{الموظف}', '{العنوان}', '{الموقع}'};
    final out = <String>[];
    for (final line in template.split('\n')) {
      if (optional.any((k) => line.contains(k) && values[k]!.isEmpty)) continue;
      if (line.contains('{قبل}') && settings.arriveEarlyMin <= 0) continue;
      var l = line;
      values.forEach((k, v) => l = l.replaceAll(k, v));
      // «في {المركز}» بدون اسم مركز
      l = l.replaceAll(RegExp(r'\s+(في|at)\s*(?=[✅\s]*$)'), ' ');
      out.add(l.replaceAll(RegExp(r' {2,}'), ' ').trimRight());
    }
    return out.join('\n').trim();
  }
}
