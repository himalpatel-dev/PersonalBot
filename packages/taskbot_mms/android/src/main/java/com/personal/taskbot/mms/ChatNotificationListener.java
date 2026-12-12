package com.personal.taskbot.mms;

import android.app.Notification;
import android.app.Person;
import android.content.ContentResolver;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Parcelable;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;
import android.util.Log;

import java.util.Arrays;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Pattern;

/**
 * Sees new-message notifications from the messaging app. Google Messages does
 * not always save RCS chats where other apps can read them, but it always
 * shows a notification, so this is how TaskBot catches those chats.
 *
 * Only chat messages from other people are kept, and only those that are not
 * in Android's SMS/MMS store (TaskBot already reads those from there).
 * Needs "Notification access" for TaskBot in Android settings.
 */
public class ChatNotificationListener extends NotificationListenerService {
    private static final String TAG = "TaskbotMms";
    private static final List<String> APPS = Arrays.asList(
            "com.google.android.apps.messaging",
            "com.samsung.android.messaging");
    private static final long WINDOW_MS = 2L * 24 * 60 * 60 * 1000;
    // Android's regex already counts Unicode spaces as \s (and refuses the
    // UNICODE_CHARACTER_CLASS flag: it crashed the service).
    private static final Pattern SPACES = Pattern.compile("\\s+");

    private final ExecutorService worker = Executors.newSingleThreadExecutor();

    /** Access was just given (or the phone restarted): check what is showing now. */
    @Override
    public void onListenerConnected() {
        final StatusBarNotification[] active;
        try {
            active = getActiveNotifications();
        } catch (Exception e) {
            return;
        }
        if (active == null) return;
        worker.execute(() -> {
            int added = 0;
            for (StatusBarNotification sbn : active) added += save(sbn);
            Log.d(TAG, "listener connected: " + added + " new chat message(s)");
            if (added > 0) ChatJob.start(getApplicationContext());
        });
    }

    @Override
    public void onNotificationPosted(StatusBarNotification sbn) {
        if (sbn == null || !APPS.contains(sbn.getPackageName())) return;
        worker.execute(() -> {
            int added = save(sbn);
            if (added > 0) {
                Log.d(TAG, "notification: " + added + " new chat message(s)");
                ChatJob.start(getApplicationContext());
            }
        });
    }

    /** Saves the messages from other people in one notification. Returns how many were new. */
    @SuppressWarnings("deprecation")
    private int save(StatusBarNotification sbn) {
        if (!APPS.contains(sbn.getPackageName())) return 0;
        Notification n = sbn.getNotification();
        if (n == null || n.extras == null) return 0;
        // The "3 new messages" summary repeats the single chats: skip it.
        if ((n.flags & Notification.FLAG_GROUP_SUMMARY) != 0) return 0;
        Parcelable[] messages = n.extras.getParcelableArray(Notification.EXTRA_MESSAGES);
        if (messages == null) return 0;
        String me = myName(n.extras);
        long oldest = System.currentTimeMillis() - WINDOW_MS;
        int added = 0;
        for (Parcelable p : messages) {
            if (!(p instanceof Bundle)) continue;
            Bundle b = (Bundle) p;
            CharSequence text = b.getCharSequence("text");
            String from = senderOf(b);
            // No sender means the message was written by you.
            if (text == null || from == null || from.equals(me)) continue;
            String body = text.toString();
            if (body.trim().isEmpty()) continue;
            long time = b.getLong("time");
            if (time <= 0) time = sbn.getPostTime();
            if (time < oldest) continue;
            if (inStore(body, time)) continue; // TaskBot reads it from there
            if (ChatQueue.add(getApplicationContext(), time, from, body)) added++;
        }
        return added;
    }

    @SuppressWarnings("deprecation")
    private static String senderOf(Bundle b) {
        if (Build.VERSION.SDK_INT >= 28) {
            Object o = b.getParcelable("sender_person");
            if (o instanceof Person) {
                Person person = (Person) o;
                if (person.getName() != null && person.getName().length() > 0) {
                    return person.getName().toString();
                }
                String uri = person.getUri();
                if (uri != null && uri.startsWith("tel:")) return uri.substring(4);
                return "Unknown sender";
            }
        }
        CharSequence sender = b.getCharSequence("sender");
        return sender == null || sender.length() == 0 ? null : sender.toString();
    }

    /** Your own name in the chat ("You"), to skip your own messages. */
    @SuppressWarnings("deprecation")
    private static String myName(Bundle extras) {
        if (Build.VERSION.SDK_INT >= 28) {
            Object o = extras.getParcelable(Notification.EXTRA_MESSAGING_PERSON);
            if (o instanceof Person && ((Person) o).getName() != null) {
                return ((Person) o).getName().toString();
            }
        }
        return null;
    }

    /** True if Android's SMS or MMS inbox already has this text (near [time]). */
    private boolean inStore(String body, long time) {
        String want = squash(body);
        ContentResolver cr = getContentResolver();
        String[] range = {String.valueOf(time - WINDOW_MS), String.valueOf(time + WINDOW_MS)};
        try (Cursor c = cr.query(Uri.parse("content://sms/inbox"),
                new String[]{"body"}, "date >= ? AND date <= ?", range, null)) {
            while (c != null && c.moveToNext()) {
                if (want.equals(squash(c.getString(0)))) return true;
            }
        } catch (Exception e) {
            Log.w(TAG, "could not check SMS inbox: " + e);
        }
        // MMS dates are in seconds.
        String[] seconds = {String.valueOf((time - WINDOW_MS) / 1000),
                String.valueOf((time + WINDOW_MS) / 1000)};
        try (Cursor c = cr.query(Uri.parse("content://mms/inbox"),
                new String[]{"_id"}, "date >= ? AND date <= ?", seconds, null)) {
            while (c != null && c.moveToNext()) {
                if (want.equals(squash(TaskbotMmsPlugin.readText(cr, c.getLong(0))))) {
                    return true;
                }
            }
        } catch (Exception e) {
            Log.w(TAG, "could not check MMS inbox: " + e);
        }
        return false;
    }

    private static String squash(String s) {
        return s == null ? "" : SPACES.matcher(s).replaceAll("");
    }
}
