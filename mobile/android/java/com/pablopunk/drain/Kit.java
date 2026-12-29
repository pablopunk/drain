package com.pablopunk.drain;

import android.content.Context;
import android.content.res.ColorStateList;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.color.MaterialColors;

/** The small things the screens are made of. */
final class Kit {
    static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT, WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;

    static int dp(Context c, float value) {
        return Math.round(value * c.getResources().getDisplayMetrics().density);
    }

    static int color(Context c, int attribute) {
        return MaterialColors.getColor(c, attribute, 0);
    }

    static TextView text(Context c, int appearance, int colorAttribute) {
        TextView out = new TextView(c);
        out.setTextAppearance(appearance);
        out.setTextColor(color(c, colorAttribute));
        return out;
    }

    static LinearLayout column(Context c) {
        LinearLayout out = new LinearLayout(c);
        out.setOrientation(LinearLayout.VERTICAL);
        return out;
    }

    static LinearLayout.LayoutParams row(int width, int height) {
        return new LinearLayout.LayoutParams(width, height);
    }

    static FrameLayout.LayoutParams at(int width, int height, int gravity) {
        return new FrameLayout.LayoutParams(width, height, gravity);
    }

    /** A button that is only an icon, named for a screen reader. */
    static MaterialButton icon(Context c, int drawable, String name, Runnable used) {
        MaterialButton out = new MaterialButton(c, null, com.google.android.material.R.attr.materialIconButtonStyle);
        out.setIconResource(drawable);
        out.setIconTint(ColorStateList.valueOf(color(c, com.google.android.material.R.attr.colorOnSurface)));
        out.setIconSize(dp(c, 24));
        out.setContentDescription(name);
        out.setTooltipText(name);
        out.setOnClickListener(v -> used.run());
        return out;
    }

    /** A bar along the bottom with its buttons evenly spaced. */
    static LinearLayout bar(Context c, View... buttons) {
        LinearLayout out = new LinearLayout(c);
        out.setBackgroundColor(color(c, com.google.android.material.R.attr.colorSurfaceContainer));
        out.setGravity(Gravity.CENTER_VERTICAL);
        out.setClickable(true);
        for (View button : buttons) {
            FrameLayout slot = new FrameLayout(c);
            slot.addView(button, at(dp(c, 64), dp(c, 56), Gravity.CENTER));
            out.addView(slot, new LinearLayout.LayoutParams(0, dp(c, 72), 1));
        }
        return out;
    }

    static View divider(Context c) {
        View out = new View(c);
        out.setBackgroundColor(color(c, com.google.android.material.R.attr.colorOutlineVariant));
        out.setLayoutParams(row(MATCH, Math.max(1, dp(c, 0.5f))));
        return out;
    }

    static int selectable(Context c) {
        TypedValue out = new TypedValue();
        c.getTheme().resolveAttribute(android.R.attr.selectableItemBackground, out, true);
        return out.resourceId;
    }
}
