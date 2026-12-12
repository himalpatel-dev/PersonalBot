import 'package:flutter/services.dart';

/// One received MMS or RCS chat message (text only).
class MmsMessage {
  const MmsMessage({
    required this.dateMs,
    required this.dateSentMs,
    required this.from,
    required this.text,
  });

  /// When it arrived on this phone.
  final int dateMs;

  /// When it was sent (0 if unknown).
  final int dateSentMs;

  final String from;
  final String text;
}

/// A chat message seen in a messaging app's notification.
class ChatNotice {
  const ChatNotice({
    required this.timeMs,
    required this.from,
    required this.text,
  });

  /// The message's time, as shown in the chat.
  final int timeMs;

  /// The sender's name as the messaging app shows it (often a contact name).
  final String from;
  final String text;
}

/// Reads Android's MMS inbox. Google Messages stores RCS chat messages
/// there too, so this is how TaskBot sees them. A plugin (not a channel in
/// MainActivity) so it also works in background jobs.
class TaskbotMms {
  static const _channel = MethodChannel('taskbot/mms');

  /// Chat messages from the last 2 days that were seen in notifications but
  /// are not in Android's SMS/MMS inbox. Empty until notification access is on.
  static Future<List<ChatNotice>> chats() async {
    final rows = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'chats',
    );
    return [
      for (final r in rows ?? const <Map<Object?, Object?>>[])
        ChatNotice(
          timeMs: (r['time'] as num?)?.toInt() ?? 0,
          from: r['from'] as String? ?? 'Unknown sender',
          text: r['text'] as String? ?? '',
        ),
    ];
  }

  /// Whether TaskBot may read notifications (Android: Notification access).
  static Future<bool> hasNotificationAccess() async =>
      await _channel.invokeMethod<bool>('hasNotificationAccess') ?? false;

  /// Opens Android's Notification access page for TaskBot.
  static Future<void> openNotificationAccess() =>
      _channel.invokeMethod<void>('openNotificationAccess');

  /// Received messages with text, from [sinceMs] on, oldest first.
  /// Picture-only messages are left out.
  static Future<List<MmsMessage>> inbox({
    required int sinceMs,
    int limit = 500,
  }) async {
    final rows = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'inbox',
      {'sinceMs': sinceMs, 'limit': limit},
    );
    return [
      for (final r in rows ?? const <Map<Object?, Object?>>[])
        MmsMessage(
          dateMs: (r['date'] as num?)?.toInt() ?? 0,
          dateSentMs: (r['dateSent'] as num?)?.toInt() ?? 0,
          from: r['from'] as String? ?? 'Unknown sender',
          text: r['text'] as String? ?? '',
        ),
    ];
  }
}
