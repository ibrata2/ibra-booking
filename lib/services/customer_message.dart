import 'package:flutter/material.dart';

import '../core/l10n/tr.dart';
import 'launcher_service.dart';

export '../domain/logic/message_template.dart';

/// إرسال رسائل الزبون (تأكيد/تذكير) عبر واتساب أو SMS — نسخة المركز.
class CustomerMessage {
  CustomerMessage._();

  /// يفتح واتساب أو الرسائل والنص جاهز. يعيد true إذا انفتح التطبيق.
  static Future<bool> send(BuildContext context, {required String phone, required String text, required String channel}) async {
    var ch = channel;
    if (ch == 'ask') {
      final picked = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(c.t('send_via'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
              ListTile(
                leading: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
                title: Text(c.t('whatsapp')),
                onTap: () => Navigator.pop(c, 'whatsapp'),
              ),
              ListTile(leading: const Icon(Icons.sms_rounded), title: Text(c.t('sms_msg')), onTap: () => Navigator.pop(c, 'sms')),
            ],
          ),
        ),
      );
      if (picked == null) return false;
      ch = picked;
    }
    try {
      return ch == 'sms' ? await Launcher.sms(phone, text) : await Launcher.whatsapp(phone, text);
    } catch (_) {
      return false;
    }
  }
}
