package com.pablopunk.drain;

import android.content.Context;
import android.os.SystemClock;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.Menu;
import android.view.MenuItem;
import android.view.View;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.coordinatorlayout.widget.CoordinatorLayout;
import androidx.swiperefreshlayout.widget.SwipeRefreshLayout;
import com.google.android.material.R;
import com.google.android.material.appbar.AppBarLayout;
import com.google.android.material.appbar.MaterialToolbar;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.chip.Chip;
import com.google.android.material.progressindicator.CircularProgressIndicator;
import com.google.android.material.snackbar.Snackbar;
import com.google.android.material.tabs.TabLayout;
import java.util.List;
import java.util.ArrayList;
import android.view.ViewGroup;
import java.util.HashMap;
import java.util.Map;
import org.bloodlang.ui.BloodView;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * The list and what is around it: a compact top bar, the tabs, the rows, the selection's bar and
 * the undo snackbar; and the screen signed out. The scroller and Blood's surface are made once.
 */
final class ListScreen {
    private static final float ROW_DP = 74;
    private final MainActivity context;
    private final FrameLayout root;
    private final BloodView blood;
    private final Scroller scroller;
    private final Rows rows;
    private final SwipeRefreshLayout pull;
    CoordinatorLayout view;

    private AppBarLayout appbar;
    private MaterialToolbar toolbar;
    private TabLayout tabs;
    private Chip news;
    private EditText query;
    private LinearLayout bar, welcome;
    private TextView said;
    private MaterialButton signIn, scan, cancel, forget, again;
    private CircularProgressIndicator waiting;
    private Snackbar snackbar;
    private String snacked = "";

    private JSONObject state;
    private String mode = "", key, reported = "";
    private final Map<String, Integer> places = new HashMap<>();
    private int inset, content;
    private boolean choosing;
    private Reorder order;
    private long pulled;
    private Runnable back;

    ListScreen(MainActivity context, FrameLayout root, BloodView blood) {
        this.context = context;
        this.root = root;
        this.blood = blood;
        rows = new Rows(context, blood, Kit.color(context, R.attr.colorOnSurface));
        scroller = new Scroller(context);
        scroller.addView(rows, new FrameLayout.LayoutParams(Kit.MATCH, Kit.WRAP));
        scroller.moved = () -> {
            rows.scrolled(scroller.getScrollY());
            if (appbar != null) appbar.setLifted(scroller.getScrollY() > 0);
            report();
        };
        scroller.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> scroller.post(this::size));
        // Pull to refresh stays out of a swipe too, however far up or down it goes.
        pull = new SwipeRefreshLayout(context) {
            @Override public boolean onInterceptTouchEvent(android.view.MotionEvent e) {
                return !scroller.sideways(e) && super.onInterceptTouchEvent(e);
            }
        };
        pull.addView(scroller);
        pull.setOnRefreshListener(() -> {
            pulled = SystemClock.uptimeMillis();
            Platform.act("refresh");
            endPull();
        });
    }

    void build(Runnable back) {
        this.back = back;
        mode = "";
        reported = "";
        snacked = "";
        snackbar = null;
        query = null;
        if (pull.getParent() != null) ((android.view.ViewGroup) pull.getParent()).removeView(pull);
        rows.ink(Kit.color(context, R.attr.colorOnSurface));
        pull.setColorSchemeColors(Kit.color(context, R.attr.colorPrimary));
        pull.setProgressBackgroundColorSchemeColor(Kit.color(context, R.attr.colorSurfaceContainerHigh));
        view = new CoordinatorLayout(context);

        LinearLayout column = Kit.column(context);
        appbar = new AppBarLayout(context);
        appbar.setLiftable(true);
        // The rows aren't a child the bar can watch: they say when they have moved.
        appbar.setLiftOnScroll(false);
        toolbar = new MaterialToolbar(context);
        toolbar.setNavigationOnClickListener(v -> {
            if (state == null) return;
            if (state.optInt("selected") > 0 || state.optBoolean("searching")) back.run();
            else Platform.act("settings");
        });
        appbar.addView(toolbar, new AppBarLayout.LayoutParams(Kit.MATCH, Kit.dp(context, 64)));
        tabs = new TabLayout(context);
        tabs.setBackgroundColor(0);
        tabs.setTabIndicatorFullWidth(false);
        tabs.setVisibility(View.GONE);
        tabs.addOnTabSelectedListener(new TabLayout.OnTabSelectedListener() {
            @Override public void onTabSelected(TabLayout.Tab tab) {
                if (!choosing) Platform.act("tab", String.valueOf(tab.getPosition()));
            }
            @Override public void onTabUnselected(TabLayout.Tab tab) {}
            @Override public void onTabReselected(TabLayout.Tab tab) {}
        });
        tabs.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            if (r - l != or - ol) tabs.post(this::fit);
        });
        appbar.addView(tabs, new AppBarLayout.LayoutParams(Kit.MATCH, Kit.WRAP));
        column.addView(appbar, Kit.row(Kit.MATCH, Kit.WRAP));

        news = new Chip(context);
        news.setOnClickListener(v -> Platform.act("news"));
        news.setVisibility(View.GONE);
        LinearLayout.LayoutParams chip = Kit.row(Kit.WRAP, Kit.WRAP);
        chip.gravity = Gravity.CENTER_HORIZONTAL;
        column.addView(news, chip);
        column.addView(pull, new LinearLayout.LayoutParams(Kit.MATCH, 0, 1));
        view.addView(column, over(Kit.MATCH, Gravity.TOP));

        MaterialButton more = Kit.icon(context, com.pablopunk.drain.R.drawable.ic_more, "more", () ->
                Sheets.menu(context, "", new String[] {"Select same sender", "Select all", "Clear selection"},
                        i -> Platform.act(i == 0 ? "sender" : i == 1 ? "all" : "clear")));
        bar = Kit.bar(context,
                Kit.icon(context, com.pablopunk.drain.R.drawable.ic_archive, "archive", () -> Platform.act("archive")),
                Kit.icon(context, com.pablopunk.drain.R.drawable.ic_read, "read", () -> Platform.act("read")),
                Kit.icon(context, com.pablopunk.drain.R.drawable.ic_later, "later", () -> Platform.act("later")),
                more);
        bar.setVisibility(View.GONE);
        view.addView(bar, over(Kit.WRAP, Gravity.BOTTOM));
        welcome();
    }

    private static CoordinatorLayout.LayoutParams over(int height, int gravity) {
        CoordinatorLayout.LayoutParams params = new CoordinatorLayout.LayoutParams(Kit.MATCH, height);
        params.gravity = gravity;
        return params;
    }

    void insets(int top, int bottom) {
        inset = bottom;
        appbar.setPadding(0, top, 0, 0);
        bar.setPadding(0, 0, 0, bottom);
        welcome.setPadding(Kit.dp(context, 32), top, Kit.dp(context, 32), bottom);
        pull.post(this::size);
    }

    // ---- signed out ----

    private void welcome() {
        welcome = Kit.column(context);
        welcome.setGravity(Gravity.CENTER);
        welcome.setBackgroundColor(Kit.color(context, R.attr.colorSurface));
        welcome.setClickable(true);
        TextView name = Kit.text(context, R.style.TextAppearance_Material3_DisplaySmall, R.attr.colorPrimary);
        name.setText("drain");
        name.setTypeface(name.getTypeface(), android.graphics.Typeface.BOLD);
        name.setGravity(Gravity.CENTER);
        said = Kit.text(context, R.style.TextAppearance_Material3_BodyMedium, R.attr.colorOnSurfaceVariant);
        said.setGravity(Gravity.CENTER);
        said.setPadding(0, Kit.dp(context, 8), 0, Kit.dp(context, 24));
        waiting = new CircularProgressIndicator(context);
        waiting.setIndeterminate(true);
        signIn = new MaterialButton(context);
        signIn.setText("Sign in with Google");
        signIn.setOnClickListener(v -> Platform.act("signin_google"));
        scan = new MaterialButton(context, null, R.attr.materialButtonOutlinedStyle);
        scan.setText("Scan from another device");
        scan.setOnClickListener(v -> Platform.act("scan"));
        cancel = new MaterialButton(context, null, R.attr.materialButtonOutlinedStyle);
        cancel.setText("Cancel");
        cancel.setOnClickListener(v -> Platform.act("cancel_signin"));
        forget = new MaterialButton(context, null, R.attr.materialButtonOutlinedStyle);
        forget.setText("Remove");
        forget.setOnClickListener(v -> Platform.act("forget"));
        again = new MaterialButton(context);
        again.setText("Try again");
        again.setOnClickListener(v -> Platform.act("retry"));
        welcome.addView(name, Kit.row(Kit.MATCH, Kit.WRAP));
        welcome.addView(said, Kit.row(Kit.MATCH, Kit.WRAP));
        welcome.addView(waiting, Kit.row(Kit.WRAP, Kit.WRAP));
        for (MaterialButton button : new MaterialButton[] {signIn, scan, cancel, forget, again}) {
            LinearLayout.LayoutParams wide = Kit.row(Kit.dp(context, 260), Kit.dp(context, 56));
            wide.topMargin = Kit.dp(context, 8);
            welcome.addView(button, wide);
        }
        welcome.setVisibility(View.GONE);
        view.addView(welcome, over(Kit.MATCH, Gravity.TOP));
    }

    // ---- what Blood says ----

    void show(JSONObject next) {
        state = next;
        String screen = next.optString("screen"), stage = next.optString("stage");
        boolean out = screen.equals("welcome");
        welcome.setVisibility(out ? View.VISIBLE : View.GONE);
        if (out) {
            String words = next.optString("said");
            said.setText(words);
            said.setVisibility(words.isEmpty() ? View.INVISIBLE : View.VISIBLE);
            boolean refused = stage.equals("refused"), can = refused || stage.equals("signin");
            signIn.setText(refused ? "Sign in again" : "Sign in with Google");
            signIn.setVisibility(can ? View.VISIBLE : View.GONE);
            forget.setVisibility(refused ? View.VISIBLE : View.GONE);
            again.setVisibility(stage.equals("failed") ? View.VISIBLE : View.GONE);
            scan.setVisibility(can && next.optBoolean("scan") ? View.VISIBLE : View.GONE);
            cancel.setVisibility(stage.equals("signingin") ? View.VISIBLE : View.GONE);
            waiting.setVisibility(stage.equals("wait") ? View.VISIBLE : View.GONE);
            toast("", false);
            return;
        }
        bars(next);
        tabs(next);
        String line = next.optString("news");
        news.setText(line);
        news.setVisibility(line.isEmpty() ? View.GONE : View.VISIBLE);
        place(next);
        toast(screen.equals("list") ? next.optString("toast") : "", next.optBoolean("undo"));
    }

    private void bars(JSONObject next) {
        int picked = next.optInt("selected");
        boolean searching = next.optBoolean("searching");
        String now = picked > 0 ? searching ? "picked-search" : "picked" : searching ? "search" : "plain";
        toolbar.setTitle(picked > 0 ? picked + " selected" : null);
        if (!now.equals(mode)) {
            mode = now;
            Menu menu = toolbar.getMenu();
            menu.clear();
            if (query != null && !now.equals("search")) {
                hideKeyboard();
                toolbar.removeView(query);
                query = null;
            }
            if (picked > 0) {
                navigation(com.pablopunk.drain.R.drawable.ic_close, "Clear selection");
                item(menu, com.pablopunk.drain.R.drawable.ic_all, "Select all", () -> Platform.act("all"));
                if (!searching) item(menu, com.pablopunk.drain.R.drawable.ic_sender, "Select same sender", () -> Platform.act("sender"));
            } else if (searching) {
                navigation(com.pablopunk.drain.R.drawable.ic_back, "Close search");
                item(menu, com.pablopunk.drain.R.drawable.ic_close, "Clear search", () -> {
                    if (query != null) query.setText("");
                });
                search(next.optString("query"));
            } else {
                navigation(com.pablopunk.drain.R.drawable.ic_settings, "Settings");
                item(menu, com.pablopunk.drain.R.drawable.ic_search, "Search", () -> Platform.act("search_open"));
            }
        }
        boolean shown = bar.getVisibility() == View.VISIBLE;
        if (shown != picked > 0) {
            bar.setVisibility(picked > 0 ? View.VISIBLE : View.GONE);
            if (picked > 0) {
                bar.setTranslationY(Kit.dp(context, 72));
                bar.animate().translationY(0).setDuration(180);
            }
        }
    }

    private void navigation(int icon, String name) {
        toolbar.setNavigationIcon(icon);
        toolbar.setNavigationContentDescription(name);
    }

    private void item(Menu menu, int icon, String name, Runnable used) {
        MenuItem item = menu.add(name);
        item.setIcon(icon);
        item.setShowAsAction(MenuItem.SHOW_AS_ACTION_ALWAYS);
        item.setOnMenuItemClickListener(i -> {
            used.run();
            return true;
        });
    }

    private void search(String text) {
        if (query != null) return;
        query = new EditText(context);
        query.setBackground(null);
        query.setHint("search mail");
        query.setContentDescription("search mail");
        query.setSingleLine(true);
        query.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        query.setImeOptions(EditorInfo.IME_ACTION_SEARCH | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        query.setTextAppearance(R.style.TextAppearance_Material3_BodyLarge);
        query.setText(text);
        query.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            @Override public void onTextChanged(CharSequence s, int start, int before, int count) {}
            @Override public void afterTextChanged(Editable s) { Platform.act("search_input", s.toString()); }
        });
        EditText field = query;
        query.setOnEditorActionListener((v, action, event) -> {
            hideKeyboard();
            // Before the focus goes: with nothing else to take it, it comes back and opens the search again.
            Platform.act("search_submit", field.getText().toString());
            field.clearFocus();
            return true;
        });
        // Tapped again after a search, it takes what is typed.
        query.setOnFocusChangeListener((v, has) -> {
            if (has) Platform.act("search_open");
        });
        toolbar.addView(query, new MaterialToolbar.LayoutParams(Kit.MATCH, Kit.WRAP));
        query.requestFocus();
        query.post(() -> context.getSystemService(InputMethodManager.class).showSoftInput(field, 0));
    }

    private void hideKeyboard() {
        context.getSystemService(InputMethodManager.class).hideSoftInputFromWindow(root.getWindowToken(), 0);
    }

    // ---- the tabs ----

    private void tabs(JSONObject next) {
        // Once the held tab is down, the next state dresses them again.
        if (order != null && order.holding()) return;
        JSONArray names = next.optJSONArray("tabs");
        int count = names == null || next.optInt("selected") > 0 || next.optBoolean("searching") ? 0 : names.length();
        choosing = true;
        boolean changed = count != tabs.getTabCount();
        if (changed) {
            tabs.removeAllTabs();
            for (int i = 0; i < count; i++) tabs.addTab(tabs.newTab(), false);
        }
        for (int i = 0; i < count; i++) {
            TabLayout.Tab tab = tabs.getTabAt(i);
            String name = names.optString(i);
            if (!name.contentEquals(tab.getText() == null ? "" : tab.getText())) {
                tab.setText(name);
                changed = true;
            }
        }
        int chosen = next.optInt("tab");
        if (count > 0 && chosen < count && tabs.getSelectedTabPosition() != chosen) {
            tabs.selectTab(tabs.getTabAt(chosen));
            changed = true;
        }
        choosing = false;
        tabs.setVisibility(count > 0 ? View.VISIBLE : View.GONE);
        if (changed) tabs.post(this::fit);
        movable(count);
    }

    /** The categories' tabs can be held and carried; All and Later, the first two, stay. */
    private void movable(int count) {
        order = null;
        for (int i = 0; i < count; i++) Reorder.detach(tabs.getTabAt(i).view);
        if (count < 3) return;
        order = new Reorder((ViewGroup) tabs.getChildAt(0), tabs, false, 2, count - 2, this::moveTab,
                () -> {
                    // The line under the open tab wouldn't go along with it.
                    tabs.setSelectedTabIndicatorColor(0x00ffffff);
                },
                () -> {
                    tabs.setSelectedTabIndicatorColor(Kit.color(context, R.attr.colorPrimary));
                    if (state != null) tabs(state);
                });
        for (int i = 2; i < count; i++) order.attach(tabs.getTabAt(i).view, null);
    }

    /** Shows the order at once, so nothing jumps, and tells Blood, which has the last word. */
    private void moveTab(int from, int to) {
        List<CharSequence> names = new ArrayList<>();
        for (int i = 0; i < tabs.getTabCount(); i++) names.add(tabs.getTabAt(i).getText());
        int chosen = tabs.getSelectedTabPosition();
        names.add(to + 2, names.remove(from + 2));
        if (chosen == from + 2) chosen = to + 2;
        else if (from + 2 < chosen && chosen <= to + 2) chosen--;
        else if (to + 2 <= chosen && chosen < from + 2) chosen++;
        choosing = true;
        for (int i = 0; i < names.size(); i++) tabs.getTabAt(i).setText(names.get(i));
        tabs.selectTab(tabs.getTabAt(chosen));
        choosing = false;
        try {
            if (state != null) state.put("tabs", new JSONArray(names)).put("tab", chosen);
        } catch (org.json.JSONException e) {
            throw new IllegalStateException(e);
        }
        Platform.act("move_category", from + "\n" + to);
    }

    /**
     * The tabs share the width while each still has its room; with more, each keeps its own and
     * the bar scrolls sideways, to the open one.
     */
    private void fit() {
        int count = tabs.getTabCount(), width = tabs.getWidth();
        if (count == 0 || width == 0) return;
        int least = Kit.dp(context, 90), most = least;
        android.graphics.Paint paint = Kit.text(context, R.style.TextAppearance_Material3_TitleSmall, R.attr.colorOnSurface).getPaint();
        for (int i = 0; i < count; i++) {
            CharSequence name = tabs.getTabAt(i).getText();
            if (name != null) most = Math.max(most, (int) Math.ceil(paint.measureText(name.toString())) + Kit.dp(context, 32));
        }
        boolean fits = (long) most * count <= width;
        for (int i = 0; i < count; i++) tabs.getTabAt(i).view.setMinimumWidth(fits ? 0 : least);
        tabs.setTabMode(fits ? TabLayout.MODE_FIXED : TabLayout.MODE_SCROLLABLE);
        tabs.setTabGravity(TabLayout.GRAVITY_FILL);
        tabs.post(() -> tabs.setScrollPosition(Math.max(tabs.getSelectedTabPosition(), 0), 0, false));
    }

    // ---- where the rows are ----

    /** What covers the bottom of the rows. */
    private int covered() {
        return inset + (state != null && state.optInt("selected") > 0 ? Kit.dp(context, 72) : 0);
    }

    private float scale() {
        return Math.min(1.35f, Math.max(0.9f, context.getResources().getConfiguration().fontScale));
    }

    private void size() {
        float density = context.getResources().getDisplayMetrics().density, rowPx = ROW_DP * scale() * density;
        int tall = (int) Math.ceil(content * density);
        rows.size(scroller.getHeight(), tall + covered(), rowPx, (int) (tall / rowPx + 0.5f));
        rows.scrolled(scroller.getScrollY());
        report();
    }

    private void report() {
        if (scroller.getHeight() == 0) return;
        float density = context.getResources().getDisplayMetrics().density;
        String at = Math.round(-scroller.getScrollY() * 100 / density) + " 0 "
                + Math.round((scroller.getHeight() - covered()) * 100 / density) + " " + Math.round(scale() * 100);
        if (at.equals(reported)) return;
        reported = at;
        Platform.tell(Platform.IN_SCROLL, at);
    }

    private void place(JSONObject next) {
        String now = next.optString("key");
        content = next.optInt("content");
        if (key != null && !key.equals(now)) {
            places.put(key, scroller.getScrollY());
            // A search starts at its first result, also one made before.
            int to = places.containsKey(now) && !now.startsWith("search:") ? places.get(now) : 0;
            key = now;
            size();
            scroller.post(() -> scroller.scrollTo(0, to));
            return;
        }
        key = now;
        size();
    }

    void scrollBy(int px) {
        scroller.scrollBy(0, px);
    }

    // ---- refresh and undo ----

    /** The spinner stays a moment, and as long as a sync is under way. */
    private void endPull() {
        if (!pull.isRefreshing()) return;
        if (SystemClock.uptimeMillis() - pulled >= 800 && !state.optBoolean("syncing")) {
            pull.setRefreshing(false);
            return;
        }
        pull.postDelayed(this::endPull, 200);
    }

    private void toast(String text, boolean undo) {
        String now = text.isEmpty() ? "" : text + "|" + undo;
        if (!now.isEmpty() && now.equals(snacked) && snackbar != null && snackbar.isShownOrQueued()) return;
        if (now.equals(snacked)) return;
        snacked = now;
        if (now.isEmpty()) {
            if (snackbar != null) snackbar.dismiss();
            snackbar = null;
            return;
        }
        // Blood says how long it stays.
        snackbar = Snackbar.make(view, text, Snackbar.LENGTH_INDEFINITE);
        if (undo) snackbar.setAction("Undo", v -> Platform.act("undo"));
        if (bar.getVisibility() == View.VISIBLE) snackbar.setAnchorView(bar);
        snackbar.show();
    }
}
