package com.personal.taskbot.mms;

import android.content.Context;
import android.util.Log;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Chat messages seen in notifications, saved in the app's private files until
 * TaskBot checks them. Entries are kept 2 days; TaskBot's "done" list makes
 * sure each one is checked only once, so nothing is ever removed by hand.
 */
final class ChatQueue {
    private static final String TAG = "TaskbotMms";
    private static final String FILE = "chat_queue.jsonl";
    private static final long KEEP_MS = 2L * 24 * 60 * 60 * 1000;
    private static final int MAX_ENTRIES = 300;
    private static final Object LOCK = new Object();

    private ChatQueue() {}

    /** All saved messages from the last 2 days, in the order they were saved. */
    static List<JSONObject> readAll(Context context) {
        synchronized (LOCK) {
            List<JSONObject> out = new ArrayList<>();
            File file = new File(context.getFilesDir(), FILE);
            if (!file.exists()) return out;
            long oldest = System.currentTimeMillis() - KEEP_MS;
            try (BufferedReader in = new BufferedReader(new InputStreamReader(
                    new FileInputStream(file), StandardCharsets.UTF_8))) {
                String line;
                while ((line = in.readLine()) != null) {
                    try {
                        JSONObject o = new JSONObject(line);
                        if (o.optLong("time") >= oldest) out.add(o);
                    } catch (Exception ignored) {
                        // a half-written line: skip it
                    }
                }
            } catch (Exception e) {
                Log.w(TAG, "could not read chat queue: " + e);
            }
            return out;
        }
    }

    /** Saves one message. Returns false if it was already saved. */
    static boolean add(Context context, long time, String from, String text) {
        synchronized (LOCK) {
            String key = time + "|" + from.hashCode() + "|" + text.hashCode();
            List<JSONObject> all = readAll(context);
            for (JSONObject o : all) {
                if (key.equals(o.optString("key"))) return false;
            }
            try {
                JSONObject o = new JSONObject();
                o.put("key", key);
                o.put("time", time);
                o.put("from", from);
                o.put("text", text);
                all.add(o);
            } catch (Exception e) {
                return false;
            }
            while (all.size() > MAX_ENTRIES) all.remove(0);

            // Write a new file, then swap it in, so a crash never leaves half a file.
            File dir = context.getFilesDir();
            File tmp = new File(dir, FILE + ".tmp");
            try (Writer w = new OutputStreamWriter(
                    new FileOutputStream(tmp), StandardCharsets.UTF_8)) {
                for (JSONObject o : all) w.write(o.toString() + "\n");
            } catch (Exception e) {
                Log.w(TAG, "could not save chat queue: " + e);
                return false;
            }
            return tmp.renameTo(new File(dir, FILE));
        }
    }
}
