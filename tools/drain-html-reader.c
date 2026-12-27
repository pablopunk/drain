/* Standalone, untrusted email HTML viewer. Input is UTF-8 HTML on stdin. */
#include <gtk/gtk.h>
#include <webkit/webkit.h>
#include <stdio.h>

typedef struct {
    GtkWindow *window;
    GtkToggleButton *toggle;
    WebKitUserContentManager *content;
    WebKitUserStyleSheet *sheet;
    WebKitWebView *view;
    const char *html;
    gboolean initial;
} Reader;

static void
toggle_theme(GtkToggleButton *button, gpointer data)
{
    Reader *reader = data;
    if (gtk_toggle_button_get_active(button))
        webkit_user_content_manager_add_style_sheet(reader->content, reader->sheet);
    else
        webkit_user_content_manager_remove_style_sheet(reader->content, reader->sheet);
    reader->initial = TRUE;
    webkit_web_view_load_html(reader->view, reader->html, NULL);
}

static gboolean
key_pressed(GtkEventControllerKey *controller, guint keyval, guint keycode,
            GdkModifierType state, gpointer data)
{
    (void)controller; (void)keycode;
    Reader *reader = data;
    if ((state & GDK_CONTROL_MASK) && keyval == GDK_KEY_t) {
        gtk_toggle_button_set_active(reader->toggle,
            !gtk_toggle_button_get_active(reader->toggle));
        return TRUE;
    }
    if (keyval != GDK_KEY_Escape) return FALSE;
    gtk_window_destroy(reader->window);
    return TRUE;
}

static gboolean
policy_decision(WebKitWebView *view, WebKitPolicyDecision *decision,
                WebKitPolicyDecisionType type, gpointer data)
{
    (void)view;
    gboolean *initial = data;
    if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION && *initial) {
        *initial = FALSE;
        webkit_policy_decision_use(decision);
    } else {
        webkit_policy_decision_ignore(decision);
    }
    return TRUE;
}

int
main(int argc, char **argv)
{
    if (argc > 2 && argc != 7) {
        fprintf(stderr, "usage: drain-html-reader [title [light|dark background text accent border]]\n");
        return 2;
    }
    GdkRGBA palette[4];
    const char *scheme = argc == 7 && strcmp(argv[2], "light") == 0 ? "light" : "dark";
    const char *defaults[] = {"#121212", "#bebebe", "#ffd60a", "#555555"};
    for (int i = 0; i < 4; i++) {
        if (!gdk_rgba_parse(&palette[i], argc == 7 ? argv[i + 3] : defaults[i]))
            return 2;
    }
    GString *html = g_string_new(NULL);
    char buffer[8192];
    size_t n;
    while ((n = fread(buffer, 1, sizeof buffer, stdin)) != 0)
        g_string_append_len(html, buffer, n);
    if (ferror(stdin) || memchr(html->str, '\0', html->len) ||
        !g_utf8_validate(html->str, html->len, NULL)) {
        fprintf(stderr, "drain-html-reader: stdin must be valid UTF-8 HTML\n");
        g_string_free(html, TRUE);
        return 1;
    }

    /* Do not inherit WebKit’s development-only sandbox bypass. */
    g_unsetenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS");
    gtk_init();
    WebKitNetworkSession *session = webkit_network_session_new_ephemeral();
    WebKitSettings *settings = webkit_settings_new();
    webkit_settings_set_enable_javascript(settings, FALSE);
    webkit_settings_set_enable_javascript_markup(settings, FALSE);
    g_object_set(settings, "enable-dns-prefetching", FALSE, NULL);
    webkit_settings_set_allow_file_access_from_file_urls(settings, FALSE);
    webkit_settings_set_allow_universal_access_from_file_urls(settings, FALSE);
    WebKitWebView *view = g_object_new(WEBKIT_TYPE_WEB_VIEW,
        "network-session", session,
        "settings", settings,
        "default-content-security-policy",
        "default-src 'none'; style-src 'unsafe-inline'; img-src data:; "
        "base-uri 'none'; form-action 'none'; frame-src 'none'",
        NULL);
    g_object_unref(session);
    g_object_unref(settings);

    GtkWindow *window = GTK_WINDOW(gtk_window_new());
    gtk_window_set_title(window, argc >= 2 ? argv[1] : "HTML message");
    gtk_window_set_default_size(window, 900, 700);
    GtkWidget *header = gtk_header_bar_new();
    GtkWidget *toggle = gtk_toggle_button_new_with_label("Match Drain theme");
    gtk_widget_set_tooltip_text(toggle, "Toggle original email colors (Ctrl+T)");
    gtk_header_bar_pack_end(GTK_HEADER_BAR(header), toggle);
    gtk_window_set_titlebar(window, header);
    gtk_window_set_child(window, GTK_WIDGET(view));

    char *bg = gdk_rgba_to_string(&palette[0]);
    char *fg = gdk_rgba_to_string(&palette[1]);
    char *accent = gdk_rgba_to_string(&palette[2]);
    char *border = gdk_rgba_to_string(&palette[3]);
    char *css = g_strdup_printf(
        ":root { color-scheme:%s !important; background:%s !important; }"
        "body { overflow-wrap:anywhere; }"
        "body, body * { color:%s !important; background-color:transparent !important;"
        " background-image:none !important; border-color:%s !important;"
        " text-shadow:none !important; box-shadow:none !important; }"
        "body a, body a * { color:%s !important; text-decoration-color:currentColor !important; }"
        "img { max-width:100%% !important; height:auto; }",
        scheme, bg, fg, border, accent);
    Reader reader = {window, GTK_TOGGLE_BUTTON(toggle),
        webkit_web_view_get_user_content_manager(view),
        webkit_user_style_sheet_new(css, WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
            WEBKIT_USER_STYLE_LEVEL_USER, NULL, NULL), view, html->str, FALSE};
    g_signal_connect(view, "decide-policy", G_CALLBACK(policy_decision), &reader.initial);
    g_free(css);
    g_free(bg); g_free(fg); g_free(accent); g_free(border);
    g_signal_connect(toggle, "toggled", G_CALLBACK(toggle_theme), &reader);
    gtk_toggle_button_set_active(reader.toggle, TRUE);
    GtkEventController *keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(key_pressed), &reader);
    gtk_widget_add_controller(GTK_WIDGET(window), keys);
    GMainLoop *loop = g_main_loop_new(NULL, FALSE);
    g_signal_connect_swapped(window, "destroy", G_CALLBACK(g_main_loop_quit), loop);
    gtk_window_present(window);
    g_main_loop_run(loop);
    g_main_loop_unref(loop);
    webkit_user_style_sheet_unref(reader.sheet);
    g_string_free(html, TRUE);
    return 0;
}
