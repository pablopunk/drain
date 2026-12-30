package com.pablopunk.drain;

import android.content.Context;
import android.view.Gravity;
import android.view.View;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import com.google.android.material.R;
import com.google.android.material.appbar.MaterialToolbar;
import com.google.android.material.materialswitch.MaterialSwitch;
import org.json.JSONArray;
import org.json.JSONObject;

/** The settings, as Material lists them: titled groups, two-line rows and switches. */
final class Settings {
    final LinearLayout view;
    final ScrollView scroll;
    private final Context context;
    private final LinearLayout lines;
    private String shown = "";
    /** The categories' rows being dragged, and what came meanwhile. */
    private Reorder order;
    private JSONArray later;

    Settings(Context context, Runnable back) {
        this.context = context;
        view = Kit.column(context);
        view.setBackgroundColor(Kit.color(context, R.attr.colorSurface));
        view.setClickable(true);
        MaterialToolbar toolbar = new MaterialToolbar(context);
        toolbar.setNavigationIcon(com.pablopunk.drain.R.drawable.ic_back);
        toolbar.setNavigationContentDescription("Back");
        toolbar.setNavigationOnClickListener(v -> back.run());
        toolbar.setTitle("Settings");
        view.addView(toolbar, Kit.row(Kit.MATCH, Kit.dp(context, 64)));
        lines = Kit.column(context);
        scroll = new ScrollView(context);
        scroll.setClipToPadding(false);
        scroll.addView(lines);
        view.addView(scroll, new LinearLayout.LayoutParams(Kit.MATCH, 0, 1));
    }

    void show(JSONArray groups) {
        if (order != null && order.holding()) {
            later = groups;
            return;
        }
        String now = groups.toString();
        if (now.equals(shown)) return;
        shown = now;
        lines.removeAllViews();
        for (int g = 0; g < groups.length(); g++) {
            JSONObject group = groups.optJSONObject(g);
            TextView title = Kit.text(context, R.style.TextAppearance_Material3_TitleSmall, R.attr.colorPrimary);
            title.setText(group.optString("title"));
            title.setPadding(Kit.dp(context, 16), Kit.dp(context, 20), Kit.dp(context, 16), Kit.dp(context, 4));
            lines.addView(title);
            JSONArray all = group.optJSONArray("lines");
            int first = -1, movable = 0;
            for (int i = 0; all != null && i < all.length(); i++) {
                if (all.optJSONObject(i).optString("kind").equals("move") && movable++ == 0) first = lines.getChildCount();
                lines.addView(line(all.optJSONObject(i)));
            }
            if (movable > 0) movable(first, movable);
            String note = group.optString("note");
            if (!note.isEmpty()) {
                TextView foot = Kit.text(context, R.style.TextAppearance_Material3_BodySmall, R.attr.colorError);
                foot.setText(note);
                foot.setPadding(Kit.dp(context, 16), Kit.dp(context, 4), Kit.dp(context, 16), Kit.dp(context, 4));
                lines.addView(foot);
            }
        }
    }

    /** Lets the `count` rows from `first`, which are categories, be put in another order. */
    private void movable(int first, int count) {
        order = new Reorder(lines, scroll, true, first, count, (from, to) -> {
            View row = lines.getChildAt(first + from);
            lines.removeViewAt(first + from);
            lines.addView(row, first + to);
            later = null;
            Platform.act("move_category", from + "\n" + to);
        }, () -> {}, () -> {
            JSONArray waiting = later;
            later = null;
            if (waiting != null) show(waiting);
        });
        for (int i = 0; i < count; i++) {
            LinearLayout row = (LinearLayout) lines.getChildAt(first + i);
            order.attach(row, row.getChildAt(row.getChildCount() - 1));
        }
    }

    private View line(JSONObject line) {
        String kind = line.optString("kind"), act = line.optString("act"), detail = line.optString("detail");
        boolean toggles = kind.equals("on") || kind.equals("off");
        LinearLayout row = new LinearLayout(context);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(Kit.dp(context, detail.isEmpty() ? 56 : 72));
        row.setPadding(Kit.dp(context, 16), Kit.dp(context, 8), Kit.dp(context, 16), Kit.dp(context, 8));
        row.setBackgroundResource(Kit.selectable(context));
        LinearLayout words = Kit.column(context);
        TextView label = Kit.text(context, R.style.TextAppearance_Material3_BodyLarge,
                kind.equals("add") ? R.attr.colorPrimary : R.attr.colorOnSurface);
        label.setText(line.optString("label"));
        words.addView(label);
        if (!detail.isEmpty()) {
            TextView under = Kit.text(context, R.style.TextAppearance_Material3_BodyMedium, R.attr.colorOnSurfaceVariant);
            under.setText(detail);
            under.setMaxLines(2);
            words.addView(under);
        }
        row.addView(words, new LinearLayout.LayoutParams(0, Kit.WRAP, 1));
        if (toggles) {
            MaterialSwitch toggle = new MaterialSwitch(context);
            toggle.setChecked(kind.equals("on"));
            toggle.setContentDescription(line.optString("label"));
            toggle.setOnCheckedChangeListener((b, on) -> Platform.act(act));
            row.addView(toggle);
            row.setOnClickListener(v -> toggle.toggle());
        } else {
            row.setOnClickListener(v -> Platform.act(act));
        }
        if (kind.equals("move")) {
            ImageView handle = new ImageView(context);
            handle.setImageResource(com.pablopunk.drain.R.drawable.ic_drag);
            handle.setScaleType(ImageView.ScaleType.CENTER);
            row.addView(handle, Kit.dp(context, 48), Kit.dp(context, 48));
        }
        return row;
    }
}
