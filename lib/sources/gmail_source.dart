import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:googleapis/gmail/v1.dart';
import 'package:googleapis_auth/googleapis_auth.dart' show AuthClient;
import 'package:html/parser.dart' as html_parser;

import '../pipeline/extractor.dart' show InputMessage;

/// Result of an incremental or initial Gmail sync.
class GmailSyncResult {
  const GmailSyncResult({
    required this.messages,
    required this.latestHistoryId,
    required this.fullSyncPerformed,
  });

  final List<InputMessage> messages;
  final String? latestHistoryId;
  final bool fullSyncPerformed;
}

/// Reads emails from Gmail and turns them into plain-text InputMessages.
class GmailSource {
  GmailSource(AuthClient client) : _api = GmailApi(client);

  final GmailApi _api;

  /// Gmail's bookmark for "now": syncing from it returns only newer emails.
  Future<String?> currentHistoryId() async =>
      (await _api.users.getProfile('me')).historyId;

  /// The newest [count] inbox emails, without promotions/social tabs.
  Future<List<InputMessage>> fetchRecent({
    int count = 20,
    String query = 'in:inbox -category:promotions -category:social',
  }) async {
    final list = await _api.users.messages.list(
      'me',
      maxResults: count,
      q: query,
    );
    final result = <InputMessage>[];
    for (final ref in list.messages ?? const <Message>[]) {
      if (ref.id == null) continue;
      try {
        final m = await _api.users.messages.get('me', ref.id!, format: 'full');
        result.add(toInputMessage(m));
      } catch (e) {
        debugPrint('TaskBot: failed to get message ${ref.id}: $e');
      }
    }
    return result;
  }

  /// Incremental sync: uses [startHistoryId] to fetch only new messages.
  /// If [startHistoryId] is null or expired (404), falls back to recent messages.
  Future<GmailSyncResult> syncNew({
    String? startHistoryId,
    int initialCount = 10,
  }) async {
    // If no historyId yet, do a full scan of recent 2 days
    if (startHistoryId == null || startHistoryId.isEmpty) {
      return _runInitialSync(count: initialCount);
    }

    try {
      final messageIds = <String>{};
      String? pageToken;
      String? returnedHistoryId;

      do {
        final resp = await _api.users.history.list(
          'me',
          startHistoryId: startHistoryId,
          historyTypes: ['messageAdded'],
          labelId: 'INBOX',
          pageToken: pageToken,
          maxResults: 50,
        );

        returnedHistoryId = resp.historyId ?? returnedHistoryId;

        for (final h in resp.history ?? const <History>[]) {
          for (final added
              in h.messagesAdded ?? const <HistoryMessageAdded>[]) {
            final id = added.message?.id;
            if (id != null) messageIds.add(id);
          }
        }
        pageToken = resp.nextPageToken;
      } while (pageToken != null);

      // Also get the current profile history ID as the freshest anchor
      final profile = await _api.users.getProfile('me');
      final currentHistoryId =
          profile.historyId ?? returnedHistoryId ?? startHistoryId;

      final messages = <InputMessage>[];
      for (final id in messageIds) {
        try {
          final m = await _api.users.messages.get('me', id, format: 'full');
          // Skip if message was subsequently moved out of INBOX or deleted
          final labelIds = m.labelIds ?? const <String>[];
          if (!labelIds.contains('INBOX')) continue;
          if (labelIds.contains('CATEGORY_PROMOTIONS') ||
              labelIds.contains('CATEGORY_SOCIAL')) {
            continue;
          }
          messages.add(toInputMessage(m));
        } catch (e) {
          debugPrint('TaskBot: error fetching history message $id: $e');
        }
      }

      return GmailSyncResult(
        messages: messages,
        latestHistoryId: currentHistoryId,
        fullSyncPerformed: false,
      );
    } on DetailedApiRequestError catch (e) {
      // 404 means the history ID is too old or invalid; fall back to initial sync
      if (e.status == 404) {
        debugPrint('TaskBot: historyId expired (404), running initial sync');
        return _runInitialSync(count: initialCount);
      }
      rethrow;
    } catch (e) {
      debugPrint('TaskBot: history list failed: $e');
      rethrow;
    }
  }

  Future<GmailSyncResult> _runInitialSync({int count = 10}) async {
    final profile = await _api.users.getProfile('me');
    final messages = await fetchRecent(
      count: count,
      query: 'newer_than:2d in:inbox -category:promotions -category:social',
    );
    return GmailSyncResult(
      messages: messages,
      latestHistoryId: profile.historyId,
      fullSyncPerformed: true,
    );
  }
}

InputMessage toInputMessage(Message m) {
  final headers = <String, String>{
    for (final h in m.payload?.headers ?? const <MessagePartHeader>[])
      (h.name ?? '').toLowerCase(): h.value ?? '',
  };
  final body = cleanEmailText(extractText(m.payload));
  return InputMessage(
    id: 'gmail_${m.id}',
    source: 'gmail',
    from: headers['from'] ?? '',
    subject: headers['subject'],
    receivedAt: DateTime.fromMillisecondsSinceEpoch(
      int.tryParse(m.internalDate ?? '') ?? 0,
    ),
    body: body.isNotEmpty ? body : (m.snippet ?? ''),
  );
}

/// Prefer the text/plain part; otherwise strip the HTML part to text.
String extractText(MessagePart? payload) {
  final plain = _findPart(payload, 'text/plain');
  if (plain != null) return _decode(plain);
  final html = _findPart(payload, 'text/html');
  if (html != null) {
    final doc = html_parser.parse(_decode(html));
    for (final e in doc.querySelectorAll('style, script, head')) {
      e.remove();
    }
    return doc.body?.text ?? '';
  }
  return '';
}

MessagePart? _findPart(MessagePart? part, String mimeType) {
  if (part == null) return null;
  if (part.mimeType == mimeType && (part.body?.data ?? '').isNotEmpty) {
    return part;
  }
  for (final p in part.parts ?? const <MessagePart>[]) {
    final found = _findPart(p, mimeType);
    if (found != null) return found;
  }
  return null;
}

/// Gmail uses URL-safe base64, sometimes without padding.
String _decode(MessagePart part) => utf8.decode(
  base64Url.decode(base64Url.normalize(part.body!.data!)),
  allowMalformed: true,
);

final _replyHeader = RegExp(r'^On .{5,200} wrote:\s*$');

/// Removes quoted replies, squeezes blank space, and caps the length.
String cleanEmailText(String text, {int maxChars = 3000}) {
  final kept = <String>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trimRight();
    if (_replyHeader.hasMatch(line.trim()) ||
        line.trim() == '-----Original Message-----') {
      break; // older, quoted email
    }
    if (line.trimLeft().startsWith('>')) continue;
    kept.add(line.replaceAll(RegExp(r'[ \t ]+'), ' '));
  }
  var out = kept.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  if (out.length > maxChars) out = '${out.substring(0, maxChars)}…';
  return out;
}
