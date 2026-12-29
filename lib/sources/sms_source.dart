import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:taskbot_mms/taskbot_mms.dart';

import '../pipeline/extractor.dart' show InputMessage;

/// "Same text on the same day": one key per message, so a message that
/// shows up in several notifications (a chat's notification repeats the
/// earlier messages) is checked only once. A notification only shows the
/// sender's name, not the number, so the sender is not part of this key.
String messageTextKey(String body, int ms) {
  final day = DateTime.fromMillisecondsSinceEpoch(ms);
  final key =
      '${body.replaceAll(RegExp(r'\s+'), '')}|'
      '${day.year}-${day.month}-${day.day}';
  return 'txt_${sha1.convert(utf8.encode(key)).toString().substring(0, 24)}';
}

/// Converts a message seen in a notification into an [InputMessage].
InputMessage chatNoticeToInputMessage(ChatNotice c) => InputMessage(
  id: messageTextKey(c.text, c.timeMs),
  source: 'sms',
  from: c.from,
  receivedAt: DateTime.fromMillisecondsSinceEpoch(c.timeMs),
  body: c.text,
);

/// What to check now: messages that are not [isDone], each text+day only
/// once, oldest first.
List<InputMessage> pendingMessages(
  List<InputMessage> messages,
  bool Function(InputMessage) isDone,
) {
  final seen = <String>{};
  final out = <InputMessage>[];
  for (final m in messages) {
    if (isDone(m)) continue;
    final key = messageTextKey(m.body, m.receivedAt.millisecondsSinceEpoch);
    if (seen.add(key)) out.add(m);
  }
  return out..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
}

/// New SMS and chat (RCS) messages. TaskBot has no SMS permission: it reads
/// them from the notifications of Google Messages or Samsung Messages
/// (needs "Notification access", see ChatNotificationListener.java).
class SmsSource {
  /// Whether TaskBot may read notifications.
  static Future<bool> hasAccess() async {
    try {
      return await TaskbotMms.hasNotificationAccess();
    } catch (_) {
      return false;
    }
  }

  /// Opens Android's "Notification access" page for TaskBot.
  static Future<void> openAccess() => TaskbotMms.openNotificationAccess();

  /// Messages seen in notifications (newer than [sinceMs], at most 2 days
  /// old). Never fails: on an error it returns nothing.
  static Future<List<InputMessage>> fetchMessages({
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
      debugPrint('TaskBot: error reading message notifications: $e');
      return [];
    }
  }
}
