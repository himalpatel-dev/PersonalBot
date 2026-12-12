package com.personal.taskbot.mms;

import android.content.Context;
import android.util.Log;

import androidx.work.Constraints;
import androidx.work.Data;
import androidx.work.ExistingWorkPolicy;
import androidx.work.ListenableWorker;
import androidx.work.NetworkType;
import androidx.work.OneTimeWorkRequest;
import androidx.work.OutOfQuotaPolicy;
import androidx.work.WorkManager;

/**
 * Starts TaskBot's Dart job "chatSync" right away, through the workmanager
 * plugin's worker (the same way the app's SMS job is started). If this ever
 * fails, the 15-minute sync still picks the chat up.
 */
final class ChatJob {
    private static final String TAG = "TaskbotMms";
    /** Must match kChatSyncTask in lib/background/background.dart. */
    private static final String DART_TASK = "chatSync";
    private static final String WORKER =
            "dev.fluttercommunity.workmanager.BackgroundWorker";
    private static final String DART_TASK_KEY =
            "dev.fluttercommunity.workmanager.DART_TASK";

    private ChatJob() {}

    @SuppressWarnings("unchecked")
    static void start(Context context) {
        try {
            Class<? extends ListenableWorker> worker =
                    (Class<? extends ListenableWorker>) Class.forName(WORKER);
            OneTimeWorkRequest request = new OneTimeWorkRequest.Builder(worker)
                    .setInputData(new Data.Builder()
                            .putString(DART_TASK_KEY, DART_TASK)
                            .build())
                    .setConstraints(new Constraints.Builder()
                            .setRequiredNetworkType(NetworkType.CONNECTED)
                            .build())
                    .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
                    .build();
            // If a chat job is already running, run another one after it,
            // so a message that came in meanwhile is not left waiting.
            WorkManager.getInstance(context).enqueueUniqueWork(
                    "taskbot_chat_now", ExistingWorkPolicy.APPEND_OR_REPLACE, request);
        } catch (Throwable e) {
            Log.w(TAG, "could not start chat job: " + e);
        }
    }
}
