package com.pablopunk.drain;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.view.Display;
import android.view.HapticFeedbackConstants;
import android.view.WindowManager;
import android.widget.FrameLayout;
import androidx.activity.BackEventCompat;
import androidx.activity.OnBackPressedCallback;
import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.view.WindowCompat;
import org.bloodlang.ui.BloodView;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * drain's Android shell. Blood draws the mail rows (`BloodView`) and says what everything around
 * them shows (`mobile/ios/chrome.blood`); this shows it with Material's parts, and says what was
 * used.
 */
public final class MainActivity extends AppCompatActivity {
    private final Handler main = new Handler(Looper.getMainLooper());
    private FrameLayout root;
    private BloodView blood;
    private ListScreen list;
    private Reader reader;
    private Settings settings;
    private Scanner scanner;
    private Codes codes;
    private JSONObject state;
    /** The screen the user went back from, until Blood has closed it. */
    private String leaving = "";
    private boolean resumed, started, signingSeen;
    private double owed;
    private int top, bottom;
    private ActivityResultLauncher<String> permission;

    /** A network again: what didn't come without one is asked for. */
    private final android.net.ConnectivityManager.NetworkCallback network = new android.net.ConnectivityManager.NetworkCallback() {
        @Override public void onAvailable(android.net.Network found) {
            main.post(() -> Platform.tell(Platform.IN_ONLINE, ""));
        }
    };

    private final OnBackPressedCallback back = new OnBackPressedCallback(false) {
        // Predictive back: the screen on top follows the finger.
        @Override public void handleOnBackStarted(BackEventCompat event) {}

        @Override public void handleOnBackProgressed(BackEventCompat event) {
            android.view.View over = overlay();
            if (over == null) return;
            float p = event.getProgress();
            over.setScaleX(1 - 0.1f * p);
            over.setScaleY(1 - 0.1f * p);
            over.setTranslationX((event.getSwipeEdge() == BackEventCompat.EDGE_LEFT ? 1 : -1) * Kit.dp(MainActivity.this, 24) * p);
        }

        @Override public void handleOnBackCancelled() {
            android.view.View over = overlay();
            if (over != null) over.animate().scaleX(1).scaleY(1).translationX(0).setDuration(150);
        }

        @Override public void handleOnBackPressed() {
            goBack();
        }
    };

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (resumed || Platform.signingIn > SystemClock.elapsedRealtime()) Platform.tell(Platform.IN_WAKE, "");
            main.postDelayed(this, 1000);
        }
    };

    @Override protected void onCreate(Bundle saved) {
        setTheme(R.style.Theme_Drain);
        super.onCreate(saved);
        Testing.launched(getIntent());
        Platform.init(this);
        // Before BloodView opens its own.
        Sync.yield();
        Platform.load();
        Sync.update(this);
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        fastest();
        permission = registerForActivityResult(new ActivityResultContracts.RequestPermission(), granted -> {
            if (scanner == null) return;
            if (granted) scanner.camera();
            else scanner.denied();
        });
        getOnBackPressedDispatcher().addCallback(this, back);

        root = new FrameLayout(this);
        blood = new BloodView(this, BloodView.Blending.SRGB);
        blood.setId(android.R.id.primary);
        list = new ListScreen(this, root, blood);
        setContentView(root);
        build();
        root.setOnApplyWindowInsetsListener((v, insets) -> {
            androidx.core.view.WindowInsetsCompat all = androidx.core.view.WindowInsetsCompat.toWindowInsetsCompat(insets);
            androidx.core.graphics.Insets bars = all.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars()
                    | androidx.core.view.WindowInsetsCompat.Type.displayCutout() | androidx.core.view.WindowInsetsCompat.Type.ime());
            top = bars.top;
            bottom = bars.bottom;
            root.setPadding(bars.left, 0, bars.right, 0);
            pad();
            return insets;
        });
        Platform.attach(this, blood);
        appearance();
        main.postDelayed(tick, 1000);
        getSystemService(android.net.ConnectivityManager.class).registerDefaultNetworkCallback(network);
    }

    /** The screens over the list, made again when light turns dark; the list and Blood stay. */
    private void build() {
        root.removeAllViews();
        list.build(this::goBack);
        root.addView(list.view);
        settings = new Settings(this, this::goBack);
        reader = new Reader(this, this::goBack);
        for (android.view.View over : new android.view.View[] {settings.view, reader.view}) {
            over.setVisibility(android.view.View.GONE);
            root.addView(over);
        }
    }

    private void pad() {
        list.insets(top, bottom);
        reader.view.setPadding(0, top, 0, 0);
        reader.bar.setPadding(0, 0, 0, bottom);
        settings.view.setPadding(0, top, 0, 0);
        settings.scroll.setPadding(0, 0, 0, bottom);
        if (scanner != null) scanner.view.setPadding(0, top, 0, bottom);
        if (codes != null) codes.view.setPadding(0, top, 0, bottom);
    }

    private void appearance() {
        boolean night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        androidx.core.view.WindowInsetsControllerCompat icons = WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        icons.setAppearanceLightStatusBars(!night);
        icons.setAppearanceLightNavigationBars(!night);
        Platform.tell(Platform.IN_APPEARANCE, night ? "dark" : "light");
    }

    private boolean night;

    @Override public void onConfigurationChanged(Configuration now) {
        super.onConfigurationChanged(now);
        boolean dark = (now.uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        if (dark != night) {
            night = dark;
            getTheme().applyStyle(R.style.Theme_Drain, true);
            root.setBackgroundColor(getColor(R.color.bg));
            build();
            // In the new theme's colors.
            if (codes != null) {
                codes = new Codes(this, this::closeCodes, codes);
                root.addView(codes.view);
            }
            pad();
            root.requestApplyInsets();
            if (state != null) show(state);
        }
        appearance();
    }

    /** The screen's highest refresh rate at its size. */
    private void fastest() {
        Display display = getDisplay();
        if (display == null) return;
        Display.Mode now = display.getMode(), best = now;
        for (Display.Mode mode : display.getSupportedModes()) {
            if (mode.getPhysicalWidth() == now.getPhysicalWidth() && mode.getPhysicalHeight() == now.getPhysicalHeight()
                    && mode.getRefreshRate() > best.getRefreshRate()) best = mode;
        }
        WindowManager.LayoutParams window = getWindow().getAttributes();
        window.preferredDisplayModeId = best.getModeId();
        getWindow().setAttributes(window);
    }

    @Override protected void onStart() {
        super.onStart();
        if (scanner != null && !scanner.isOpen()) scan(false);
    }

    @Override protected void onResume() {
        super.onResume();
        resumed = true;
        Platform.front(true);
        night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        if (started) Platform.tell(Platform.IN_FOREGROUND, "");
        started = true;
        // Allowed in the system's settings meanwhile.
        if (scanner != null && !scanner.isOpen()) scan(false);
    }

    @Override protected void onPause() {
        super.onPause();
        resumed = false;
        Platform.front(false);
        // Not left for whoever picks the phone up, nor for the app switcher.
        closeCodes();
        Platform.tell(Platform.IN_BACKGROUND, "");
        Sync.leaving(this);
    }

    @Override protected void onStop() {
        super.onStop();
        if (scanner != null) scanner.stop();
    }

    @Override protected void onDestroy() {
        main.removeCallbacks(tick);
        getSystemService(android.net.ConnectivityManager.class).unregisterNetworkCallback(network);
        if (reader != null) reader.hide();
        Platform.detach(this);
        super.onDestroy();
    }

    // ---- what Blood asks ----

    void perform(int code, String data, JSONObject json) {
        switch (code) {
            case Platform.OUT_CHROME:
                if (json != null) show(json);
                break;
            case Platform.OUT_READER:
                if (json != null) reader.page(json);
                break;
            case Platform.OUT_READER_HIDE:
                reader.hide();
                break;
            case Platform.OUT_IMAGES: {
                if (json == null) break;
                JSONArray urls = json.optJSONArray("urls");
                String[] all = new String[urls == null ? 0 : urls.length()];
                for (int i = 0; i < all.length; i++) all[i] = urls.optString(i);
                if (all.length > 0) Images.fetch(json.optString("mail"), all);
                break;
            }
            case Platform.OUT_SHEET:
                if (json != null) Sheets.ask(this, json);
                break;
            case Platform.OUT_PROMPT:
                if (json != null) Sheets.form(this, json);
                break;
            case Platform.OUT_CLOSE_BROWSER:
                front();
                break;
            case Platform.OUT_HAPTIC:
                haptic(data);
                break;
            case Platform.OUT_CODES:
                if (json != null) codes(json);
                break;
            case Platform.OUT_CODES_DONE:
                closeCodes();
                break;
            case Platform.OUT_SCAN:
                scan(true);
                break;
            case Platform.OUT_SCAN_STATE:
                if (scanner != null && json != null) scanner.state(json);
                break;
            case Platform.OUT_SCAN_DONE:
                haptic("commit");
                closeScanner();
                break;
            case Platform.OUT_SCROLL_BY: {
                owed += Double.parseDouble(data) * getResources().getDisplayMetrics().density;
                int whole = (int) owed;
                owed -= whole;
                if (whole != 0) list.scrollBy(whole);
                break;
            }
            default:
                break;
        }
    }

    private void haptic(String kind) {
        int feel;
        if (kind.equals("row")) feel = android.os.Build.VERSION.SDK_INT >= 34
                ? HapticFeedbackConstants.SEGMENT_TICK : HapticFeedbackConstants.CLOCK_TICK;
        else if (kind.equals("edge")) feel = android.os.Build.VERSION.SDK_INT >= 34
                ? HapticFeedbackConstants.GESTURE_THRESHOLD_ACTIVATE : HapticFeedbackConstants.CONTEXT_CLICK;
        else if (kind.equals("pick")) feel = HapticFeedbackConstants.LONG_PRESS;
        else feel = HapticFeedbackConstants.CONFIRM;
        root.performHapticFeedback(feel);
    }

    /** Back over the browser, which closes its tab. */
    private void front() {
        startActivity(new Intent(this, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP));
    }

    // ---- the screens ----

    private void show(JSONObject next) {
        state = next;
        String screen = next.optString("screen"), stage = next.optString("stage");
        if (!screen.equals(leaving)) leaving = "";
        if (screen.equals("welcome") && stage.equals("signingin")) signingSeen = true;
        else if (signingSeen) {
            signingSeen = false;
            Platform.signingIn = 0;
            front();
        }
        list.show(next);
        boolean reading = screen.equals("reader") && leaving.isEmpty();
        boolean set = screen.equals("settings") && leaving.isEmpty();
        if (reading) reader.show(next.optJSONObject("reading"));
        if (set) settings.show(next.optJSONArray("groups"));
        overlay(reader.view, reading);
        overlay(settings.view, set);
        armed();
    }

    private void overlay(android.view.View over, boolean shown) {
        boolean is = over.getVisibility() == android.view.View.VISIBLE && over.getTag() == null;
        if (is == shown) return;
        over.animate().cancel();
        float slide = Kit.dp(this, 48);
        if (shown) {
            over.setTag(null);
            over.setScaleX(1);
            over.setScaleY(1);
            over.setVisibility(android.view.View.VISIBLE);
            over.setAlpha(0);
            over.setTranslationX(slide);
            over.animate().alpha(1).translationX(0).setDuration(220).withEndAction(null);
        } else {
            over.setTag("leaving");
            over.animate().alpha(0).translationX(over.getTranslationX() + slide).setDuration(160).withEndAction(() -> {
                over.setVisibility(android.view.View.GONE);
                over.setTag(null);
            });
        }
    }

    private android.view.View overlay() {
        if (codes != null) return codes.view;
        if (scanner != null) return scanner.view;
        for (android.view.View over : new android.view.View[] {reader.view, settings.view})
            if (over.getVisibility() == android.view.View.VISIBLE) return over;
        return null;
    }

    /** Back closes what is open; on the plain list it is the system's. */
    private void armed() {
        back.setEnabled(overlay() != null || state != null
                && (state.optBoolean("searching") || state.optInt("selected") > 0));
    }

    private void goBack() {
        if (codes != null) {
            closeCodes();
            return;
        }
        if (scanner != null) {
            closeScanner();
            return;
        }
        if (state == null) return;
        String screen = state.optString("screen");
        if (screen.equals("reader") || screen.equals("settings")) {
            leaving = screen;
            overlay(screen.equals("reader") ? reader.view : settings.view, false);
            Platform.act(screen.equals("reader") ? "close" : "help_close");
        } else if (state.optInt("selected") > 0) {
            Platform.act("clear");
        } else if (state.optBoolean("searching")) {
            Platform.act("search_close");
        }
    }

    // ---- this phone's codes ----

    private void codes(JSONObject code) {
        // Never over an app that is no longer in front.
        if (!resumed) {
            Platform.act("codes_close");
            return;
        }
        if (codes == null) {
            codes = new Codes(this, this::closeCodes);
            codes.view.setPadding(0, top, 0, bottom);
            root.addView(codes.view);
            codes.hold(getWindow(), !Testing.flag("unsecured"));
            armed();
        }
        codes.show(code);
    }

    private void closeCodes() {
        if (codes == null) return;
        codes.release(getWindow());
        root.removeView(codes.view);
        codes = null;
        armed();
        Platform.act("codes_close");
        Log.i(Platform.TAG, "codes down");
    }

    // ---- the scanner ----

    private void scan(boolean ask) {
        if (scanner == null) {
            scanner = new Scanner(this, this::closeScanner, () -> startActivity(new Intent(
                    android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", getPackageName(), null))));
            scanner.view.setPadding(0, top, 0, bottom);
            root.addView(scanner.view);
            // Its screen is black whatever the theme, so the status bar's icons are light.
            androidx.core.view.WindowInsetsControllerCompat icons = WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
            icons.setAppearanceLightStatusBars(false);
            icons.setAppearanceLightNavigationBars(false);
            setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
            armed();
        }
        if (Testing.scanDenied()) scanner.denied();
        else if (Testing.scanFeed(getFilesDir()) != null) {
            if (!scanner.isOpen()) scanner.feed(Testing.scanFeed(getFilesDir()));
        } else if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) scanner.camera();
        else if (ask) permission.launch(Manifest.permission.CAMERA);
        else scanner.denied();
    }

    private void closeScanner() {
        if (scanner == null) return;
        scanner.stop();
        root.removeView(scanner.view);
        scanner = null;
        appearance();
        setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
        armed();
        Log.i(Platform.TAG, "scanner closed");
    }
}
