package com.pablopunk.drain;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import android.util.Log;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Each secret sealed under a key that stays in the Android Keystore. Nothing secret is logged. */
final class Secrets {
    private static final String KEY_ALIAS = "drain";

    private static SharedPreferences prefs(Context app) {
        return app.getSharedPreferences("secrets", Context.MODE_PRIVATE);
    }

    /** Whether a Gmail account's sign-in is saved: `drain.keyring`'s `gmail` and `gmail-<address>`. */
    static boolean signedIn(Context app) {
        for (String key : prefs(app).getAll().keySet())
            if (key.startsWith("secret:gmail")) return true;
        return false;
    }

    /**
     * Whether every saved secret opens now. Blood takes a lookup that fails for no token, and signs
     * out: it is not woken behind the user's back while one would.
     */
    static synchronized boolean readable(Context app) {
        for (String key : prefs(app).getAll().keySet()) {
            if (!key.startsWith("secret:")) continue;
            Platform.Job job = new Platform.Job();
            run(app, job, "lookup", key.substring(7), "");
            if (job.code != 0) return false;
        }
        return true;
    }

    static synchronized void run(Context app, Platform.Job job, String action, String account, String secret) {
        SharedPreferences prefs = prefs(app);
        try {
            if (action.equals("clear")) {
                prefs.edit().remove("iv:" + account).remove("secret:" + account).commit();
                Sync.update(app);
                job.code = 0;
                return;
            }
            KeyStore keys = KeyStore.getInstance("AndroidKeyStore");
            keys.load(null);
            if (!keys.containsAlias(KEY_ALIAS)) {
                KeyGenerator make = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
                make.init(new KeyGenParameterSpec.Builder(KEY_ALIAS,
                        KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .build());
                make.generateKey();
            }
            SecretKey key = (SecretKey) keys.getKey(KEY_ALIAS, null);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            if (action.equals("store")) {
                cipher.init(Cipher.ENCRYPT_MODE, key);
                byte[] sealed = cipher.doFinal(secret.getBytes(StandardCharsets.UTF_8));
                boolean kept = prefs.edit()
                        .putString("iv:" + account, Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP))
                        .putString("secret:" + account, Base64.encodeToString(sealed, Base64.NO_WRAP))
                        .commit();
                Sync.update(app);
                job.code = kept ? 0 : 1;
                return;
            }
            String sealed = prefs.getString("secret:" + account, null);
            if (sealed == null) {
                job.code = 1;
                return;
            }
            if (Testing.unreadable(app.getFilesDir())) throw new GeneralSecurityException();
            cipher.init(Cipher.DECRYPT_MODE, key,
                    new GCMParameterSpec(128, Base64.decode(prefs.getString("iv:" + account, ""), Base64.NO_WRAP)));
            job.out = cipher.doFinal(Base64.decode(sealed, Base64.NO_WRAP));
            job.code = 0;
        } catch (GeneralSecurityException | java.io.IOException | RuntimeException e) {
            Log.e(Platform.TAG, "keystore " + action + ": " + e.getClass().getSimpleName());
            // Behind the user's back such a lookup is never answered, and the run ends.
            if (action.equals("lookup") && Sync.onOwnThread()) {
                Sync.abort();
                return;
            }
            job.code = 1;
        }
    }
}
