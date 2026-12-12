import 'dart:convert';

import 'package:another_telephony/telephony.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taskbot_mms/taskbot_mms.dart';

import '../background/background.dart';
import '../pipeline/extractor.dart' show InputMessage;

/// One id per real SMS, the same whether it came from the live listener or
/// from an inbox scan, so the same SMS is never processed twice.
///
/// Android gives a live SMS no inbox number, so the id is built from what
/// both copies share: sender, text, and the day the SMS was sent.
/// [sentMs] is the "sent" time: the live listener's timestamp, which Android
/// also stores as the inbox's date_sent. Spaces are ignored because long SMS
/// parts are joined slightly differently by the two paths.
String smsMessageId(String address, String body, int sentMs) {
  final sent = DateTime.fromMillisecondsSinceEpoch(sentMs);
  final key =
      '${address.trim().toLowerCase()}|'
      '${body.replaceAll(RegExp(r'\s+'), '')}|'
      '${sent.year}-${sent.month}-${sent.day}';
  return 'sms_${sha1.convert(utf8.encode(key)).toString().substring(0, 24)}';
}

/// Converts an [SmsMessage] from Android into an [InputMessage].
InputMessage smsToInputMessage(SmsMessage m) {
  final dateMs = m.date ?? DateTime.now().millisecondsSinceEpoch;
  // Inbox rows have date_sent; live SMS put the sent time in "date".
  final sentMs = (m.dateSent ?? 0) > 0 ? m.dateSent! : dateMs;
  final from = m.address ?? 'Unknown sender';
  final body = m.body ?? '';
  return InputMessage(
    id: smsMessageId(from, body, sentMs),
    source: 'sms',
    from: from,
    receivedAt: DateTime.fromMillisecondsSinceEpoch(dateMs),
    body: body,
  );
}

/// Converts an MMS / RCS chat message into an [InputMessage]. It gets the
/// same kind of id as an SMS, so if the same text from the same sender also
/// arrives as an SMS (RCS falling back to SMS), it is processed only once.
InputMessage mmsToInputMessage(MmsMessage m) {
  final sentMs = m.dateSentMs > 0 ? m.dateSentMs : m.dateMs;
  return InputMessage(
    id: smsMessageId(m.from, m.text, sentMs),
    source: 'sms',
    from: m.from,
    receivedAt: DateTime.fromMillisecondsSinceEpoch(m.dateMs),
    body: m.text,
  );
}

/// "Same text on the same day": one key for a message however it reached
/// TaskBot (SMS, the MMS inbox, or a chat notification), so it is checked once.
/// A notification only shows the sender's name, not the number, so the
/// sender is not part of this key.
String messageTextKey(String body, int ms) {
  final day = DateTime.fromMillisecondsSinceEpoch(ms);
  final key =
      '${body.replaceAll(RegExp(r'\s+'), '')}|'
      '${day.year}-${day.month}-${day.day}';
  return 'txt_${sha1.convert(utf8.encode(key)).toString().substring(0, 24)}';
}

/// Converts a chat seen in a notification into an [InputMessage].
/// Its id is the text key, so the same chat found later in the MMS inbox
/// counts as done.
InputMessage chatNoticeToInputMessage(ChatNotice c) => InputMessage(
  id: messageTextKey(c.text, c.timeMs),
  source: 'sms',
  from: c.from,
  receivedAt: DateTime.fromMillisecondsSinceEpoch(c.timeMs),
  body: c.text,
);

/// What to check now: messages from the inbox and from notifications that
/// are not [isDone], each text+day only once, oldest first.
List<InputMessage> pendingMessages(
  List<InputMessage> inbox,
  List<InputMessage> notices,
  bool Function(InputMessage) isDone,
) {
  final seen = <String>{};
  final out = <InputMessage>[];
  for (final m in [...inbox, ...notices]) {
    if (isDone(m)) continue;
    final key = messageTextKey(m.body, m.receivedAt.millisecondsSinceEpoch);
    if (seen.add(key)) out.add(m);
  }
  return out..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
}

/// SMS and chat messages together: only those after [sinceMs], each id
/// once, oldest first (the SMS bookmark relies on that order).
List<InputMessage> mergeInbox(
  List<InputMessage> sms,
  List<InputMessage> chats,
  int sinceMs,
) {
  final byId = <String, InputMessage>{};
  for (final m in [...sms, ...chats]) {
    if (m.receivedAt.millisecondsSinceEpoch > sinceMs) {
      byId.putIfAbsent(m.id, () => m);
    }
  }
  return byId.values.toList()
    ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
}

/// Packs an SMS for a WorkManager job (only simple values are allowed there).
Map<String, dynamic> smsToTaskData(InputMessage m) => {
  'id': m.id,
  'from': m.from,
  'body': m.body,
  'receivedAt': m.receivedAt.millisecondsSinceEpoch,
};

/// Unpacks [smsToTaskData] inside the WorkManager job.
InputMessage smsFromTaskData(Map<String, dynamic> d) => InputMessage(
  id: d['id'] as String,
  source: 'sms',
  from: d['from'] as String? ?? 'Unknown sender',
  receivedAt: DateTime.fromMillisecondsSinceEpoch(
    d['receivedAt'] as int? ?? DateTime.now().millisecondsSinceEpoch,
  ),
  body: d['body'] as String? ?? '',
);

/// Reads SMS from Android's telephony provider and registers live listener.
class SmsSource {
  static final Telephony _telephony = Telephony.instance;
  static const _kSmsPermKey = 'sms_permissions_granted';

  /// Check whether SMS permissions were previously granted.
  static Future<bool> hasPermissions() async {
    return (await SharedPreferencesAsync().getBool(_kSmsPermKey)) ?? false;
  }

  /// Request runtime SMS permissions (READ_SMS and RECEIVE_SMS).
  static Future<bool> requestPermissions() async {
    try {
      final granted = (await _telephony.requestPhoneAndSmsPermissions) ?? false;
      await SharedPreferencesAsync().setBool(_kSmsPermKey, granted);
      return granted;
    } catch (e) {
      debugPrint('TaskBot: error requesting SMS permissions: $e');
      return false;
    }
  }

  /// Start listening for incoming SMS messages in foreground and background.
  static Future<void> startListening({
    required void Function(InputMessage) onForegroundMessage,
  }) async {
    try {
      _telephony.listenIncomingSms(
        onNewMessage: (SmsMessage msg) {
          debugPrint(
            'TaskBot: live SMS received in foreground from ${msg.address}',
          );
          onForegroundMessage(smsToInputMessage(msg));
        },
        onBackgroundMessage: smsBackgroundHandler,
        listenInBackground: true,
      );
      debugPrint('TaskBot: SMS live listener registered successfully.');
    } catch (e) {
      debugPrint('TaskBot: failed to register SMS listener: $e');
    }
  }

  /// Catch-up query: every inbox SMS received after [sinceDateMs],
  /// OLDEST first, so a scan that stops early never skips older SMS.
  static Future<List<InputMessage>> fetchInbox({
    required int sinceDateMs,
    int maxCount = 500,
  }) async {
    try {
      final messages = await _telephony.getInboxSms(
        columns: [
          SmsColumn.ID,
          SmsColumn.ADDRESS,
          SmsColumn.BODY,
          SmsColumn.DATE,
          SmsColumn.DATE_SENT,
        ],
        filter: SmsFilter.where(
          SmsColumn.DATE,
        ).greaterThan(sinceDateMs.toString()),
        sortOrder: [OrderBy(SmsColumn.DATE, sort: Sort.ASC)],
      );
      return messages.take(maxCount).map(smsToInputMessage).toList();
    } catch (e) {
      debugPrint('TaskBot: error reading inbox SMS: $e');
      rethrow;
    }
  }

  /// Like [fetchInbox], plus RCS chat and MMS messages. Google Messages keeps
  /// RCS chats in the MMS inbox, and Android sends no "SMS received" signal
  /// for them, so they are found here (every 15 minutes or "Check now").
  static Future<List<InputMessage>> fetchInboxWithChats({
    required int sinceDateMs,
    int maxCount = 500,
  }) async {
    final sms = await fetchInbox(sinceDateMs: sinceDateMs, maxCount: maxCount);
    final List<MmsMessage> chats;
    try {
      chats = await TaskbotMms.inbox(sinceMs: sinceDateMs, limit: maxCount);
    } catch (e) {
      debugPrint('TaskBot: error reading chat/MMS inbox: $e');
      rethrow;
    }
    final merged = mergeInbox(
      sms,
      chats.map(mmsToInputMessage).toList(),
      sinceDateMs,
    );
    // A list that hit its limit may have more after its last message: stop
    // there, or the bookmark could jump past messages not read yet.
    int? cutoff;
    if (sms.length >= maxCount) {
      cutoff = sms.last.receivedAt.millisecondsSinceEpoch;
    }
    if (chats.length >= maxCount) {
      final c = chats.last.dateMs;
      cutoff = cutoff == null || c < cutoff ? c : cutoff;
    }
    return [
      for (final m in merged)
        if (cutoff == null || m.receivedAt.millisecondsSinceEpoch <= cutoff) m,
    ];
  }

  /// Chats seen in Google Messages notifications (newer than [sinceMs]) that
  /// are missing from Android's inbox. Never fails: on an error it returns
  /// nothing, and the inbox is still read as usual.
  static Future<List<InputMessage>> fetchChatNotices({
    required int sinceMs,
  }) async {
    try {
      final chats = await TaskbotMms.chats();
      return [
        for (final c in chats)
          if (c.timeMs > sinceMs && c.text.trim().isNotEmpty)
            chatNoticeToInputMessage(c),
      ];
    } catch (e) {
      debugPrint('TaskBot: error reading chat notifications: $e');
      return [];
    }
  }
}
