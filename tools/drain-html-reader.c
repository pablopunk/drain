/* Render untrusted email HTML without creating a visible window.
 *   drain-html-reader MODE SCHEME BACKGROUND TEXT ACCENT MUTED < email.html
 * prints `drain-reader 2`, `link URL` and `rect X Y W H` lines, `image URL` for each remote image
 * it did without (and `trackers N`, `failed N`), `png`, and the base64 picture. See
 * drain-images.h for those, for `drain-html-reader images`, and for images given on stdin, and
 * drain-text.h for the `text` lines. */
#define _DEFAULT_SOURCE
#include "drain-images.h"
#include "drain-text.h"
#include <gtk/gtk.h>
#include <webkit/webkit.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

/* Where the links are, for drain to lay over the picture. Run by drain, never by the email, in a
 * script world of its own, so nothing in the email can stand in for what it calls. The same
 * script as drain-html-reader.m's. */
static const char *LINKS =
    "(function () {\n"
    "  var D = Document.prototype, E = Element.prototype;\n"
    "  var all = function (from, of, what) { return Array.prototype.slice.call(of.querySelectorAll.call(from, what)); };\n"
    "  var found = all(document, D, 'a[href]');\n"
    "  var out = 'drain-reader 2\\n', links = 0, rects = 0;\n"
    "  for (var i = 0; i < found.length && links < 200 && rects < 500; i++) {\n"
    "    var a = found[i];\n"
    "    if (!(a instanceof HTMLAnchorElement)) continue;\n"
    "    var url = a.href;\n"
    "    if (url.length > 2048 || !/^(https?:\\/\\/[^\\/?#@\\\\]+([\\/?#]|$)|mailto:.)/i.test(url) || /[^\\x21-\\x7e]/.test(url)) continue;\n"
    "    if (getComputedStyle(a).visibility !== 'visible') continue;\n"
    "    var boxes = [];\n"
    "    [a].concat(all(a, E, '*').slice(0, 50)).forEach(function (e) {\n"
    "      Array.prototype.forEach.call(E.getClientRects.call(e), function (r) {\n"
    "        var x = Math.max(0, Math.floor(r.left * drainScale)), y = Math.max(0, Math.floor(r.top * drainScale));\n"
    "        var right = Math.min(680, Math.ceil(r.right * drainScale)), bottom = Math.min(16000, Math.ceil(r.bottom * drainScale));\n"
    "        if (right - x < 3 || bottom - y < 3) return;\n"
    "        var covers = function (p, q) { return p[0] <= q[0] && p[1] <= q[1] && p[2] >= q[2] && p[3] >= q[3]; };\n"
    "        var box = [x, y, right, bottom];\n"
    "        if (boxes.some(function (o) { return covers(o, box); })) return;\n"
    "        boxes = boxes.filter(function (o) { return !covers(box, o); });\n"
    "        boxes.push(box);\n"
    "      });\n"
    "    });\n"
    "    boxes = boxes.slice(0, 500 - rects);\n"
    "    if (!boxes.length) continue;\n"
    "    links++;\n"
    "    rects += boxes.length;\n"
    "    out += 'link ' + url + '\\n';\n"
    "    boxes.forEach(function (b) { out += 'rect ' + b[0] + ' ' + b[1] + ' ' + (b[2] - b[0]) + ' ' + (b[3] - b[1]) + '\\n'; });\n"
    "  }\n"
    "  return out + 'png\\n';\n"
    "})()\n";
#define MAX_PIXELS 16000000
#define MAX_WIDTH 2048
#define MAX_HEIGHT 16384
/* How large the picture would be, before it is drawn. */
static const char *SIZE =
    "(function () {"
    "  var root = Object.getOwnPropertyDescriptor(Document.prototype, 'documentElement').get.call(document);"
    "  return root.scrollWidth + ' ' + root.scrollHeight;"
    "})()";
static const char *WORLD = "drain";
static char *header;
static char *supplied = "";
static char wanted[500000];
static GMainLoop *loop;
static int status = 1;
static gboolean initial = TRUE;
static gboolean timeout(gpointer data) { (void)data; g_main_loop_quit(loop); return G_SOURCE_REMOVE; }
static gboolean policy(WebKitWebView *view, WebKitPolicyDecision *decision, WebKitPolicyDecisionType type, gpointer data) {
    (void)view; (void)data;
    if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION && initial) { initial = FALSE; webkit_policy_decision_use(decision); }
    else webkit_policy_decision_ignore(decision);
    return TRUE;
}
/* On a sharp screen the picture is twice the size of the page, which for a long mail is more than
 * drain accepts: that one is brought back to the page's size. Takes `texture`. */
static GdkTexture *halved(GdkTexture *texture) {
    int width = gdk_texture_get_width(texture), height = gdk_texture_get_height(texture);
    int w = width / 2, h = height / 2;
    if (width > 2048 || height > 40000 || w < 1 || h < 1) { g_object_unref(texture); return NULL; }
    guchar *from = g_malloc((gsize)width * height * 4), *to = g_malloc((gsize)w * h * 4);
    gdk_texture_download(texture, from, (gsize)width * 4);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) for (int c = 0; c < 4; c++) {
        const guchar *p = from + ((gsize)y * 2 * width + x * 2) * 4 + c;
        to[((gsize)y * w + x) * 4 + c] = (guchar)((p[0] + p[4] + p[(gsize)width * 4] + p[(gsize)width * 4 + 4] + 2) / 4);
    }
    g_free(from); g_object_unref(texture);
    GBytes *bytes = g_bytes_new_take(to, (gsize)w * h * 4);
    texture = gdk_memory_texture_new(w, h, GDK_MEMORY_DEFAULT, bytes, (gsize)w * 4);
    g_bytes_unref(bytes);
    return texture;
}
static void snapshot_done(GObject *source, GAsyncResult *result, gpointer data) {
    (void)data; GError *error = NULL;
    GdkTexture *texture = webkit_web_view_get_snapshot_finish(WEBKIT_WEB_VIEW(source), result, &error);
    if (texture && (guint64)gdk_texture_get_width(texture) * gdk_texture_get_height(texture) > MAX_PIXELS) texture = halved(texture);
    if (texture && gdk_texture_get_width(texture) <= MAX_WIDTH && gdk_texture_get_height(texture) <= MAX_HEIGHT &&
        (guint64)gdk_texture_get_width(texture) * gdk_texture_get_height(texture) <= MAX_PIXELS) {
        GBytes *png = gdk_texture_save_to_png_bytes(texture);
        gsize len; const guchar *bytes = g_bytes_get_data(png, &len);
        gchar *encoded = g_base64_encode(bytes, len);
        /* drain's lines go between the links and the picture. */
        size_t links = strlen(header) >= 4 ? strlen(header) - 4 : 0;
        if (fwrite(header, 1, links, stdout) == links && fputs(wanted, stdout) >= 0 && fputs("png\n", stdout) >= 0 && fputs(encoded, stdout) >= 0 && fflush(stdout) == 0) status = 0;
        g_free(encoded); g_bytes_unref(png);
    }
    if (error) g_error_free(error);
    if (texture) g_object_unref(texture);
    g_main_loop_quit(loop);
}
/* WebKit crashes on a picture that is far too large, so one drain would refuse is never drawn. */
static void sized(GObject *source, GAsyncResult *result, gpointer data) {
    (void)data; GError *error = NULL;
    JSCValue *value = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(source), result, &error);
    char *size = value && jsc_value_is_string(value) ? jsc_value_to_string(value) : NULL;
    int width = 0, height = 0;
    gboolean fits = size && sscanf(size, "%d %d", &width, &height) == 2 && width > 0 && height > 0 &&
        width <= MAX_WIDTH && height <= MAX_HEIGHT && (guint64)width * height <= MAX_PIXELS;
    g_free(size);
    if (error) g_error_free(error);
    if (value) g_object_unref(value);
    if (!fits) { g_main_loop_quit(loop); return; }
    webkit_web_view_get_snapshot(WEBKIT_WEB_VIEW(source), WEBKIT_SNAPSHOT_REGION_FULL_DOCUMENT, WEBKIT_SNAPSHOT_OPTIONS_NONE, NULL, snapshot_done, NULL);
}
static void terminated(WebKitWebView *view, WebKitWebProcessTerminationReason reason, gpointer data) {
    (void)view; (void)reason; (void)data; g_main_loop_quit(loop);
}
static void links_done(GObject *source, GAsyncResult *result, gpointer data) {
    (void)data; GError *error = NULL;
    JSCValue *value = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(source), result, &error);
    if (value && jsc_value_is_string(value)) header = jsc_value_to_string(value);
    if (error) g_error_free(error);
    if (value) g_object_unref(value);
    if (!header || strlen(header) > DT_MAX_HEADER) { g_main_loop_quit(loop); return; }
    webkit_web_view_evaluate_javascript(WEBKIT_WEB_VIEW(source), SIZE, -1, WORLD, NULL, NULL, sized, NULL);
}
/* The images are in place (or gone), so the links can be measured. */
static void prepared(GObject *source, GAsyncResult *result, gpointer data) {
    (void)data; GError *error = NULL;
    JSCValue *value = webkit_web_view_call_async_javascript_function_finish(WEBKIT_WEB_VIEW(source), result, &error);
    if (!value || !jsc_value_is_string(value)) { g_main_loop_quit(loop); return; }
    char *found = jsc_value_to_string(value);
    di_report(found, wanted, sizeof wanted);
    g_free(found); g_object_unref(value);
    char *script = g_strconcat(DT_FIT, " + (", LINKS, ").slice(0, -4) + ", DT_TEXT, " + 'png\\n'", NULL);
    webkit_web_view_evaluate_javascript(WEBKIT_WEB_VIEW(source), script, -1, WORLD, NULL, NULL, links_done, NULL);
    g_free(script);
}
static void loaded(WebKitWebView *view, WebKitLoadEvent event, gpointer data) {
    (void)data;
    if (event != WEBKIT_LOAD_FINISHED) return;
    GVariantDict dict;
    g_variant_dict_init(&dict, NULL);
    g_variant_dict_insert(&dict, "lines", "s", supplied);
    webkit_web_view_call_async_javascript_function(view, DI_PREPARE, -1, g_variant_dict_end(&dict), WORLD, NULL, NULL, prepared, NULL);
}
int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "images") == 0) di_main();
    if (argc != 7) return 2;
    GdkRGBA palette[4];
    for (int i = 0; i < 4; i++) if (!gdk_rgba_parse(&palette[i], argv[i + 3])) return 2;
    GString *html = g_string_new(NULL); char buf[8192]; size_t n;
    while ((n = fread(buf, 1, sizeof buf, stdin))) { g_string_append_len(html, buf, n); if (html->len > 8388608 + DI_MAX_MAP) return 1; }
    /* The mail, then perhaps a NUL and the images for it. */
    const char *nul = memchr(html->str, 0, html->len);
    size_t mail = nul ? (size_t)(nul - html->str) : html->len, map = nul ? html->len - mail - 1 : 0;
    if (ferror(stdin) || mail > 8388608 || !g_utf8_validate(html->str, mail, NULL)) return 1;
    if (map) {
        if (memchr(nul + 1, 0, map) || !g_utf8_validate(nul + 1, map, NULL) || !di_valid_map(nul + 1, map)) return 1;
        supplied = html->str + mail + 1;
    }
    g_unsetenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS"); gtk_init();
    WebKitNetworkSession *session = webkit_network_session_new_ephemeral();
    /* Content rules don't cover everything (a `preconnect` link still opens a socket), so every
     * connection is also sent to a proxy that isn't there: port 9, discard. */
    WebKitNetworkProxySettings *nowhere = webkit_network_proxy_settings_new("http://127.0.0.1:9", NULL);
    webkit_network_session_set_proxy_settings(session, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, nowhere);
    webkit_network_proxy_settings_free(nowhere);
    WebKitSettings *settings = webkit_settings_new();
    /* The engine stays on for drain's own script; markup, the email's every `<script>`, handler
     * and `javascript:` address, stays off. */
    webkit_settings_set_enable_javascript(settings, TRUE);
    webkit_settings_set_enable_javascript_markup(settings, FALSE);
    g_object_set(settings, "enable-dns-prefetching", FALSE, NULL);
    webkit_settings_set_allow_file_access_from_file_urls(settings, FALSE);
    webkit_settings_set_allow_universal_access_from_file_urls(settings, FALSE);
    WebKitWebView *view = g_object_new(WEBKIT_TYPE_WEB_VIEW, "network-session", session, "settings", settings,
        "default-content-security-policy", "default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'; frame-src 'none'", NULL);
    g_object_unref(session); g_object_unref(settings);
    char *bg=gdk_rgba_to_string(&palette[0]), *fg=gdk_rgba_to_string(&palette[1]), *accent=gdk_rgba_to_string(&palette[2]), *border=gdk_rgba_to_string(&palette[3]);
    /* What the email puts outside the body is cut off with it: WebKit would paint a page of any size. */
    char *css = g_strdup_printf("html { min-width: 0 !important; min-height: 0 !important; max-height: 16000px !important; overflow: hidden !important; } body { position: relative !important; min-width: 0 !important; min-height: 0 !important; max-height: 16000px !important; overflow: clip !important; overflow-wrap:break-word; } img { max-width:100%% !important; height:auto; } %s", strcmp(argv[1], "original") == 0 ? "" : g_strdup_printf(":root {color-scheme:%s !important;background:%s !important;} body,body * {color:%s !important;background-color:transparent !important;background-image:none !important;border-color:%s !important;text-shadow:none !important;box-shadow:none !important;} body a,body a * {color:%s !important;}", argv[2],bg,fg,border,accent));
    WebKitUserStyleSheet *sheet=webkit_user_style_sheet_new(css,WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,WEBKIT_USER_STYLE_LEVEL_USER,NULL,NULL);
    webkit_user_content_manager_add_style_sheet(webkit_web_view_get_user_content_manager(view),sheet);
    webkit_user_style_sheet_unref(sheet); g_free(css); g_free(bg); g_free(fg); g_free(accent); g_free(border);
    gtk_widget_set_size_request(GTK_WIDGET(view), 680, 200);
    gtk_widget_allocate(GTK_WIDGET(view), 680, 200, -1, NULL);
    g_signal_connect(view,"decide-policy",G_CALLBACK(policy),NULL);
    g_signal_connect(view,"load-changed",G_CALLBACK(loaded),NULL);
    g_signal_connect(view,"web-process-terminated",G_CALLBACK(terminated),NULL);
    loop=g_main_loop_new(NULL,FALSE); g_timeout_add_seconds(15,timeout,NULL);
    /* Should WebKit keep even the loop from running. */
    alarm(20);
    webkit_web_view_load_html(view,html->str,NULL); g_main_loop_run(loop);
    g_free(header); g_main_loop_unref(loop); g_string_free(html,TRUE); return status;
}
