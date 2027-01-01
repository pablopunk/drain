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
 * `--ez unsecured true` lets the screen with this phone's codes be captured.
 *
 * A job starts the app with no extras, so a `stub` directory in the app's files also turns the
 * stub on: its `mail` file is the inbox, an `id subject` per line, oldest first; `slow` is
 * `<ms> <part of a path>`, answered that much later; and with `locked` there, no secret opens.
 * A release build has `release/`'s Testing, which does none of it.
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

    static boolean unreadable(File files) {
        return new File(files, "stub/locked").exists();
    }

    /** The consent page's address holds nothing secret: the verifier stays in the app. */
    static void auth(String url) {
        Log.i(Platform.TAG, "auth url " + url);
    }

    /** A made-up reply. The made-up tokens end in the account's name. */
    static byte[] reply(URL url, String token, String body) {
        File stub = new File(Platform.context().getFilesDir(), "stub");
        if (!flag("stub") && !stub.isDirectory()) return null;
        String path = url.getPath(), reply = "{}";
        String[] slow = lines(new File(stub, "slow"));
        if (slow.length > 0) {
            String[] asked = slow[0].split(" ", 2);
            if (asked.length == 2 && path.contains(asked[1])) {
                Log.i(Platform.TAG, "stub holds " + path);
                android.os.SystemClock.sleep(Long.parseLong(asked[0]));
            }
        }
        String[] mail = lines(new File(stub, "mail"));
        String history = "" + (mail.length + 1);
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
            reply = "{\"emailAddress\":\"" + who + "@example.org\",\"historyId\":\"" + history + "\"}";
        } else if (path.endsWith("/history")) {
            int since = mail.length + 1;
            for (String pair : url.getQuery().split("&"))
                if (pair.startsWith("startHistoryId=")) since = Integer.parseInt(pair.substring(15));
            StringBuilder added = new StringBuilder();
            for (int i = since - 1; i < mail.length; i++)
                added.append(added.length() == 0 ? "" : ",").append("{\"messagesAdded\":[{\"message\":{\"id\":\"")
                        .append(mail[i].split(" ")[0]).append("\",\"labelIds\":[\"INBOX\",\"UNREAD\"]}}]}");
            reply = "{\"history\":[" + added + "],\"historyId\":\"" + history + "\"}";
        } else if (path.endsWith("/messages")) {
            StringBuilder ids = new StringBuilder();
            for (int i = mail.length - 1; i >= 0; i--)
                ids.append(ids.length() == 0 ? "" : ",").append("{\"id\":\"").append(mail[i].split(" ")[0]).append("\"}");
            reply = "{\"messages\":[" + ids + "]}";
        } else if (path.contains("/messages/")) {
            String id = path.substring(path.lastIndexOf('/') + 1);
            for (int i = 0; i < mail.length; i++) {
                String[] one = mail[i].split(" ", 2);
                if (!one[0].equals(id)) continue;
                reply = "{\"id\":\"" + id + "\",\"labelIds\":[\"INBOX\",\"UNREAD\"],\"snippet\":\"about " + id
                        + "\",\"internalDate\":\"" + (1_700_000_000_000L + i * 60_000L) + "\",\"payload\":{\"headers\":["
                        + "{\"name\":\"From\",\"value\":\"Sender <s@example.org>\"},{\"name\":\"Subject\",\"value\":\""
                        + one[1] + "\"}]}}";
            }
        }
        Log.i(Platform.TAG, "stub " + url.getHost() + path);
        return reply.getBytes(StandardCharsets.UTF_8);
    }

    private static String[] lines(File file) {
        try {
            String text = new String(java.nio.file.Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8).trim();
            return text.isEmpty() ? new String[0] : text.split("\n");
        } catch (java.io.IOException e) {
            return new String[0];
        }
    }
}
