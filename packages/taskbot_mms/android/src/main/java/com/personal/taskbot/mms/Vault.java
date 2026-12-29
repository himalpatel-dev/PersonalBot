package com.personal.taskbot.mms;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import android.util.Log;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.SecureRandom;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Encrypts what TaskBot saves on the phone (activity log, review list, chat
 * queue) with AES-256-GCM.
 *
 * Two keys ("envelope encryption", like Android's own EncryptedFile):
 * - a master key inside the Android Keystore, which never leaves it;
 * - a data key, saved only in encrypted form (encrypted by the master key).
 * The data key is unlocked once per app start, so each line is fast to
 * encrypt. Uninstalling the app deletes both keys.
 */
final class Vault {
    /** Every encrypted text starts with this, so old plain text can be told apart. */
    static final String PREFIX = "e1:";

    private static final String TAG = "TaskbotMms";
    private static final String KEYSTORE = "AndroidKeyStore";
    private static final String MASTER_ALIAS = "taskbot_master_v1";
    private static final String PREFS = "taskbot_vault";
    private static final String WRAPPED_KEY = "data_key_v1";
    private static final String AES_GCM = "AES/GCM/NoPadding";
    private static final int IV_BYTES = 12;
    private static final int TAG_BITS = 128;

    private static final SecureRandom RANDOM = new SecureRandom();
    private static SecretKey dataKey;

    private Vault() {}

    /** Encrypts [plain]. Throws if the phone's key store can't be used. */
    static String seal(Context context, String plain) throws Exception {
        byte[] iv = new byte[IV_BYTES];
        RANDOM.nextBytes(iv);
        Cipher c = Cipher.getInstance(AES_GCM);
        c.init(Cipher.ENCRYPT_MODE, dataKey(context), new GCMParameterSpec(TAG_BITS, iv));
        byte[] ct = c.doFinal(plain.getBytes(StandardCharsets.UTF_8));
        byte[] out = ByteBuffer.allocate(iv.length + ct.length).put(iv).put(ct).array();
        return PREFIX + Base64.encodeToString(out, Base64.NO_WRAP);
    }

    /**
     * Decrypts text made by {@link #seal}. Text without the prefix is old,
     * unencrypted data and is returned as it is. Returns null if the text
     * can't be decrypted (damaged, or made with a key that no longer exists).
     */
    static String open(Context context, String sealed) {
        if (sealed == null) return null;
        if (!sealed.startsWith(PREFIX)) return sealed;
        try {
            byte[] all = Base64.decode(sealed.substring(PREFIX.length()), Base64.NO_WRAP);
            if (all.length <= IV_BYTES) return null;
            Cipher c = Cipher.getInstance(AES_GCM);
            c.init(Cipher.DECRYPT_MODE, dataKey(context),
                    new GCMParameterSpec(TAG_BITS, all, 0, IV_BYTES));
            byte[] plain = c.doFinal(all, IV_BYTES, all.length - IV_BYTES);
            return new String(plain, StandardCharsets.UTF_8);
        } catch (Exception e) {
            return null;
        }
    }

    /** The data key: unlocked from storage, or made the first time. */
    private static synchronized SecretKey dataKey(Context context) throws Exception {
        if (dataKey != null) return dataKey;
        SecretKey master = masterKey();
        SharedPreferences prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String wrapped = prefs.getString(WRAPPED_KEY, null);
        if (wrapped != null) {
            // Two tries: the Keystore sometimes fails once (busy right after
            // the phone starts), and giving up would make old data unreadable.
            for (int attempt = 1; attempt <= 2; attempt++) {
                try {
                    byte[] all = Base64.decode(wrapped, Base64.NO_WRAP);
                    Cipher c = Cipher.getInstance(AES_GCM);
                    c.init(Cipher.DECRYPT_MODE, master,
                            new GCMParameterSpec(TAG_BITS, all, 0, IV_BYTES));
                    byte[] raw = c.doFinal(all, IV_BYTES, all.length - IV_BYTES);
                    dataKey = new SecretKeySpec(raw, "AES");
                    return dataKey;
                } catch (Exception e) {
                    if (attempt == 1) {
                        Log.w(TAG, "data key not unlocked, trying again: " + e);
                        Thread.sleep(300);
                        master = masterKey();
                    } else {
                        // The master key was lost (rare). Old saved data can't
                        // be read any more; start again with a new data key.
                        Log.w(TAG, "data key unreadable, making a new one: " + e);
                    }
                }
            }
        }
        // First time: make a random 256-bit data key and save it encrypted.
        byte[] raw = new byte[32];
        RANDOM.nextBytes(raw);
        Cipher c = Cipher.getInstance(AES_GCM);
        c.init(Cipher.ENCRYPT_MODE, master); // the Keystore picks a random IV
        byte[] iv = c.getIV();
        byte[] ct = c.doFinal(raw);
        byte[] out = ByteBuffer.allocate(iv.length + ct.length).put(iv).put(ct).array();
        if (!prefs.edit().putString(WRAPPED_KEY, Base64.encodeToString(out, Base64.NO_WRAP))
                .commit()) {
            throw new IllegalStateException("could not save the data key");
        }
        dataKey = new SecretKeySpec(raw, "AES");
        return dataKey;
    }

    /** The master key in the Android Keystore (made the first time). */
    private static SecretKey masterKey() throws Exception {
        KeyStore ks = KeyStore.getInstance(KEYSTORE);
        ks.load(null);
        if (ks.containsAlias(MASTER_ALIAS)) {
            return (SecretKey) ks.getKey(MASTER_ALIAS, null);
        }
        KeyGenerator gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE);
        gen.init(new KeyGenParameterSpec.Builder(
                MASTER_ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build());
        return gen.generateKey();
    }
}
