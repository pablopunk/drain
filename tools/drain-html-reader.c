/* Render untrusted email HTML without creating a visible window. */
#include <gtk/gtk.h>
#include <webkit/webkit.h>
#include <stdio.h>
#include <string.h>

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
static void snapshot_done(GObject *source, GAsyncResult *result, gpointer data) {
    (void)data; GError *error = NULL;
    GdkTexture *texture = webkit_web_view_get_snapshot_finish(WEBKIT_WEB_VIEW(source), result, &error);
    if (texture && gdk_texture_get_width(texture) <= 2048 && gdk_texture_get_height(texture) <= 16384 &&
        (guint64)gdk_texture_get_width(texture) * gdk_texture_get_height(texture) <= 16000000) {
        GBytes *png = gdk_texture_save_to_png_bytes(texture);
        gsize len; const guchar *bytes = g_bytes_get_data(png, &len);
        gchar *encoded = g_base64_encode(bytes, len);
        if (fputs(encoded, stdout) >= 0 && fflush(stdout) == 0) status = 0;
        g_free(encoded); g_bytes_unref(png);
    }
    if (error) g_error_free(error);
    if (texture) g_object_unref(texture);
    g_main_loop_quit(loop);
}
static void loaded(WebKitWebView *view, WebKitLoadEvent event, gpointer data) {
    (void)data;
    if (event == WEBKIT_LOAD_FINISHED) webkit_web_view_get_snapshot(view, WEBKIT_SNAPSHOT_REGION_FULL_DOCUMENT, WEBKIT_SNAPSHOT_OPTIONS_NONE, NULL, snapshot_done, NULL);
}
int main(int argc, char **argv) {
    if (argc != 7) return 2;
    GdkRGBA palette[4];
    for (int i = 0; i < 4; i++) if (!gdk_rgba_parse(&palette[i], argv[i + 3])) return 2;
    GString *html = g_string_new(NULL); char buf[8192]; size_t n;
    while ((n = fread(buf, 1, sizeof buf, stdin))) { g_string_append_len(html, buf, n); if (html->len > 8388608) return 1; }
    if (ferror(stdin) || memchr(html->str, 0, html->len) || !g_utf8_validate(html->str, html->len, NULL)) return 1;
    g_unsetenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS"); gtk_init();
    WebKitNetworkSession *session = webkit_network_session_new_ephemeral();
    /* Content rules don't cover everything (a `preconnect` link still opens a socket), so every
     * connection is also sent to a proxy that isn't there: port 9, discard. */
    WebKitNetworkProxySettings *nowhere = webkit_network_proxy_settings_new("http://127.0.0.1:9", NULL);
    webkit_network_session_set_proxy_settings(session, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, nowhere);
    webkit_network_proxy_settings_free(nowhere);
    WebKitSettings *settings = webkit_settings_new();
    webkit_settings_set_enable_javascript(settings, FALSE);
    webkit_settings_set_enable_javascript_markup(settings, FALSE);
    g_object_set(settings, "enable-dns-prefetching", FALSE, NULL);
    webkit_settings_set_allow_file_access_from_file_urls(settings, FALSE);
    webkit_settings_set_allow_universal_access_from_file_urls(settings, FALSE);
    WebKitWebView *view = g_object_new(WEBKIT_TYPE_WEB_VIEW, "network-session", session, "settings", settings,
        "default-content-security-policy", "default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'; frame-src 'none'", NULL);
    g_object_unref(session); g_object_unref(settings);
    char *bg=gdk_rgba_to_string(&palette[0]), *fg=gdk_rgba_to_string(&palette[1]), *accent=gdk_rgba_to_string(&palette[2]), *border=gdk_rgba_to_string(&palette[3]);
    char *css = g_strdup_printf("html { max-height: 7000px !important; overflow: hidden !important; } body { overflow-wrap:anywhere; } img { max-width:100%% !important; height:auto; } %s", strcmp(argv[1], "original") == 0 ? "" : g_strdup_printf(":root {color-scheme:%s !important;background:%s !important;} body,body * {color:%s !important;background-color:transparent !important;background-image:none !important;border-color:%s !important;text-shadow:none !important;box-shadow:none !important;} body a,body a * {color:%s !important;}", argv[2],bg,fg,border,accent));
    WebKitUserStyleSheet *sheet=webkit_user_style_sheet_new(css,WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,WEBKIT_USER_STYLE_LEVEL_USER,NULL,NULL);
    webkit_user_content_manager_add_style_sheet(webkit_web_view_get_user_content_manager(view),sheet);
    webkit_user_style_sheet_unref(sheet); g_free(css); g_free(bg); g_free(fg); g_free(accent); g_free(border);
    gtk_widget_set_size_request(GTK_WIDGET(view), 680, 200);
    gtk_widget_allocate(GTK_WIDGET(view), 680, 200, -1, NULL);
    g_signal_connect(view,"decide-policy",G_CALLBACK(policy),NULL);
    g_signal_connect(view,"load-changed",G_CALLBACK(loaded),NULL);
    loop=g_main_loop_new(NULL,FALSE); g_timeout_add_seconds(15,timeout,NULL);
    webkit_web_view_load_html(view,html->str,NULL); g_main_loop_run(loop);
    g_main_loop_unref(loop); g_string_free(html,TRUE); return status;
}
