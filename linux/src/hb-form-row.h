#ifndef HB_FORM_ROW_H
#define HB_FORM_ROW_H
#include <gtk/gtk.h>

/* Two top-aligned fields separated by 12px. Weight is left:right (right=1).
 * Each field measures its own height at the allocated width. */
GtkWidget *hb_form_row_new(GtkWidget *left, GtkWidget *right, double left_weight);
#endif
