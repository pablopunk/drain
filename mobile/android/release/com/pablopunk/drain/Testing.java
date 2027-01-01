package com.pablopunk.drain;

import android.content.Intent;
import java.io.File;
import java.net.URL;

/** A release build takes nothing from whoever launches it (see `debug/`'s). */
final class Testing {
    static void launched(Intent intent) {}
    static boolean flag(String name) { return false; }
    static File scanFeed(File files) { return null; }
    static boolean scanDenied() { return false; }
    static boolean unreadable(File files) { return false; }
    static void auth(String url) {}
    static byte[] reply(URL url, String token, String body) { return null; }
}
