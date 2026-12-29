package com.pablopunk.drain;

import android.app.Activity;
import android.os.Bundle;
import android.system.Os;
import android.util.Log;
import java.io.File;
import java.nio.charset.StandardCharsets;
import org.bloodlang.ui.BloodView;

/** The Android half of the proof of concept: what Blood has no binding for. */
public final class MainActivity extends Activity {
    private static final String TAG = "drain";
    // Codes shared with main.blood.
    private static final int OUT_LOG = 0;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        Log.i(TAG, "activity created, " + (android.os.SystemClock.uptimeMillis()
                - android.os.Process.getStartUptimeMillis()) + " ms after the process started");
        try {
            environment();
            Programs.start(this);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
        System.loadLibrary("drain");
        BloodView view = new BloodView(this);
        view.setId(android.R.id.primary);
        view.setDarkStatusBarIcons(false);
        setContentView(view);
    }

    private static String[] variables = {};

    /** What drain reads from a desktop's environment, and the programs it expects on PATH. */
    private void environment() throws Exception {
        File bin = new File(getFilesDir(), "bin");
        bin.mkdirs();
        String shim = getApplicationInfo().nativeLibraryDir + "/libdrainshim.so";
        for (String name : new String[] {"curl", "secret-tool", "xdg-open"}) {
            File link = new File(bin, name);
            link.delete(); // the library's path changes with each install
            Os.symlink(shim, link.getPath());
        }
        variables = new String[] {
            "DRAIN_BIN", bin.getPath(),
            "HOME", getFilesDir().getPath(),
            "TMPDIR", getCacheDir().getPath(),
            "PATH", bin.getPath() + ":" + Os.getenv("PATH"),
        };
        for (int i = 0; i < variables.length; i += 2) Os.setenv(variables[i], variables[i + 1], true);
    }

    /** Called by drain_jni.c as the library loads: names and values to set, in turn. */
    static String[] variables() {
        return variables;
    }

    /** Called by drain_jni.c on BloodView's render thread. */
    static void fromBlood(int code, byte[] data) {
        if (code == OUT_LOG) Log.i(TAG, new String(data, StandardCharsets.UTF_8));
    }
}
