import 'package:flutter/services.dart';

/// An SMS or chat message seen in a messaging app's notification.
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

/// New SMS and chat messages, read from the messaging app's notifications
/// (TaskBot has no SMS permission), plus encryption of saved data.
/// A plugin (not a channel in MainActivity) so it also works in background
/// jobs.
class TaskbotMms {
  static const _channel = MethodChannel('taskbot/mms');

  /// SMS and chat messages from the last 2 days, seen in notifications.
  /// Empty until notification access is on.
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

  /// Whether new messages are saved from notifications. Off also deletes
  /// what was saved ("SMS and chat messages" off in Settings).
  static Future<void> setListening(bool on) =>
      _channel.invokeMethod<void>('setListening', {'on': on});

  /// Deletes the saved chat messages (used when you sign out).
  static Future<void> clearChats() => _channel.invokeMethod<void>('clearChats');

  /// Encrypts each text with a key kept in the Android Keystore.
  /// Throws a [PlatformException] if the phone's key store can't be used.
  static Future<List<String>> seal(List<String> texts) async {
    final out = await _channel.invokeListMethod<String>('seal', {
      'texts': texts,
    });
    return out ?? const [];
  }

  /// Decrypts texts made by [seal]; plain (old, unencrypted) text comes back
  /// unchanged. An entry is null if it can't be decrypted.
  static Future<List<String?>> open(List<String> texts) async {
    final out = await _channel.invokeListMethod<String?>('open', {
      'texts': texts,
    });
    return out ?? const [];
  }

  /// A secret saved with [writeSecret], or null if there is none (or it
  /// can't be decrypted). Safe to call from the screen and from background
  /// jobs at the same time.
  static Future<String?> readSecret(String name) =>
      _channel.invokeMethod<String>('readSecret', {'name': name});

  /// Saves a secret encrypted with a key kept in the Android Keystore.
  /// Throws a [PlatformException] if it can't be saved.
  static Future<void> writeSecret(String name, String value) => _channel
      .invokeMethod<void>('writeSecret', {'name': name, 'value': value});

  static Future<void> deleteSecret(String name) =>
      _channel.invokeMethod<void>('deleteSecret', {'name': name});

  /// Asks Android to sync calendars now, so the phone's calendar app shows
  /// a just-added event right away. Never fails.
  static Future<void> syncCalendar() async {
    try {
      await _channel.invokeMethod<bool>('syncCalendar');
    } catch (_) {}
  }

  /// Whether TaskBot may read notifications (Android: Notification access).
  static Future<bool> hasNotificationAccess() async =>
      await _channel.invokeMethod<bool>('hasNotificationAccess') ?? false;

  /// Opens Android's Notification access page for TaskBot.
  static Future<void> openNotificationAccess() =>
      _channel.invokeMethod<void>('openNotificationAccess');
}
