/* Standalone, untrusted email HTML viewer. Input is UTF-8 HTML on stdin. */
#include <gtk/gtk.h>
#include <webkit/webkit.h>
#include <stdio.h>

static gboolean
key_pressed(GtkEventControllerKey *controller, guint keyval, guint keycode,
            GdkModifierType state, gpointer window)
{
    (void)controller; (void)keycode; (void)state;
    if (keyval != GDK_KEY_Escape) return FALSE;
    gtk_window_destroy(GTK_WINDOW(window));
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
    if (argc > 2) {
        fprintf(stderr, "usage: drain-html-reader [title]\n");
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
    gboolean initial = TRUE;
    g_signal_connect(view, "decide-policy", G_CALLBACK(policy_decision), &initial);

    GtkWindow *window = GTK_WINDOW(gtk_window_new());
    gtk_window_set_title(window, argc == 2 ? argv[1] : "HTML message");
    gtk_window_set_default_size(window, 900, 700);
    gtk_window_set_child(window, GTK_WIDGET(view));
    GtkEventController *keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(key_pressed), window);
    gtk_widget_add_controller(GTK_WIDGET(window), keys);
    GMainLoop *loop = g_main_loop_new(NULL, FALSE);
    g_signal_connect_swapped(window, "destroy", G_CALLBACK(g_main_loop_quit), loop);
    webkit_web_view_load_html(view, html->str, NULL);
    g_string_free(html, TRUE);
    gtk_window_present(window);
    g_main_loop_run(loop);
    g_main_loop_unref(loop);
    return 0;
}
