package com.pablopunk.drain;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.drawable.BitmapDrawable;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.google.android.material.R;
import com.google.android.material.button.MaterialButton;
import org.json.JSONObject;

/**
 * This phone's codes, for another device to scan, one at a time as Blood says. What is shown is the
 * sign-ins: nothing here is kept or logged, and no screenshot or app switcher picture has it.
 */
final class Codes {
    private static final int QUIET = 4;

    final LinearLayout view;
    private final Context context;
    private final ImageView picture;
    private final TextView count;
    private float brightness;
    private JSONObject shown;

    Codes(Context context, Runnable cancel) {
        this.context = context;
        view = Kit.column(context);
        view.setBackgroundColor(Kit.color(context, R.attr.colorSurface));
        view.setClickable(true);
        view.setGravity(Gravity.CENTER_HORIZONTAL);

        TextView title = line(R.style.TextAppearance_Material3_TitleLarge, R.attr.colorOnSurface);
        title.setText("Connect another device");
        TextView how = line(R.style.TextAppearance_Material3_BodyLarge, R.attr.colorOnSurface);
        how.setText("On your other device: drain, Scan from another device");
        count = line(R.style.TextAppearance_Material3_BodyMedium, R.attr.colorOnSurfaceVariant);

        // As large as fits, a whole number of pixels to a module.
        picture = new ImageView(context) {
            @Override protected void onMeasure(int width, int height) {
                BitmapDrawable drawn = (BitmapDrawable) getDrawable();
                int room = Math.min(MeasureSpec.getSize(width), MeasureSpec.getSize(height));
                int modules = drawn == null ? 1 : drawn.getBitmap().getWidth();
                int side = room / modules * modules;
                setMeasuredDimension(side, side);
            }
        };
        picture.setScaleType(ImageView.ScaleType.FIT_XY);
        picture.setContentDescription("code");
        FrameLayout room = new FrameLayout(context);
        room.addView(picture, new FrameLayout.LayoutParams(Kit.MATCH, Kit.MATCH, Gravity.CENTER));

        MaterialButton close = new MaterialButton(context, null, R.attr.materialButtonOutlinedStyle);
        close.setText("Cancel");
        close.setOnClickListener(v -> cancel.run());

        view.addView(title, Kit.row(Kit.MATCH, Kit.WRAP));
        LinearLayout.LayoutParams fill = new LinearLayout.LayoutParams(Kit.MATCH, 0, 1);
        fill.setMargins(Kit.dp(context, 8), 0, Kit.dp(context, 8), 0);
        view.addView(room, fill);
        view.addView(how, Kit.row(Kit.MATCH, Kit.WRAP));
        view.addView(count, Kit.row(Kit.MATCH, Kit.WRAP));
        LinearLayout.LayoutParams below = Kit.row(Kit.dp(context, 200), Kit.dp(context, 56));
        below.setMargins(0, Kit.dp(context, 8), 0, Kit.dp(context, 16));
        view.addView(close, below);
    }

    private TextView line(int style, int color) {
        TextView text = Kit.text(context, style, color);
        text.setGravity(Gravity.CENTER);
        text.setPadding(Kit.dp(context, 24), Kit.dp(context, 8), Kit.dp(context, 24), Kit.dp(context, 4));
        return text;
    }

    /** Takes `old`'s place, already holding the window. */
    Codes(Context context, Runnable cancel, Codes old) {
        this(context, cancel);
        brightness = old.brightness;
        if (old.shown != null) show(old.shown);
    }

    /** Black on white in either theme, with the quiet margin a scanner needs. */
    void show(JSONObject code) {
        shown = code;
        int side = code.optInt("side"), modules = side + 2 * QUIET;
        String dark = code.optString("dark");
        if (side <= 0 || dark.length() != side * side) return;
        int[] pixels = new int[modules * modules];
        java.util.Arrays.fill(pixels, Color.WHITE);
        for (int i = 0; i < side * side; i++)
            if (dark.charAt(i) == '1') pixels[(i / side + QUIET) * modules + i % side + QUIET] = Color.BLACK;
        BitmapDrawable drawn = new BitmapDrawable(context.getResources(),
                Bitmap.createBitmap(pixels, modules, modules, Bitmap.Config.ARGB_8888));
        // Modules stay squares.
        drawn.setFilterBitmap(false);
        drawn.setAntiAlias(false);
        picture.setImageDrawable(drawn);
        picture.requestLayout();
        count.setText("code " + (code.optInt("at") + 1) + " of " + code.optInt("total"));
    }

    /** Awake, at full brightness and, with `secure`, kept out of screenshots while up. */
    void hold(Window window, boolean secure) {
        WindowManager.LayoutParams params = window.getAttributes();
        brightness = params.screenBrightness;
        params.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_FULL;
        window.setAttributes(params);
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        if (secure) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE);
    }

    void release(Window window) {
        picture.setImageDrawable(null);
        shown = null;
        WindowManager.LayoutParams params = window.getAttributes();
        params.screenBrightness = brightness;
        window.setAttributes(params);
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON | WindowManager.LayoutParams.FLAG_SECURE);
    }
}
