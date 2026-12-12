import 'dart:ui' show DartPluginRegistrant;

import 'package:another_telephony/telephony.dart' show SmsMessage;
import 'package:flutter/foundation.dart';
import 'package:googleapis/gmail/v1.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../auth/google_auth.dart';
import '../pipeline/review_actions.dart';
import '../pipeline/sync_pipeline.dart';
import '../sources/sms_source.dart';
import 'digest.dart';
import 'run_log.dart';

const kGmailTestTask = 'gmailTest';
const kProcessSmsTask = 'processSms';
const kPeriodicSyncTask = 'periodicSync';
const kReviewActionTask = 'reviewAction';

/// Started from Android (ChatJob.java in packages/taskbot_mms) when a chat
/// notification arrives. Keep the name the same there.
const kChatSyncTask = 'chatSync';
const kBgResultKey = 'bg_test_result';

/// WorkManager's name for the 15-minute job (one per phone).
const _kPeriodicName = 'taskbot_sync_15min';

/// Android starts this function in the background (a separate Dart "isolate"),
/// even when the app's screen is not open.
/// `vm:entry-point` stops Flutter from deleting it, because nothing in the
/// app's own code calls it directly.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    DartPluginRegistrant.ensureInitialized(); // load plugins in this isolate
    try {
      switch (task) {
        case kGmailTestTask:
          await runGmailTest();
        case kPeriodicSyncTask:
          await runPeriodicSync();
        case kProcessSmsTask when inputData != null:
          final report = await SyncPipeline.processIncomingSms(
            smsFromTaskData(inputData),
            allowUi: false,
          );
          await RunLog.add('SMS job', report.summary, ok: !report.hasError);
          // false = "try again later" (Gemini busy or no internet).
          // WorkManager then waits a bit longer each time before retrying.
          return report.messagesFailed == 0;
        case kChatSyncTask:
          // A chat arrived as a notification: check SMS + chats now.
          final report = await SyncPipeline.syncSms(allowUi: false);
          await RunLog.add('Chat job', report.summary, ok: !report.hasError);
          return report.messagesFailed == 0; // false = try again later
        case kDigestTask:
          return await runDigest();
        case kReviewActionTask when inputData != null:
          final action = inputData['action'] as String? ?? '';
          final done = await ReviewActions.apply(
            inputData['id'] as String? ?? '',
            action,
            allowUi: false,
          );
          await RunLog.add(
            'Review button',
            done ? 'Tapped "$action": done' : 'Tapped "$action": will retry',
            ok: done,
          );
          return done;
      }
    } catch (e) {
      debugPrint('TaskBot BG: $task failed: $e');
      await RunLog.add(task, 'Error: $e', ok: false);
    }
    return true; // true = success, don't retry
  });
}

/// Starts the 15-minute background sync. Safe to call on every app start:
/// if it's already scheduled, the schedule is kept as it is.
Future<void> registerPeriodicSync() => Workmanager().registerPeriodicTask(
  _kPeriodicName,
  kPeriodicSyncTask,
  frequency: const Duration(minutes: 15), // Android's minimum
  constraints: Constraints(networkType: NetworkType.connected),
  existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
);

/// Runs the same background sync once, right now (for testing).
Future<void> runBackgroundSyncNow() => Workmanager().registerOneOffTask(
  'taskbot_sync_now',
  kPeriodicSyncTask,
  constraints: Constraints(networkType: NetworkType.connected),
  existingWorkPolicy: ExistingWorkPolicy.replace,
  expedited: true,
  outOfQuotaPolicy: OutOfQuotaPolicy.runAsNonExpeditedWorkRequest,
);

/// The 15-minute job: SMS catch-up, then new Gmail, then log what happened.
Future<void> runPeriodicSync() async {
  final sms = await SyncPipeline.syncSms(allowUi: false);
  final gmail = await SyncPipeline.runSync(allowUi: false);
  await RunLog.add(
    '15-min sync',
    'SMS: ${sms.summary}\nGmail: ${gmail.summary}',
    ok: !sms.hasError && !gmail.hasError,
  );
}

/// THE Phase 1 test: can a background job get a Google token and read Gmail?
/// The result is saved so the app's screen can show it afterwards.
Future<void> runGmailTest() async {
  final ranAt = DateTime.now();
  String result;
  try {
    final client = await GoogleAuth.authClient(allowUi: false);
    if (client == null) {
      result =
          '❌ No Google token in the background.\n'
          'Open the app and sign in again.';
    } else {
      try {
        final gmail = GmailApi(client);
        final profile = await gmail.users.getProfile('me');
        final list = await gmail.users.messages.list(
          'me',
          maxResults: 1,
          q: 'in:inbox',
        );

        var subject = '(inbox is empty)';
        final id = list.messages?.firstOrNull?.id;
        if (id != null) {
          final msg = await gmail.users.messages.get(
            'me',
            id,
            format: 'metadata',
            metadataHeaders: ['Subject'],
          );
          subject =
              msg.payload?.headers
                  ?.where((h) => h.name == 'Subject')
                  .firstOrNull
                  ?.value ??
              '(no subject)';
        }
        result =
            '✅ Background job read your Gmail!\n'
            'Account: ${profile.emailAddress}\n'
            'Total emails: ${profile.messagesTotal}\n'
            'Latest inbox email: "$subject"';
      } finally {
        client.close();
      }
    }
  } catch (e) {
    result = '❌ Background job error:\n$e';
  }

  final line = 'Ran at ${_clock(ranAt)}\n$result';
  debugPrint('TaskBot BG: $line'); // visible in `adb logcat`
  await SharedPreferencesAsync().setString(kBgResultKey, line);
}

String _clock(DateTime t) =>
    [t.hour, t.minute, t.second].map((n) => '$n'.padLeft(2, '0')).join(':');

/// Android calls this entry point whenever a new SMS arrives in the background.
///
/// Android may stop this SMS handler after about 10 seconds, which is too
/// short for Gemini + Calendar. So it only hands the SMS to a WorkManager job,
/// which gets several minutes, waits for internet, and retries on failure.
@pragma('vm:entry-point')
void smsBackgroundHandler(SmsMessage message) async {
  DartPluginRegistrant.ensureInitialized();
  final msg = smsToInputMessage(message);
  // Don't print the SMS text: logcat can be read over USB.
  debugPrint('TaskBot SMS BG: SMS from ${msg.from}, queueing job ${msg.id}');
  try {
    // This handler runs in its own Dart isolate, so WorkManager must be
    // set up here too before it can queue a job.
    await Workmanager().initialize(callbackDispatcher);
    await Workmanager().registerOneOffTask(
      msg.id, // one job per SMS, even if Android delivers it twice
      kProcessSmsTask,
      inputData: smsToTaskData(msg),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      expedited: true, // run now, not in a few minutes
      outOfQuotaPolicy: OutOfQuotaPolicy.runAsNonExpeditedWorkRequest,
    );
  } catch (e) {
    // Could not queue the job: process the SMS right here instead.
    // If this gets cut off, the next inbox scan still picks it up.
    debugPrint('TaskBot SMS BG: could not queue job ($e), processing now');
    try {
      await SyncPipeline.processIncomingSms(msg, allowUi: false);
    } catch (e) {
      debugPrint('TaskBot SMS BG Error: $e');
    }
  }
}
