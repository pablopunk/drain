package com.pablopunk.drain;

import android.annotation.SuppressLint;
import android.content.Context;
import android.content.res.ColorStateList;
import android.os.Build;
import android.view.GestureDetector;
import android.view.MotionEvent;
import android.view.View;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.google.android.material.R;
import com.google.android.material.appbar.MaterialToolbar;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;
import java.io.ByteArrayInputStream;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONObject;
import org.json.JSONTokener;

/** The open mail: what it is about above, the web view below, what to do with it at the bottom. */
final class Reader {
    final LinearLayout view;
    final LinearLayout bar;
    private final Context context;
    private final MaterialToolbar toolbar;
    private final TextView subject, from, details, line;
    private final MaterialButton images, read;
    private final LinearLayout files;
    private final FrameLayout body;
    private WebView web;
    private int generation;
    private String shown = "";

    Reader(Context context, Runnable back) {
        this.context = context;
        view = Kit.column(context);
        view.setBackgroundColor(Kit.color(context, R.attr.colorSurface));
        view.setClickable(true);
        toolbar = new MaterialToolbar(context);
        toolbar.setNavigationIcon(com.pablopunk.drain.R.drawable.ic_back);
        toolbar.setNavigationContentDescription("Back");
        toolbar.setNavigationOnClickListener(v -> back.run());
        toolbar.setTitleTextAppearance(context, R.style.TextAppearance_Material3_TitleMedium);
        view.addView(toolbar, Kit.row(Kit.MATCH, Kit.dp(context, 64)));

        LinearLayout head = Kit.column(context);
        head.setPadding(Kit.dp(context, 16), 0, Kit.dp(context, 16), Kit.dp(context, 8));
        subject = Kit.text(context, R.style.TextAppearance_Material3_TitleLarge, R.attr.colorOnSurface);
        subject.setMaxLines(3);
        from = Kit.text(context, R.style.TextAppearance_Material3_BodyMedium, R.attr.colorOnSurfaceVariant);
        from.setMinHeight(Kit.dp(context, 32));
        from.setGravity(android.view.Gravity.CENTER_VERTICAL);
        from.setBackgroundResource(Kit.selectable(context));
        from.setOnClickListener(v -> Platform.act("details"));
        details = Kit.text(context, R.style.TextAppearance_Material3_BodySmall, R.attr.colorOnSurfaceVariant);
        images = new MaterialButton(context, null, R.attr.borderlessButtonStyle);
        images.setOnClickListener(v -> Platform.act("images"));
        images.setPadding(0, 0, 0, 0);
        // In a line that slides, so that the mail keeps the screen, sideways too.
        files = new LinearLayout(context);
        android.widget.HorizontalScrollView strip = new android.widget.HorizontalScrollView(context);
        strip.setHorizontalScrollBarEnabled(false);
        strip.addView(files);
        for (View part : new View[] {subject, from, details}) head.addView(part, Kit.row(Kit.MATCH, Kit.WRAP));
        head.addView(images, Kit.row(Kit.WRAP, Kit.WRAP));
        head.addView(strip, Kit.row(Kit.MATCH, Kit.WRAP));
        view.addView(head);
        view.addView(Kit.divider(context));

        body = new FrameLayout(context);
        line = Kit.text(context, R.style.TextAppearance_Material3_BodyLarge, R.attr.colorOnSurfaceVariant);
        line.setPadding(Kit.dp(context, 16), Kit.dp(context, 16), Kit.dp(context, 16), 0);
        body.addView(line);
        view.addView(body, new LinearLayout.LayoutParams(Kit.MATCH, 0, 1));

        read = Kit.icon(context, com.pablopunk.drain.R.drawable.ic_read, "read", () -> Platform.act("read"));
        bar = Kit.bar(context,
                Kit.icon(context, com.pablopunk.drain.R.drawable.ic_archive, "archive", () -> Platform.act("archive")),
                Kit.icon(context, com.pablopunk.drain.R.drawable.ic_later, "later", () -> Platform.act("later")),
                read,
                Kit.icon(context, com.pablopunk.drain.R.drawable.ic_next, "next", () -> Platform.act("next")));
        view.addView(bar, Kit.row(Kit.MATCH, Kit.WRAP));
    }

    void show(JSONObject mail) {
        String now = mail.toString();
        if (now.equals(shown)) return;
        shown = now;
        toolbar.setTitle(mail.optString("place"));
        subject.setText(mail.optString("subject"));
        from.setText(mail.optString("from") + " · " + mail.optString("when"));
        JSONArray more = mail.optJSONArray("details");
        StringBuilder all = new StringBuilder();
        for (int i = 0; more != null && i < more.length(); i++) all.append(i > 0 ? "\n" : "").append(more.optString(i));
        details.setText(all);
        details.setVisibility(all.length() > 0 ? View.VISIBLE : View.GONE);
        String note = mail.optString("images");
        images.setText(note);
        images.setVisibility(note.isEmpty() ? View.GONE : View.VISIBLE);
        line.setText(mail.optString("line"));
        files.removeAllViews();
        JSONArray names = mail.optJSONArray("files");
        for (int i = 0; names != null && i < names.length(); i++) {
            MaterialButton chip = new MaterialButton(context, null, R.attr.materialButtonOutlinedStyle);
            chip.setText(names.optString(i));
            chip.setIconResource(com.pablopunk.drain.R.drawable.ic_attach);
            chip.setSingleLine(true);
            chip.setEllipsize(android.text.TextUtils.TruncateAt.MIDDLE);
            String at = String.valueOf(i);
            chip.setOnClickListener(v -> Platform.act("attachment", at));
            LinearLayout.LayoutParams next = Kit.row(Kit.WRAP, Kit.WRAP);
            next.setMarginEnd(Kit.dp(context, 8));
            files.addView(chip, next);
        }
        boolean unread = mail.optBoolean("unread");
        read.setIconResource(unread ? com.pablopunk.drain.R.drawable.ic_read : com.pablopunk.drain.R.drawable.ic_unread);
        read.setContentDescription(unread ? "read" : "unread");
        read.setTooltipText(unread ? "read" : "unread");
    }

    void hide() {
        generation++;
        if (web == null) return;
        body.removeView(web);
        web.destroy();
        web = null;
    }

    // ---- the page ----

    private static final Pattern RGB = Pattern.compile("rgb\\(\\d{1,3},\\d{1,3},\\d{1,3}\\)");

    /** `rgb(r,g,b)`, the only form drain passes, so nothing else reaches the CSS. */
    private static String color(String text) {
        return RGB.matcher(text).matches() ? text : "rgb(128,128,128)";
    }

    /**
     * The mail behind a policy and drain's style, both ahead of anything it says, as the desktop's
     * reader does it. The policy allows no script of the mail's: only drain's own, run from outside.
     */
    private static String document(JSONObject page) {
        StringBuilder css = new StringBuilder(
                "html{-webkit-text-size-adjust:100%}body{margin:0;padding:12px 16px;overflow-wrap:break-word;font:16px sans-serif}"
                + "img{max-width:100% !important;height:auto}");
        css.append(":root{color-scheme:").append(page.optString("scheme").equals("light") ? "light" : "dark").append(" !important}");
        if (page.optString("mode").equals("theme")) {
            css.append(String.format(
                    ":root{background:%s !important}"
                    + "body,body *{color:%s !important;background-color:transparent !important;background-image:none !important;"
                    + "border-color:%s !important;text-shadow:none !important;box-shadow:none !important}"
                    + "body a,body a *{color:%s !important}",
                    color(page.optString("background")), color(page.optString("text")),
                    color(page.optString("muted")), color(page.optString("accent"))));
        } else {
            // As sent, which is on white.
            css.append(":root{color-scheme:light !important;background:#fff !important}");
        }
        String mail = page.optString("html").replaceAll("(?i)<link", "<nolink");
        return "<!DOCTYPE html><meta charset=\"utf-8\">"
                + "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; "
                + "img-src data:; base-uri 'none'; form-action 'none'; frame-src 'none'\">"
                + "<meta http-equiv=\"x-dns-prefetch-control\" content=\"off\">"
                + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
                + "<style>@layer drain{" + css + "}</style>" + mail;
    }

    @SuppressLint({"SetJavaScriptEnabled", "ClickableViewAccessibility"})
    void page(JSONObject page) {
        hide();
        int mine = generation;
        String mail = page.optString("mail"), supplied = page.optString("supplied");
        boolean theme = page.optString("mode").equals("theme");
        web = new WebView(context);
        WebSettings s = web.getSettings();
        // For drain's script; the document's policy keeps the mail's from running.
        s.setJavaScriptEnabled(true);
        s.setBlockNetworkLoads(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setGeolocationEnabled(false);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(true);
        s.setBuiltInZoomControls(true);
        s.setDisplayZoomControls(false);
        s.setSafeBrowsingEnabled(false);
        if (Build.VERSION.SDK_INT >= 33) s.setAlgorithmicDarkeningAllowed(false);
        web.setBackgroundColor(0);
        web.setVisibility(View.INVISIBLE);
        web.setContentDescription("reader");
        web.setWebViewClient(new WebViewClient() {
            // A link is asked about, never followed.
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest request) {
                String scheme = request.getUrl().getScheme() == null ? "" : request.getUrl().getScheme().toLowerCase(java.util.Locale.ROOT);
                if (request.hasGesture() && (scheme.equals("https") || scheme.equals("http") || scheme.equals("mailto"))) {
                    String url = request.getUrl().toString();
                    new MaterialAlertDialogBuilder(context).setMessage(url)
                            .setPositiveButton("Open link", (d, w) -> Platform.open(url))
                            .setNegativeButton("Cancel", null).show();
                }
                return true;
            }

            @Override public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest request) {
                if ("data".equals(request.getUrl().getScheme())) return null;
                return new WebResourceResponse("text/plain", "utf-8", new ByteArrayInputStream(new byte[0]));
            }

            @Override public void onPageFinished(WebView v, String url) {
                if (mine != generation) return;
                prepare(v, mine, mail, supplied, theme);
            }

            @Override public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail detail) {
                if (v == web) hide();
                return true;
            }
        });
        // A flick across the mail: left is the next one, right archives it. The system's back keeps
        // the screen's edges.
        GestureDetector flick = new GestureDetector(context, new GestureDetector.SimpleOnGestureListener() {
            @Override public boolean onFling(MotionEvent one, MotionEvent two, float vx, float vy) {
                if (one == null || Math.abs(vx) < 2 * Math.abs(vy) || Math.abs(two.getX() - one.getX()) < Kit.dp(context, 96)) return false;
                if (web != null && web.canScrollHorizontally(vx > 0 ? -1 : 1)) return false;
                Platform.tell(Platform.IN_READER_SWIPE, vx < 0 ? "next" : "archive");
                return true;
            }
        });
        web.setOnTouchListener((v, e) -> {
            flick.onTouchEvent(e);
            return false;
        });
        body.addView(web, new FrameLayout.LayoutParams(Kit.MATCH, Kit.MATCH));
        web.loadDataWithBaseURL(null, document(page), "text/html", "utf-8", null);
    }

    private void prepare(WebView v, int mine, String mail, String supplied, boolean theme) {
        v.evaluateJavascript("window.drainFound = null; (async function (lines) {" + Images.prepareScript() + "})("
                + JSONObject.quote(supplied) + ").then(function (f) { window.drainFound = f; }, function () {});",
                ignored -> wait(v, mine, mail, theme, 0));
    }

    private void wait(WebView v, int mine, String mail, boolean theme, int tries) {
        if (mine != generation) return;
        v.evaluateJavascript("window.drainFound", value -> {
            if (mine != generation) return;
            Object found;
            try {
                found = new JSONTokener(value).nextValue();
            } catch (org.json.JSONException e) {
                return;
            }
            if (!(found instanceof String)) {
                if (tries < 120) v.postDelayed(() -> wait(v, mine, mail, theme, tries + 1), 50);
                return;
            }
            Platform.tell(Platform.IN_REPORT, mail + "\n" + Images.report((String) found));
            fit(v, theme);
            v.setVisibility(View.VISIBLE);
        });
    }

    /** Zooms out a mail laid out wider than the screen, and drops the colors the theme must beat. */
    private static void fit(WebView v, boolean theme) {
        v.evaluateJavascript("(function () {"
                + "if (" + theme + ") document.querySelectorAll('[style]').forEach(function (e) {"
                + "['color','background-color','background-image','border-top-color','border-right-color',"
                + "'border-bottom-color','border-left-color','text-shadow','box-shadow'].forEach(function (p) {"
                + "if (e.style.getPropertyPriority(p) === 'important') e.style.removeProperty(p); }); });"
                + "var wide = document.documentElement.scrollWidth;"
                + "if (wide > window.innerWidth + 2) document.querySelector('meta[name=viewport]').setAttribute('content', 'width=' + Math.min(wide, 1400));"
                + "})()", null);
    }
}
