import 'dart:convert';
import 'dart:math' show Random, max;

import 'package:flutter/foundation.dart';
import 'package:googleapis/calendar/v3.dart'
    show DetailedApiRequestError, Event;
import 'package:googleapis_auth/googleapis_auth.dart' show AuthClient;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taskbot_mms/taskbot_mms.dart';

import '../auth/google_auth.dart';
import '../calendar/calendar_service.dart';
import '../data/api_key_store.dart';
import '../data/app_settings.dart';
import '../notify/notification_service.dart';
import '../sources/gmail_source.dart';
import '../sources/sms_source.dart';
import 'activity_log.dart';
import 'extractor.dart';
import 'guard.dart';
import 'prefilter.dart';
import 'review_store.dart';

/// Summary of a sync operation (Gmail or SMS).
class SyncReport {
  SyncReport({
    required this.messagesScanned,
    required this.messagesSkipped,
    required this.tasksExtracted,
    required this.eventsCreated,
    required this.tasksNeedingReview,
    this.messagesFailed = 0,
    this.moreWaiting = false,
    this.source = 'Gmail',
    this.latestHistoryId,
    this.error,
    this.note,
  });

  /// Nothing could be checked (no key, not signed in, no internet, …).
  /// [failed] = how many messages are still waiting because of it.
  SyncReport.failed(this.source, this.error, {int failed = 0})
    : messagesScanned = 0,
      messagesSkipped = 0,
      tasksExtracted = 0,
      eventsCreated = const [],
      tasksNeedingReview = const [],
      messagesFailed = failed,
      moreWaiting = false,
      latestHistoryId = null,
      note = null;

  /// Nothing was checked on purpose, e.g. "paused" or "off in Settings".
  SyncReport.info(this.source, this.note)
    : messagesScanned = 0,
      messagesSkipped = 0,
      tasksExtracted = 0,
      eventsCreated = const [],
      tasksNeedingReview = const [],
      messagesFailed = 0,
      moreWaiting = false,
      latestHistoryId = null,
      error = null;

  final int messagesScanned;
  final int messagesSkipped;
  final int tasksExtracted;
  final List<String> eventsCreated;
  final List<String> tasksNeedingReview;

  /// Messages not finished this time. They are tried again on the next run.
  final int messagesFailed;

  /// SMS only: more new SMS are waiting than one scan handles.
  final bool moreWaiting;
  final String source;
  final String? latestHistoryId;
  final String? error;

  /// Why nothing was checked on purpose (see [SyncReport.info]).
  final String? note;

  bool get hasError => error != null;

  /// "3 new, 1 added, 1 to review", the note, or the error.
  String get summary {
    if (note != null) return note!;
    final parts = <String>[
      '$messagesScanned new',
      if (eventsCreated.isNotEmpty) '${eventsCreated.length} added',
      if (tasksNeedingReview.isNotEmpty)
        '${tasksNeedingReview.length} to review',
      if (messagesFailed > 0) '$messagesFailed waiting to retry',
      if (moreWaiting) 'more waiting',
    ];
    return hasError && messagesScanned == 0
        ? '❌ $error'
        : parts.join(', ') + (hasError ? ' (⚠️ $error)' : '');
  }

  // Backward compatibility getters
  int get emailsScanned => messagesScanned;
  int get emailsSkipped => messagesSkipped;
}

/// Orchestrates pipelines for Gmail and SMS:
/// Message Source → Local Prefilter → Gemini Extraction → Google Calendar → Local Notifications
class SyncPipeline {
  static const _kHistoryIdKey = 'gmail_history_id';
  static const _kLastSmsTsKey = 'last_sms_ts'; // old versions only
  static const _kSmsFloorKey = 'sms_floor_ts';
  static const _kGmailFromNowKey = 'gmail_from_now';

  /// Runs the complete Gmail-to-Calendar pipeline.
  static Future<SyncReport> runSync({bool allowUi = true}) async {
    final settings = await AppSettings.load();
    if (settings.paused) return SyncReport.info('Gmail', 'paused');
    if (!settings.gmailOn) return SyncReport.info('Gmail', 'off in Settings');
    return _withSetup('Gmail', allowUi, (client, apiKey) async {
      final prefs = SharedPreferencesAsync();
      final gmail = GmailSource(client);

      // Gmail was just turned back on in Settings: start from now, so
      // emails that came while it was off are never read.
      if (await prefs.getBool(_kGmailFromNowKey) ?? false) {
        final id = await gmail.currentHistoryId();
        if (id != null) await prefs.setString(_kHistoryIdKey, id);
        await prefs.remove(_kGmailFromNowKey);
        return SyncReport.info('Gmail', 'turned on: new emails from now on');
      }

      final ledger = await _Ledger.load();
      final sync = await gmail.syncNew(
        startHistoryId: await prefs.getString(_kHistoryIdKey),
      );
      final fresh = sync.messages.where((m) => !ledger.isDone(m.id)).toList();

      final outcome = await _processMessages(
        client: client,
        apiKey: apiKey,
        messages: fresh,
        source: 'Gmail',
        ledger: ledger,
        settings: settings,
      );

      // Move the Gmail bookmark forward only when every email is finished.
      // If Gemini was busy, the next sync fetches the same emails again
      // (the finished ones are skipped by the ledger).
      if (outcome.failed == 0 && sync.latestHistoryId != null) {
        await prefs.setString(_kHistoryIdKey, sync.latestHistoryId!);
      }
      return outcome.toReport('Gmail', latestHistoryId: sync.latestHistoryId);
    });
  }

  /// Checks new SMS and chat messages seen in notifications (the last 2
  /// days at most), at most [count] per run (oldest first).
  static Future<SyncReport> syncSms({
    int count = 25,
    bool allowUi = true,
  }) async {
    final settings = await AppSettings.load();
    if (settings.paused) return SyncReport.info('SMS', 'paused');
    if (!settings.smsOn) return SyncReport.info('SMS', 'off in Settings');
    return _withSetup('SMS', allowUi, (client, apiKey) async {
      final prefs = SharedPreferencesAsync();
      final ledger = await _Ledger.load();

      // Never before the moment SMS reading was turned back on (or the
      // limit set when you resumed after a long pause): the floor.
      final floor = await prefs.getInt(_kSmsFloorKey) ?? 0;
      final twoDaysAgo = DateTime.now()
          .subtract(const Duration(days: 2))
          .millisecondsSinceEpoch;
      final messages = await SmsSource.fetchMessages(
        sinceMs: max(twoDaysAgo, floor),
      );
      final pending = pendingMessages(messages, ledger.isDoneMsg);
      final thisRun = pending.take(count).toList();

      final outcome = await _processMessages(
        client: client,
        apiKey: apiKey,
        messages: thisRun,
        source: 'SMS',
        ledger: ledger,
        settings: settings,
      );
      return outcome.toReport(
        'SMS',
        moreWaiting: pending.length > thisRun.length,
      );
    });
  }

  /// Processes one message right away (the developer test screen).
  /// If [SyncReport.messagesFailed] > 0, it should be tried again later.
  static Future<SyncReport> processMessageNow(
    InputMessage message, {
    bool allowUi = false,
  }) async {
    final settings = await AppSettings.load();
    if (settings.paused) return SyncReport.info('SMS', 'paused');
    if (!settings.smsOn) return SyncReport.info('SMS', 'off in Settings');
    return _processOneSms(message, allowUi, settings);
  }

  static Future<SyncReport> _processOneSms(
    InputMessage message,
    bool allowUi,
    AppSettings settings,
  ) => _withSetup('SMS', allowUi, pendingCount: 1, (client, apiKey) async {
    final ledger = await _Ledger.load();
    if (ledger.isDoneMsg(message)) {
      debugPrint('TaskBot SMS: ${message.id} already processed');
      return SyncReport(
        messagesScanned: 0,
        messagesSkipped: 0,
        tasksExtracted: 0,
        eventsCreated: const [],
        tasksNeedingReview: const [],
        source: 'SMS',
      );
    }
    final outcome = await _processMessages(
      client: client,
      apiKey: apiKey,
      messages: [message],
      source: 'SMS',
      ledger: ledger,
      settings: settings,
    );
    return outcome.toReport('SMS');
  });

  /// Reset historyId and lastSmsTs to force full rescans.
  static Future<void> resetHistory() async {
    final prefs = SharedPreferencesAsync();
    await prefs.remove(_kHistoryIdKey);
    await prefs.remove(_kLastSmsTsKey);
    await prefs.remove(_kSmsFloorKey);
    await prefs.remove(_kGmailFromNowKey);
    await _Ledger.clear();
  }

  /// SMS was turned back on in Settings: only read messages from now on.
  static Future<void> readSmsFromNow() => SharedPreferencesAsync().setInt(
    _kSmsFloorKey,
    DateTime.now().millisecondsSinceEpoch,
  );

  /// Google sign-in (with its popups; only from a button tap). If Gmail
  /// should be read "from now on" (after a sign-out, or when it was turned
  /// back on), "now" is this moment: an email that arrives right after
  /// signing in is read, not skipped as old.
  static Future<String> signInAndStartGmail() async {
    final email = await GoogleAuth.signIn();
    final prefs = SharedPreferencesAsync();
    if (await prefs.getBool(_kGmailFromNowKey) ?? false) {
      try {
        final client = await GoogleAuth.authClient(allowUi: false);
        if (client != null) {
          try {
            final id = await GmailSource(client).currentHistoryId();
            if (id != null) {
              await prefs.setString(_kHistoryIdKey, id);
              await prefs.remove(_kGmailFromNowKey);
            }
          } finally {
            client.close();
          }
        }
      } catch (e) {
        // The first Gmail check sets "now" instead.
        debugPrint('TaskBot: could not mark the Gmail start: $e');
      }
    }
    return email;
  }

  /// Signed out: forget where Gmail reading stopped. After the next
  /// sign-in, only emails that arrive from then on are read.
  static Future<void> forgetGmail() async {
    final prefs = SharedPreferencesAsync();
    await prefs.remove(_kHistoryIdKey);
    await prefs.setBool(_kGmailFromNowKey, true);
  }

  /// Gmail was turned back on in Settings: only read emails from now on
  /// (done on the next Gmail sync, which can ask Gmail where "now" is).
  static Future<void> readGmailFromNow() =>
      SharedPreferencesAsync().setBool(_kGmailFromNowKey, true);

  /// After a pause: catch up on at most [maxAge] of old SMS, so a long
  /// pause doesn't turn old SMS into calendar events.
  static Future<void> limitSmsCatchUp(Duration maxAge) async {
    final prefs = SharedPreferencesAsync();
    final oldest = DateTime.now().subtract(maxAge).millisecondsSinceEpoch;
    final floor = await prefs.getInt(_kSmsFloorKey) ?? 0;
    if (floor < oldest) await prefs.setInt(_kSmsFloorKey, oldest);
  }

  /// Checks the Gemini key and Google sign-in, then runs [work].
  /// [pendingCount] = messages that will still be waiting if this fails.
  /// [useLock]: only one sync runs at a time (e.g. the 15-minute job and an
  /// SMS job), so the same message isn't sent to Gemini twice.
  static Future<SyncReport> _withSetup(
    String source,
    bool allowUi,
    Future<SyncReport> Function(AuthClient client, String apiKey) work, {
    int pendingCount = 0,
    bool useLock = true,
  }) async {
    final apiKey = await ApiKeyStore.read();
    if (apiKey == null || apiKey.isEmpty) {
      return SyncReport.failed(
        source,
        'Gemini API key is not set. Save your key first.',
      );
    }

    // Another sync is running: wait for it to finish (it usually takes
    // seconds) instead of failing. On screen we wait less, so the button
    // doesn't spin for long.
    final lock = useLock
        ? await _SyncLock.acquire(
            wait: allowUi
                ? const Duration(seconds: 20)
                : const Duration(seconds: 120),
          )
        : null;
    if (useLock && lock == null) {
      return SyncReport.failed(
        source,
        'Another sync is running. It will be tried again soon.',
        failed: pendingCount,
      );
    }
    try {
      return await _withClient(source, allowUi, apiKey, work, pendingCount);
    } finally {
      if (lock != null) await _SyncLock.release(lock);
    }
  }

  static Future<SyncReport> _withClient(
    String source,
    bool allowUi,
    String apiKey,
    Future<SyncReport> Function(AuthClient client, String apiKey) work,
    int pendingCount,
  ) async {
    AuthClient? client;
    try {
      client = await GoogleAuth.authClient(allowUi: allowUi);
    } catch (e) {
      return SyncReport.failed(
        source,
        'Could not reach Google: $e',
        failed: pendingCount,
      );
    }
    if (client == null) {
      if (!allowUi) {
        await NotificationService.showNotice(
          title: 'TaskBot: Sign-in Required',
          body: 'Open TaskBot to re-authenticate with Google.',
        );
      }
      return SyncReport.failed(
        source,
        'Not signed in to Google. Sign in to continue.',
      );
    }

    try {
      return await work(client, apiKey);
    } catch (e) {
      debugPrint('TaskBot $source error: $e');
      return SyncReport.failed(source, e.toString(), failed: pendingCount);
    } finally {
      client.close();
    }
  }

  /// Filter → Gemini (10 at a time) → Calendar / notifications.
  /// A message is marked done in [ledger] only when it is really finished.
  /// What happened to each message is written to the [ActivityLog].
  static Future<_Outcome> _processMessages({
    required AuthClient client,
    required String apiKey,
    required List<InputMessage> messages,
    required String source,
    required _Ledger ledger,
    required AppSettings settings,
  }) async {
    final out = _Outcome(messages);
    final calendar = CalendarService(client);

    final toExtract = <InputMessage>[];
    for (final msg in messages) {
      final reason = skipReason(
        msg.body,
        subject: msg.subject,
        from: msg.from,
        source: msg.source,
        blocked: settings.blockedSenders,
        allowed: settings.allowedSenders,
      );
      if (reason != null) {
        out.skipped++;
        out.activity.skip(msg, reason);
        ledger.markDoneMsg(msg);
        debugPrint('TaskBot: skipping ${msg.id} ($reason)');
      } else {
        toExtract.add(msg);
      }
    }

    final queue = <List<InputMessage>>[
      for (var i = 0; i < toExtract.length; i += 10)
        toExtract.sublist(i, (i + 10).clamp(0, toExtract.length)),
    ];

    while (queue.isNotEmpty) {
      final batch = queue.removeAt(0);
      try {
        final tasks = await extractTasks(apiKey, batch, model: settings.model);
        await _applyTasks(
          tasks,
          batch,
          calendar,
          source,
          out,
          autoAdd: settings.autoAdd,
        );
        out.activity.noTaskUnlessNoted(batch);
        for (final m in batch) {
          ledger.markDoneMsg(m);
        }
      } on AnswerCutOff {
        if (batch.length > 1) {
          // Too many messages for one answer: try each half separately.
          final mid = batch.length ~/ 2;
          queue.insertAll(0, [batch.sublist(0, mid), batch.sublist(mid)]);
        } else {
          out.skipped++;
          out.activity.add(
            batch.single.id,
            ActivityKind.skipped,
            "Skipped: Gemini's answer was too long",
          );
          ledger.markDoneMsg(batch.single);
        }
      } on ExtractionFailed catch (e) {
        // Gemini refused these messages (e.g. safety block): skip for good.
        debugPrint('TaskBot: Gemini skipped ${batch.length} message(s): $e');
        out.skipped += batch.length;
        for (final m in batch) {
          out.activity.add(m.id, ActivityKind.skipped, 'Skipped by Gemini: $e');
          ledger.markDoneMsg(m);
        }
      } on RetryLater catch (e) {
        // Gemini busy / no internet / bad key: stop and retry everything
        // that's left on the next run.
        out.error ??= e.toString();
        final left = [...batch, for (final b in queue) ...b];
        out.failed += left.length;
        for (final m in left) {
          out.activity.add(m.id, ActivityKind.retry, 'Will try again: $e');
        }
        break;
      } catch (e) {
        // Something odd about these messages. Try again next run, but give
        // up after a few tries so one bad message can't block the rest.
        out.error ??= e.toString();
        for (final m in batch) {
          if (ledger.recordFailure(m)) {
            out.skipped++;
            out.activity.add(
              m.id,
              ActivityKind.skipped,
              'Gave up after ${_Ledger._maxTries} tries: $e',
            );
          } else {
            out.failed++;
            out.activity.add(
              m.id,
              ActivityKind.retry,
              'Error, will try again: $e',
            );
          }
        }
      }
      await ledger.save(); // keep progress even if the app is killed
    }
    await ledger.save();
    await ActivityLog.addAll(out.activity.entries());
    return out;
  }

  /// "Pay bill · Fri 28 Nov" for the activity log.
  static String _label(ExtractedTask task) {
    final when = friendlyTime(task.start);
    return when.isEmpty ? task.title : '${task.title} · $when';
  }

  /// High confidence + readable date → Calendar. Otherwise → ask the user.
  /// [autoAdd] off (Settings): always ask the user first.
  static Future<void> _applyTasks(
    List<ExtractedTask> tasks,
    List<InputMessage> batch,
    CalendarService calendar,
    String source,
    _Outcome out, {
    required bool autoAdd,
  }) async {
    out.tasksFound += tasks.length;
    final byId = {for (final m in batch) m.id: m};
    final seen = <String, int>{};
    final perMessage = <String, int>{};
    final warned = <String>{};

    for (final raw in tasks) {
      // Gemini should echo our message id; if not, and the batch has only
      // one message, it must be that one.
      final sourceId = byId.containsKey(raw.sourceId) || batch.length > 1
          ? raw.sourceId
          : batch.single.id;
      // In the activity log, a task with an unknown message id is listed
      // under the first message of the batch.
      final logId = byId.containsKey(sourceId) ? sourceId : batch.first.id;
      final message = byId[sourceId];

      // Prompt-injection guard (guard.dart): check what the AI returned.
      final task = cleanTask(
        raw,
        sourceText: message == null ? null : _textOf(message),
      );
      if (task == null) {
        out.activity.add(logId, ActivityKind.noTask, 'Ignored: empty task');
        continue;
      }
      if ((perMessage[logId] = (perMessage[logId] ?? 0) + 1) >
          kMaxTasksPerMessage) {
        out.activity.add(
          logId,
          ActivityKind.noTask,
          'Ignored (too many tasks in one message): ${_label(task)}',
        );
        continue;
      }
      // A message that talks to the AI: never add its tasks automatically.
      final suspicious = message != null
          ? looksLikeInjection(_textOf(message))
          : batch.any((m) => looksLikeInjection(_textOf(m)));
      if (suspicious && warned.add(logId)) {
        out.activity.add(
          logId,
          ActivityKind.review,
          'Not added automatically: this message seems to give orders to '
          'the AI',
        );
      }
      final when = TaskTimes.from(task);

      if (task.confidence == 'low') {
        out.activity.add(
          logId,
          ActivityKind.noTask,
          'Ignored (not sure enough): ${_label(task)}',
        );
        continue;
      }

      // Already in Calendar? E.g. the bank's SMS and email about one bill.
      if (when != null) {
        final similar = await calendar.findSimilar(task, when);
        if (similar != null) {
          debugPrint(
            'TaskBot: "${task.title}" is already in Calendar '
            'as "${similar.summary}"',
          );
          out.activity.add(
            logId,
            ActivityKind.duplicate,
            'Already in Calendar as "${similar.summary}"',
          );
          continue;
        }
      }

      if (autoAdd && !suspicious && task.confidence == 'high' && when != null) {
        final key = '$sourceId|${task.type}|${when.key}';
        final ordinal = seen[key] = (seen[key] ?? -1) + 1;
        final eventId = CalendarService.eventIdFor(
          sourceId: sourceId,
          type: task.type,
          when: when,
          ordinal: ordinal,
        );

        final Event? event;
        try {
          event = await calendar.insertTask(
            task,
            when,
            eventId: eventId,
            source: source,
          );
        } on EventDeletedBefore {
          // You deleted it before: ask, don't add it back on our own.
          out.activity.add(
            logId,
            ActivityKind.review,
            'You deleted this from Calendar before, so it was not added '
            'again: ${_label(task)}',
          );
          await _askUser(task, sourceId, logId, source, out);
          continue;
        } on DetailedApiRequestError catch (e) {
          // 400 = Calendar didn't accept this task's details: ask the user
          // instead. Anything else (401, 5xx) is temporary.
          if (e.status != 400) {
            throw RetryLater('Google Calendar error: ${e.message}');
          }
          debugPrint('TaskBot: Calendar refused "${task.title}": $e');
          await _askUser(task, sourceId, logId, source, out);
          continue;
        } catch (e) {
          throw RetryLater('Could not reach Google Calendar: $e');
        }

        if (event == null) {
          debugPrint('TaskBot: "${task.title}" is already in Calendar');
          out.activity.add(
            logId,
            ActivityKind.duplicate,
            'Already in Calendar: ${_label(task)}',
          );
          continue;
        }
        await TaskbotMms.syncCalendar(); // show it in the calendar app now
        final summary = event.summary ?? task.title;
        out.created.add(summary);
        final niceTime = friendlyTime(task.start);
        out.activity.add(
          logId,
          ActivityKind.added,
          'Added: $summary${niceTime.isEmpty ? '' : ' · $niceTime'}',
        );
        await NotificationService.showTaskAdded(
          title: summary,
          source: source,
          start: task.start,
        );
        continue;
      }

      // Medium confidence, a date that couldn't be read, or auto-add is off.
      await _askUser(task, sourceId, logId, source, out);
    }
  }

  static String _textOf(InputMessage m) => '${m.subject ?? ''}\n${m.body}';

  /// Saves the task for review and shows [Add] / [Dismiss] buttons.
  static Future<void> _askUser(
    ExtractedTask task,
    String sourceId,
    String logId,
    String source,
    _Outcome out,
  ) async {
    final entry = await ReviewStore.add(
      task,
      source: source,
      sourceId: sourceId,
    );
    if (entry == null) {
      debugPrint('TaskBot: "${task.title}" is already waiting for review');
      out.activity.add(
        logId,
        ActivityKind.duplicate,
        'Already waiting for your review: ${_label(task)}',
      );
      return;
    }
    out.review.add(task.title);
    out.activity.add(
      logId,
      ActivityKind.review,
      'Asked you (Add / Dismiss): ${_label(task)}',
    );
    await NotificationService.showTaskNeedsReview(
      reviewId: entry.id,
      title: task.title,
      source: source,
      start: task.start,
      canAdd: entry.times != null,
    );
  }

  /// You tapped [Add] on a review task: put it in Google Calendar.
  static Future<AddResult> addReviewedTask(
    ReviewEntry entry, {
    required bool allowUi,
  }) async {
    final when = entry.times;
    if (when == null) return AddResult.failed; // date unclear

    var result = AddResult.tryLater;
    await _withSetup(
      entry.source,
      allowUi,
      useLock: false, // one quick insert, safe to repeat (fixed event id)
      (client, apiKey) async {
        try {
          final event = await CalendarService(client).insertTask(
            entry.task,
            when,
            eventId: CalendarService.eventIdFor(
              sourceId: entry.sourceId,
              type: entry.task.type,
              when: when,
            ),
            source: entry.source,
            restoreDeleted: true, // you tapped Add: bring it back if deleted
          );
          if (event == null) {
            result = AddResult.alreadyInCalendar;
          } else {
            result = AddResult.added;
            await TaskbotMms.syncCalendar();
            // Show it in Activity and count it in "Added this week".
            final summary = event.summary ?? entry.task.title;
            final niceTime = friendlyTime(entry.task.start);
            await ActivityLog.addAll([
              ActivityEntry(
                time: DateTime.now(),
                source: entry.source,
                from: 'You tapped Add',
                preview: entry.task.title,
                kind: ActivityKind.added,
                lines: [
                  'Added: $summary${niceTime.isEmpty ? '' : ' · $niceTime'}',
                ],
              ),
            ]);
            await NotificationService.showTaskAdded(
              title: event.summary ?? entry.task.title,
              source: entry.source,
              start: entry.task.start,
            );
          }
        } on DetailedApiRequestError catch (e) {
          // 400 = Calendar refused the details; anything else is temporary.
          result = e.status == 400 ? AddResult.failed : AddResult.tryLater;
        } catch (e) {
          result = AddResult.tryLater; // e.g. no internet
        }
        return SyncReport.failed(entry.source, null);
      },
    );
    // If setup failed (not signed in, no key), result stays tryLater.
    return result;
  }
}

/// What happened when you tapped [Add].
enum AddResult { added, alreadyInCalendar, tryLater, failed }

/// Only one sync at a time, across the app and its background jobs.
/// It's a "lease": if the app is killed mid-sync, the lock frees itself
/// after 10 minutes (the longest a WorkManager job may run).
class _SyncLock {
  static const _kKey = 'sync_lock_until';
  static const _kOwner = 'sync_lock_owner';
  static const _lease = Duration(minutes: 10);
  static final _random = Random();

  /// Waits up to [wait] for the lock. Returns a token to pass to [release],
  /// or null if another sync kept it the whole time.
  static Future<String?> acquire({required Duration wait}) async {
    final token =
        '${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(1 << 30)}';
    final deadline = DateTime.now().add(wait);
    while (true) {
      if (await _tryOnce(token)) return token;
      if (DateTime.now().isAfter(deadline)) return null;
      // A random pause, so two waiting jobs don't retry at the same moment.
      await Future.delayed(
        Duration(milliseconds: 2000 + _random.nextInt(2000)),
      );
    }
  }

  static Future<bool> _tryOnce(String token) async {
    final prefs = SharedPreferencesAsync();
    final now = DateTime.now().millisecondsSinceEpoch;
    final until = await prefs.getInt(_kKey) ?? 0;
    if (until > now) return false;
    await prefs.setInt(_kKey, now + _lease.inMilliseconds);
    await prefs.setString(_kOwner, token);
    // If two jobs grabbed it at the same moment, the last write wins;
    // the other one sees a different owner and keeps waiting.
    await Future.delayed(const Duration(milliseconds: 300));
    return await prefs.getString(_kOwner) == token;
  }

  /// Frees the lock, but only if we still own it.
  static Future<void> release(String token) async {
    final prefs = SharedPreferencesAsync();
    if (await prefs.getString(_kOwner) != token) return;
    await prefs.remove(_kKey);
    await prefs.remove(_kOwner);
  }
}

/// Counters for one run.
class _Outcome {
  _Outcome(List<InputMessage> messages)
    : scanned = messages.length,
      activity = ActivityCollector(messages);

  final int scanned;
  final ActivityCollector activity;
  int skipped = 0;
  int failed = 0;
  int tasksFound = 0;
  final created = <String>[];
  final review = <String>[];
  String? error;

  SyncReport toReport(
    String source, {
    String? latestHistoryId,
    bool moreWaiting = false,
  }) => SyncReport(
    messagesScanned: scanned,
    messagesSkipped: skipped,
    tasksExtracted: tasksFound,
    eventsCreated: created,
    tasksNeedingReview: review,
    messagesFailed: failed,
    moreWaiting: moreWaiting,
    source: source,
    latestHistoryId: latestHistoryId,
    error: error,
  );
}

/// Remembers which messages are finished (and failed tries), on the phone.
class _Ledger {
  _Ledger._(this._done, this._failures);

  static const _kDoneKey = 'processed_msg_ids';
  static const _kFailuresKey = 'failed_msg_tries';
  static const _maxDone = 2000; // an SMS uses 2 entries: its id + text key
  static const _maxTries = 3;

  final Set<String> _done;
  final Map<String, int> _failures;

  static Future<_Ledger> load() async {
    final prefs = SharedPreferencesAsync();
    final done = await prefs.getStringList(_kDoneKey) ?? const <String>[];
    return _Ledger._(done.toSet(), await _loadFailures(prefs));
  }

  static Future<Map<String, int>> _loadFailures(
    SharedPreferencesAsync prefs,
  ) async {
    try {
      final raw = await prefs.getString(_kFailuresKey);
      if (raw == null) return {};
      return Map<String, int>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> clear() async {
    final prefs = SharedPreferencesAsync();
    await prefs.remove(_kDoneKey);
    await prefs.remove(_kFailuresKey);
  }

  bool isDone(String id) => _done.contains(id);

  /// SMS and chats also count as done when the same text on the same day
  /// was done, because one chat can reach TaskBot two ways (notification
  /// and MMS inbox) with different ids.
  bool isDoneMsg(InputMessage m) =>
      _done.contains(m.id) ||
      (m.source == 'sms' && _done.contains(_textKey(m)));

  void markDone(String id) {
    _done.add(id);
    _failures.remove(id);
  }

  void markDoneMsg(InputMessage m) {
    markDone(m.id);
    if (m.source == 'sms') markDone(_textKey(m));
  }

  static String _textKey(InputMessage m) =>
      messageTextKey(m.body, m.receivedAt.millisecondsSinceEpoch);

  /// Counts a failed try. Returns true if we gave up (now marked done).
  bool recordFailure(InputMessage m) {
    final tries = (_failures[m.id] ?? 0) + 1;
    if (tries >= _maxTries) {
      markDoneMsg(m);
      return true;
    }
    _failures[m.id] = tries;
    return false;
  }

  /// Saves, merging with what another job (e.g. the background SMS job)
  /// may have saved meanwhile.
  Future<void> save() async {
    final prefs = SharedPreferencesAsync();
    final stored = await prefs.getStringList(_kDoneKey) ?? const <String>[];
    final merged = <String>{...stored, ..._done}.toList();
    if (merged.length > _maxDone) {
      merged.removeRange(0, merged.length - _maxDone); // drop the oldest
    }
    await prefs.setStringList(_kDoneKey, merged);
    await prefs.setString(_kFailuresKey, jsonEncode(_failures));
  }
}
