package com.pablopunk.drain;

import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.util.Log;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/**
 * Mail fetched while drain is closed, so that opening it shows what is already there. The system's
 * scheduler wakes it; `loop.blood` is told `IN_SYNC` and given turns until it answers `OUT_IDLE`.
 * With the activity alive but behind, its own Blood does it. With none, Blood is opened here
 * without a view, on a thread of its own, and only one of the two is ever open: both write the
 * same outbox and cache. Everything here is the main thread's but `Headless`'s own.
 *
 * Leaving drain with changes still being sent asks for one more run, right away: a process left
 * behind soon has no network, and is then frozen.
 */
public final class Sync extends JobService {
    private static final int FETCH = 1, SEND = 2;
    private static final long PERIOD_MS = 15 * 60_000, LIMIT_MS = 60_000, TURN_MS = 100;
    private static final Handler main = new Handler(Looper.getMainLooper());
    private static Run run;
    private static volatile Headless headless;

    /** Scheduled while there is an account, and left as it is if it already is. */
    static void update(Context context) {
        JobScheduler jobs = context.getSystemService(JobScheduler.class);
        if (!Secrets.signedIn(context)) {
            jobs.cancel(FETCH);
            jobs.cancel(SEND);
        } else if (jobs.getPendingJob(FETCH) == null) {
            jobs.schedule(job(context, FETCH)
                    .setPeriodic(PERIOD_MS)
                    .setRequiresBatteryNotLow(true)
                    .setPersisted(true)
                    .build());
        }
    }

    /** The app is being left: a run at once, if there are changes on their way to Gmail. */
    static void leaving(Context context) {
        if (!unsent(context) || !Secrets.signedIn(context)) return;
        JobScheduler jobs = context.getSystemService(JobScheduler.class);
        if (Build.VERSION.SDK_INT >= 31
                && jobs.schedule(job(context, SEND).setExpedited(true).build()) == JobScheduler.RESULT_SUCCESS) return;
        // With the expedited quota spent, or before Android 12.
        jobs.schedule(job(context, SEND).build());
    }

    private static JobInfo.Builder job(Context context, int id) {
        return new JobInfo.Builder(id, new ComponentName(context, Sync.class))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY);
    }

    /** Whether `drain.outbox`'s file holds a change. */
    private static boolean unsent(Context context) {
        try {
            File outbox = new File(context.getFilesDir(), ".config/drain/outbox.json");
            return new String(Files.readAllBytes(outbox.toPath()), StandardCharsets.UTF_8).contains("\"action\"");
        } catch (IOException e) {
            return false;
        }
    }

    @Override public boolean onStartJob(JobParameters params) {
        Platform.init(this);
        if (!Secrets.signedIn(this)) {
            update(this);
            return false;
        }
        // In front, the app syncs by itself. A run under way does what another would.
        if (Platform.inFront() || run != null || params.getJobId() == SEND && !unsent(this)) return false;
        run = new Run(this, params);
        run.start();
        return true;
    }

    /** The system stops a job: no `jobFinished`, and the next period does what is left. */
    @Override public boolean onStopJob(JobParameters params) {
        Log.i(Platform.TAG, "sync stopped by the system");
        if (run != null && run.params.getJobId() == params.getJobId()) run.end(false);
        return false;
    }

    /** One job's run, ended once. */
    private static final class Run implements Runnable {
        private final JobService service;
        private final JobParameters params;
        private final long since = System.nanoTime();
        private boolean live;

        Run(JobService service, JobParameters params) {
            this.service = service;
            this.params = params;
        }

        private final Runnable limit = () -> {
            Log.i(Platform.TAG, "sync ran out of time");
            end(true);
        };

        void start() {
            main.postDelayed(limit, LIMIT_MS);
            live = Platform.alive();
            if (!live) {
                Log.i(Platform.TAG, "sync without an activity");
                headless = new Headless(service.getApplicationContext());
                headless.begin();
                return;
            }
            Log.i(Platform.TAG, "sync behind the activity");
            // The Keystore is another process's: asked off the main thread.
            new Thread(() -> {
                boolean readable = Secrets.readable(service);
                main.post(() -> {
                    if (run != this) return;
                    if (!readable) {
                        Log.w(Platform.TAG, "sync: a secret can't be read now");
                        end(true);
                        return;
                    }
                    Platform.tell(Platform.IN_SYNC, "");
                    main.postDelayed(this, TURN_MS);
                });
            }).start();
        }

        /** A turn for the activity's Blood, which otherwise gets one as each request ends. */
        @Override public void run() {
            Platform.tell(Platform.IN_WAKE, "");
            main.postDelayed(this, TURN_MS);
        }

        void end(boolean finished) {
            if (run != this) return;
            run = null;
            main.removeCallbacks(limit);
            main.removeCallbacks(this);
            if (headless != null) {
                headless.close();
                headless = null;
            }
            Log.i(Platform.TAG, "sync over after " + (System.nanoTime() - since) / 1_000_000 + " ms");
            if (finished) service.jobFinished(params, false);
        }
    }

    // ---- what the app tells a run ----

    /** The activity's Blood is done (`OUT_IDLE`). */
    static void idle(String failed) {
        if (run == null || !run.live) return;
        Log.i(Platform.TAG, failed.isEmpty() ? "sync done" : "sync " + failed);
        run.end(true);
    }

    /** The app came to the front, or its activity went: the run has no more to do. */
    static void over() {
        if (run != null && run.live) run.end(true);
    }

    /** An activity is about to open Blood: the one without a view is closed first. */
    static void yield() {
        if (headless == null || run == null) return;
        Log.i(Platform.TAG, "sync gives way to the activity");
        run.end(true);
    }

    // ---- the Blood without a view ----

    static boolean onOwnThread() {
        Headless open = headless;
        return open != null && open.thread == Thread.currentThread();
    }

    /** A request ended. True when it was the headless one's to hear. Any thread. */
    static boolean wake() {
        Headless open = headless;
        if (open == null) return false;
        open.handler.post(open.turn);
        return true;
    }

    /** All it asks of the platform that is done: the log, and that it is over. Its thread. */
    static void told(int code, String text) {
        Headless open = headless;
        if (open == null) return;
        if (code == Platform.OUT_LOG) Log.i(Platform.TAG, text);
        else if (code == Platform.OUT_IDLE) {
            Log.i(Platform.TAG, text.isEmpty() ? "sync done" : "sync " + text);
            open.done = true;
        }
    }

    /** A secret could not be read after all: nothing more is done with this Blood. Its thread. */
    static void abort() {
        Headless open = headless;
        if (open != null) open.done = true;
    }

    private static final class Headless {
        final HandlerThread thread = new HandlerThread("drain-sync");
        final Handler handler;
        private final Context app;
        private long host;
        private boolean closed;
        volatile boolean done;

        Headless(Context app) {
            this.app = app;
            thread.start();
            handler = new Handler(thread.getLooper());
        }

        /** Once `headless` is this, which is how its thread is known. */
        void begin() {
            handler.post(this::start);
        }

        private void start() {
            if (closed) return;
            // The view of an activity just gone closes on its own thread.
            if (Platform.hosts() > 0) {
                handler.postDelayed(this::start, TURN_MS);
                return;
            }
            if (!Secrets.readable(app)) {
                Log.w(Platform.TAG, "sync: a secret can't be read now");
                finish();
                return;
            }
            Platform.load();
            host = nativeOpen();
            if (host == 0) {
                finish();
                return;
            }
            give(Platform.IN_SYNC);
        }

        /** A turn for a request that ended, and one that comes by itself when none does. */
        final Runnable turn = () -> give(Platform.IN_WAKE);
        private final Runnable tick = () -> give(Platform.IN_WAKE);

        private void give(int kind) {
            if (closed || host == 0) return;
            nativeEvent(host, kind, "".getBytes(StandardCharsets.UTF_8));
            if (done) {
                finish();
                return;
            }
            handler.removeCallbacks(tick);
            handler.postDelayed(tick, TURN_MS);
        }

        /** From its own thread: the run is over, which closes this. */
        private void finish() {
            handler.removeCallbacks(turn);
            handler.removeCallbacks(tick);
            main.post(() -> {
                if (headless == this && run != null) run.end(true);
            });
        }

        /** Closes Blood on its thread and ends the thread, waiting: no other may open meanwhile. */
        void close() {
            handler.post(() -> {
                closed = true;
                if (host != 0) nativeClose(host);
                host = 0;
                handler.removeCallbacksAndMessages(null);
            });
            thread.quitSafely();
            try {
                thread.join();
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }
    }

    // drain_jni.c: Blood's own exports, which BloodView otherwise calls.
    private static native long nativeOpen();
    private static native void nativeEvent(long host, int kind, byte[] text);
    private static native void nativeClose(long host);
}
