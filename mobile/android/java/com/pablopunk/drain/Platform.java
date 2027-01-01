package com.pablopunk.drain;

import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.webkit.MimeTypeMap;
import androidx.browser.customtabs.CustomTabsIntent;
import androidx.core.content.FileProvider;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import org.bloodlang.ui.BloodView;
import org.json.JSONObject;

/**
 * What drain asks of Android, and what is told back: `main.blood`'s `Native` (through
 * jni/drain_jni.c) on BloodView's thread, and the events of `loop.blood` the other way.
 */
final class Platform {
    static final String TAG = "drain";

    // `loop.blood`'s codes, both ways. `WAKE` is Android's own: it only has the loop take a turn.
    static final int OUT_LOG = 0, OUT_READER = 1, OUT_READER_HIDE = 2, OUT_IMAGES = 3, OUT_SHEET = 4,
            OUT_PROMPT = 5, OUT_CLOSE_BROWSER = 6, OUT_HAPTIC = 8, OUT_SCAN = 9, OUT_SCAN_STATE = 10,
            OUT_SCAN_DONE = 11, OUT_CHROME = 12, OUT_SCROLL_BY = 13,
            OUT_FAVICONS = 15, OUT_CODES = 16, OUT_CODES_DONE = 17, OUT_IDLE = 18;
    static final int IN_APPEARANCE = 1001, IN_FOREGROUND = 1002, IN_SHEET = 1003, IN_READER_SWIPE = 1004,
            IN_REPORT = 1005, IN_IMAGES = 1006, IN_PROMPT = 1007, IN_SCANNED = 1009, IN_SCROLL = 1010,
            IN_ACTION = 1011, IN_WAKE = 1012, IN_FAVICONS = 1013,
            IN_BACKGROUND = 1014, IN_ONLINE = 1015, IN_SYNC = 1016;

    static final class Job {
        volatile int code = -1;
        volatile byte[] out = new byte[0];
        volatile boolean dropped;

        void done(int code, byte[] out) {
            if (out != null) this.out = out;
            this.code = code;
            wake();
        }
    }

    private static final Handler main = new Handler(Looper.getMainLooper());
    private static final ConcurrentHashMap<Long, Job> jobs = new ConcurrentHashMap<>();
    private static final AtomicLong ids = new AtomicLong();
    private static final ArrayDeque<Object[]> waiting = new ArrayDeque<>();
    private static Context app;
    private static MainActivity screen;
    private static BloodView blood;
    /** Until when a sign-in in the browser is watched for, with drain behind it. */
    static volatile long signingIn;
    private static boolean loaded, front;
    /** How many Bloods are open: the view's, or `Sync`'s without one. */
    private static final AtomicInteger hosts = new AtomicInteger();

    static void init(Context context) {
        app = context.getApplicationContext();
    }

    static synchronized void load() {
        if (loaded) return;
        loaded = true;
        System.loadLibrary("drain");
    }

    static Context context() {
        return app;
    }

    static int hosts() {
        return hosts.get();
    }

    /** Called by Blood as it opens and closes. */
    static void opened(int by) {
        hosts.addAndGet(by);
    }

    /** Whether there is an activity, and whether it is resumed. */
    static boolean alive() {
        return screen != null;
    }

    static boolean inFront() {
        return front;
    }

    static void front(boolean resumed) {
        front = resumed;
        if (resumed) Sync.over();
    }

    static void attach(MainActivity activity, BloodView view) {
        screen = activity;
        blood = view;
        flush();
    }

    static void detach(MainActivity activity) {
        if (screen != activity) return;
        screen = null;
        blood = null;
        front = false;
        waiting.clear();
        Sync.over();
    }

    // ---- to Blood ----

    /** Queues an event for Blood. Any thread. */
    static void tell(int kind, String text) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            main.post(() -> tell(kind, text));
            return;
        }
        waiting.add(new Object[] {kind, text.getBytes(StandardCharsets.UTF_8)});
        flush();
    }

    private static final Runnable retry = Platform::flush;

    private static void flush() {
        main.removeCallbacks(retry);
        while (!waiting.isEmpty()) {
            Object[] next = waiting.peek();
            // With no activity there is no one to tell.
            if (blood == null) {
                waiting.clear();
                return;
            }
            // False until the view is attached.
            if (!blood.postEvent((Integer) next[0], (byte[]) next[1])) {
                main.postDelayed(retry, 30);
                return;
            }
            waiting.remove();
        }
    }

    private static void wake() {
        if (!Sync.wake()) tell(IN_WAKE, "");
    }

    static void act(String name) {
        tell(IN_ACTION, name);
    }

    static void act(String name, String argument) {
        tell(IN_ACTION, name + "\n" + argument);
    }

    // ---- what Blood calls, on its own thread ----

    /** Called by drain_jni.c as the library loads: names and values to set, in turn. */
    static String[] variables() {
        return new String[] {
            "HOME", app.getFilesDir().getPath(),
            "TMPDIR", app.getCacheDir().getPath(),
        };
    }

    static long request(byte[] op, byte[] args) {
        String what = new String(op, StandardCharsets.UTF_8);
        String[] all = new String(args, StandardCharsets.UTF_8).split("\u001f", -1);
        String first = all.length > 0 ? all[0] : "", second = all.length > 1 ? all[1] : "";
        long id = ids.incrementAndGet();
        Job job = new Job();
        jobs.put(id, job);
        switch (what) {
            case "http":
                Http.run(job, first);
                break;
            case "lookup":
            case "store":
            case "clear":
                Secrets.run(app, job, what, first, second);
                break;
            case "open":
            case "auth":
                // Nothing is opened from behind.
                if (Sync.onOwnThread()) {
                    job.code = 1;
                    break;
                }
                if (what.equals("auth")) {
                    signingIn = android.os.SystemClock.elapsedRealtime() + 600_000;
                    Testing.auth(first);
                }
                main.post(() -> open(first));
                job.code = 0;
                break;
            default:
                job.code = 1;
        }
        return id;
    }

    static int poll(long id) {
        Job job = jobs.get(id);
        return job == null ? 1 : job.code;
    }

    static int length(long id) {
        Job job = jobs.get(id);
        return job == null ? 0 : job.out.length;
    }

    static byte[] take(long id) {
        Job job = jobs.get(id);
        return job == null ? null : job.out;
    }

    static void drop(long id) {
        Job job = jobs.remove(id);
        if (job != null) job.dropped = true;
    }

    static boolean flag(byte[] name) {
        return Testing.flag(new String(name, StandardCharsets.UTF_8));
    }

    static void call(int code, byte[] data) {
        String text = new String(data, StandardCharsets.UTF_8);
        if (Sync.onOwnThread()) {
            Sync.told(code, text);
            return;
        }
        // Once Blood's event is over: what follows may lay the screen out again.
        main.post(() -> perform(code, text));
    }

    private static void perform(int code, String data) {
        if (code == OUT_LOG) {
            Log.i(TAG, data);
            return;
        }
        if (code == OUT_IDLE) {
            Sync.idle(data);
            return;
        }
        if (code == OUT_FAVICONS) {
            Favicons.fetch(data);
            return;
        }
        if (screen == null) return;
        try {
            JSONObject json = data.startsWith("{") ? new JSONObject(data) : null;
            screen.perform(code, data, json);
        } catch (org.json.JSONException e) {
            Log.e(TAG, "bad message " + code);
        }
    }

    // ---- the browser ----

    static boolean open(String target) {
        Context from = screen != null ? screen : app;
        try {
            if (target.startsWith("/")) {
                Uri file = FileProvider.getUriForFile(app, app.getPackageName() + ".files", new File(target));
                String kind = MimeTypeMap.getSingleton().getMimeTypeFromExtension(
                        target.substring(target.lastIndexOf('.') + 1).toLowerCase(java.util.Locale.ROOT));
                Intent view = new Intent(Intent.ACTION_VIEW)
                        .setDataAndType(file, kind == null ? "application/octet-stream" : kind)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                start(from, Intent.createChooser(view, null));
                return true;
            }
            Uri url = Uri.parse(target);
            String scheme = url.getScheme() == null ? "" : url.getScheme();
            if (scheme.equals("https") || scheme.equals("http")) {
                CustomTabsIntent tab = new CustomTabsIntent.Builder().setShowTitle(true).build();
                if (screen == null) tab.intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                tab.launchUrl(from, url);
                return true;
            }
            if (scheme.equals("mailto")) {
                start(from, new Intent(Intent.ACTION_SENDTO, url));
                return true;
            }
        } catch (RuntimeException e) {
            Log.e(TAG, "nothing opens it: " + e.getClass().getSimpleName());
        }
        return false;
    }

    private static void start(Context from, Intent intent) {
        if (!(from instanceof android.app.Activity)) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        from.startActivity(intent);
    }
}
