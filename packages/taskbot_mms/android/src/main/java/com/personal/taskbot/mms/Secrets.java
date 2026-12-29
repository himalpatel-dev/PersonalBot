package com.personal.taskbot.mms;

import android.content.Context;
import android.content.SharedPreferences;

/**
 * Small secrets (the Gemini API key), encrypted with {@link Vault}.
 *
 * TaskBot's screen and its background jobs run as separate Flutter engines
 * in the same app process. Everything here is static and locked, so all
 * engines share one key and one copy of the data, and a secret written by
 * one engine can be read by the others straight away.
 *
 * A secret that can't be decrypted is reported as missing but is NOT
 * deleted, so a passing Keystore error never loses it.
 */
final class Secrets {
    private static final String PREFS = "taskbot_secrets";

    private Secrets() {}

    /** The secret, or null if it isn't saved or can't be decrypted. */
    static synchronized String read(Context context, String name) {
        String sealed = prefs(context).getString(name, null);
        if (sealed == null || !sealed.startsWith(Vault.PREFIX)) return null;
        return Vault.open(context, sealed);
    }

    /** Saves the secret encrypted. Throws if it can't be encrypted or saved. */
    static synchronized void write(Context context, String name, String value) throws Exception {
        String sealed = Vault.seal(context, value);
        if (!prefs(context).edit().putString(name, sealed).commit()) {
            throw new IllegalStateException("could not save " + name);
        }
    }

    static synchronized void delete(Context context, String name) {
        prefs(context).edit().remove(name).commit();
    }

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }
}
