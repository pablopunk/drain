package com.pablopunk.drain;

import android.content.Intent;
import android.util.Log;
import java.io.File;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/**
 * For driving a debug build with made-up data, by `am start` extras: `--ez fake true` shows the
 * sample inbox, `--ez signin true` presses "Sign in with Google", `--ez stub true` answers every
 * request itself, `--es scanfeed DIR` (in the app's files) shows the scanner those pictures of
 * codes instead of the camera, `--ez scandenied true` acts as a refused camera, and
 * `--ez unsecured true` lets the screen with this phone's codes be captured. A release
 * build has `release/`'s Testing, which does none of it.
 */
final class Testing {
    private static Intent asked = new Intent();

    static void launched(Intent intent) {
        if (intent != null) asked = intent;
    }

    static boolean flag(String name) {
        return asked.getBooleanExtra(name.replace("--", ""), false);
    }

    static File scanFeed(File files) {
        String dir = asked.getStringExtra("scanfeed");
        return dir == null ? null : new File(files, dir);
    }

    static boolean scanDenied() {
        return flag("scandenied");
    }

    /** The consent page's address holds nothing secret: the verifier stays in the app. */
    static void auth(String url) {
        Log.i(Platform.TAG, "auth url " + url);
    }

    /** A made-up reply. The made-up tokens end in the account's name. */
    static byte[] reply(URL url, String token, String body) {
        if (!flag("stub")) return null;
        String path = url.getPath(), reply = "{}";
        if (path.endsWith("/token")) {
            String who = "";
            for (String pair : (body == null ? "" : body).split("&"))
                if (pair.startsWith("refresh_token=")) who = pair.substring(pair.lastIndexOf('-') + 1);
            reply = "{\"access_token\":\"test-" + who + "\",\"expires_in\":3600}";
            // Trading a consent's code also gives the token that lasts.
            if (body != null && body.contains("grant_type=authorization_code"))
                reply = "{\"access_token\":\"test-signed\",\"expires_in\":3600,\"refresh_token\":\"made-up-token-signed\","
                        + "\"scope\":\"https://www.googleapis.com/auth/gmail.modify\"}";
        } else if (path.endsWith("/profile")) {
            String who = token.substring(token.lastIndexOf('-') + 1);
            if (who.isEmpty()) who = "signed";
            reply = "{\"emailAddress\":\"" + who + "@example.org\",\"historyId\":\"1\"}";
        }
        Log.i(Platform.TAG, "stub " + url.getHost() + path);
        return reply.getBytes(StandardCharsets.UTF_8);
    }
}
