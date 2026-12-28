#include "hb-form-editor.h"

/* GtkTextView's overlay children otherwise receive their minimum width;
 * wrapping labels would shrink to a single glyph. Keep the native scrollable
 * text view and allocate only the display-only hint to the text content width. */
typedef struct { GtkTextView parent_instance; } HbFormTextView;
typedef GtkTextViewClass HbFormTextViewClass;
G_DEFINE_TYPE(HbFormTextView, hb_form_text_view, GTK_TYPE_TEXT_VIEW)

static void form_text_allocate(GtkWidget *widget, int width, int height, int baseline)
{
    GTK_WIDGET_CLASS(hb_form_text_view_parent_class)->size_allocate(widget, width, height, baseline);
    GtkWidget *label = g_object_get_data(G_OBJECT(widget), "form-placeholder");
    if (!label || !gtk_widget_get_visible(label)) return;
    int available = MAX(1, width - 24), natural;
    gtk_widget_measure(label, GTK_ORIENTATION_VERTICAL, available, NULL, &natural, NULL, NULL);
    gtk_widget_allocate(label, available, natural, -1,
        gsk_transform_translate(NULL, &GRAPHENE_POINT_INIT(12, 9)));
}
static void hb_form_text_view_class_init(HbFormTextViewClass *klass)
{
    GTK_WIDGET_CLASS(klass)->size_allocate = form_text_allocate;
}
static void hb_form_text_view_init(HbFormTextView *editor) { (void)editor; }

static void update_metrics(GtkWidget *editor, GtkScrolledWindow *surface)
{
    unsigned rows = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(surface), "editor-rows"));
    int height = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(surface), "editor-height"));
    PangoLayout *layout = gtk_widget_create_pango_layout(editor, "Ag");
    int line_height;
    pango_layout_get_pixel_size(layout, NULL, &line_height);
    pango_layout_set_text(layout, " ", 1);
    PangoRectangle logical;
    pango_layout_get_extents(layout, NULL, &logical);
    /* Pango repeats the final interval beyond the last specified tab stop.
     * Keep fractional advances instead of rounding each space to a pixel. */
    int step = MAX(1, logical.width * 8);
    PangoTabArray *tabs = pango_tab_array_new(2, FALSE);
    pango_tab_array_set_tab(tabs, 0, PANGO_TAB_LEFT, step);
    pango_tab_array_set_tab(tabs, 1, PANGO_TAB_LEFT, step * 2);
    gtk_text_view_set_tabs(GTK_TEXT_VIEW(editor), tabs);
    pango_tab_array_free(tabs);
    g_object_unref(layout);

    int content_height = rows ? (int)rows * line_height + 18 : MAX(1, height - 2);
    gtk_scrolled_window_set_max_content_height(surface, -1);
    gtk_scrolled_window_set_min_content_height(surface, content_height);
    gtk_scrolled_window_set_max_content_height(surface, content_height);
}

static void scale_changed(GtkWidget *editor, GParamSpec *pspec, GtkScrolledWindow *surface)
{
    (void)pspec;
    update_metrics(editor, surface);
}

GtkWidget *hb_form_editor_new(unsigned rows, int height, GtkWidget **editor_out)
{
    GtkWidget *surface = gtk_scrolled_window_new();
    GtkWidget *editor = g_object_new(hb_form_text_view_get_type(), NULL);
    gtk_widget_add_css_class(surface, "hb-form-editor");
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(editor), GTK_WRAP_WORD_CHAR);
    gtk_text_view_set_left_margin(GTK_TEXT_VIEW(editor), 12);
    gtk_text_view_set_right_margin(GTK_TEXT_VIEW(editor), 12);
    gtk_text_view_set_top_margin(GTK_TEXT_VIEW(editor), 9);
    gtk_text_view_set_bottom_margin(GTK_TEXT_VIEW(editor), 9);
    gtk_text_buffer_set_enable_undo(gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor)), TRUE);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(surface), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_propagate_natural_height(GTK_SCROLLED_WINDOW(surface), FALSE);
    gtk_widget_set_vexpand(surface, FALSE);
    /* Local Chromium: a textarea leaves 3px below its inline baseline in the
     * 14px Ubuntu/Cantarell parent line box. This is outside the field border. */
    gtk_widget_set_margin_bottom(surface, 3);
    g_object_set_data(G_OBJECT(surface), "editor-rows", GUINT_TO_POINTER(rows));
    g_object_set_data(G_OBJECT(surface), "editor-height", GINT_TO_POINTER(height));
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(surface), editor);
    /* Measure after CSS and the display's font stack have reached the editor. */
    g_signal_connect_object(editor, "map", G_CALLBACK(update_metrics), surface, 0);
    g_signal_connect_object(editor, "notify::scale-factor", G_CALLBACK(scale_changed), surface, 0);
    /* Supply a requisition before AdwDialog computes its initial height. */
    update_metrics(editor, GTK_SCROLLED_WINDOW(surface));
    if (editor_out) *editor_out = editor;
    return surface;
}

static void placeholder_sync(GtkTextBuffer *buffer, GtkTextView *editor)
{
    GtkWidget *label = g_object_get_data(G_OBJECT(editor), "form-placeholder");
    gboolean composing = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(editor), "form-preedit"));
    gtk_widget_set_visible(label, !composing && gtk_text_buffer_get_char_count(buffer) == 0);
}
static void placeholder_preedit(GtkTextView *editor, const char *text, gpointer unused)
{
    (void)unused;
    g_object_set_data(G_OBJECT(editor), "form-preedit", GINT_TO_POINTER(text && *text));
    placeholder_sync(gtk_text_view_get_buffer(editor), editor);
}
void hb_form_editor_set_placeholder(GtkWidget *editor, const char *text)
{
    g_return_if_fail(G_TYPE_CHECK_INSTANCE_TYPE(editor, hb_form_text_view_get_type()));
    GtkWidget *label = g_object_get_data(G_OBJECT(editor), "form-placeholder");
    if (!label) {
        label = gtk_label_new(NULL);
        gtk_widget_add_css_class(label, "hb-form-placeholder");
        gtk_label_set_xalign(GTK_LABEL(label), 0);
        gtk_label_set_wrap(GTK_LABEL(label), TRUE);
        gtk_label_set_wrap_mode(GTK_LABEL(label), PANGO_WRAP_WORD_CHAR);
        gtk_widget_set_can_target(label, FALSE);
        gtk_widget_set_focusable(label, FALSE);
        gtk_accessible_update_state(GTK_ACCESSIBLE(label), GTK_ACCESSIBLE_STATE_HIDDEN, TRUE, -1);
        gtk_text_view_add_overlay(GTK_TEXT_VIEW(editor), label, 12, 9);
        g_object_set_data(G_OBJECT(editor), "form-placeholder", label);
        g_signal_connect_object(gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor)), "changed",
            G_CALLBACK(placeholder_sync), editor, 0);
        g_signal_connect(editor, "preedit-changed", G_CALLBACK(placeholder_preedit), NULL);
    }
    gtk_label_set_text(GTK_LABEL(label), text ? text : "");
    gtk_accessible_update_property(GTK_ACCESSIBLE(editor),
        GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, text ? text : "", -1);
    placeholder_sync(gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor)), GTK_TEXT_VIEW(editor));
}
