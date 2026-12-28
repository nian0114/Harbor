#ifndef HB_FORM_EDITOR_H
#define HB_FORM_EDITOR_H

#include <gtk/gtk.h>

/* Plain UI-font editor with native undo, eight-space repeating tabs and an
 * internal vertical scrollbar. rows > 0 uses native line metrics; otherwise
 * height is the fixed outer height (e.g. 140 for a rule-test sample). */
GtkWidget *hb_form_editor_new(unsigned rows, int height, GtkWidget **editor);

/* Display-only hint, hidden for nonempty input or composition; never enters the buffer. */
void hb_form_editor_set_placeholder(GtkWidget *editor, const char *text);

#endif
