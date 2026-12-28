#include "hb-form-row.h"
#include <math.h>

typedef struct {
    GtkWidget parent_instance;
    GtkWidget *left, *right;
    double fraction;
} HbFormRow;
typedef GtkWidgetClass HbFormRowClass;
G_DEFINE_TYPE(HbFormRow, hb_form_row, GTK_TYPE_WIDGET)

static void widths(HbFormRow *row, int width, int *left, int *right)
{
    int usable = MAX(0, width - 12);
    /* GTK child sizes use logical integer pixels: round the shared boundary,
     * then derive the other width so the row never gains/loses a pixel. */
    *left = (int)round(usable * row->fraction);
    *right = usable - *left;
}
static GtkSizeRequestMode request_mode(GtkWidget *widget)
{
    (void)widget;
    return GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH;
}
static void measure(GtkWidget *widget, GtkOrientation orientation, int for_size,
                    int *minimum, int *natural, int *min_baseline, int *nat_baseline)
{
    HbFormRow *row = (HbFormRow *)widget;
    int lm, ln, rm, rn, lw = -1, rw = -1;
    if (orientation == GTK_ORIENTATION_VERTICAL && for_size >= 0)
        widths(row, for_size, &lw, &rw);
    gtk_widget_measure(row->left, orientation, lw, &lm, &ln, NULL, NULL);
    gtk_widget_measure(row->right, orientation, rw, &rm, &rn, NULL, NULL);
    if (orientation == GTK_ORIENTATION_HORIZONTAL) {
        *minimum = 12 + (int)ceil(MAX(lm / row->fraction, rm / (1 - row->fraction)));
        *natural = 12 + (int)ceil(MAX(ln / row->fraction, rn / (1 - row->fraction)));
    } else {
        *minimum = MAX(lm, rm);
        *natural = MAX(ln, rn);
    }
    *min_baseline = *nat_baseline = -1;
}
static void allocate(GtkWidget *widget, int width, int height, int baseline)
{
    HbFormRow *row = (HbFormRow *)widget;
    int lw, rw, lh, rh;
    (void)baseline;
    widths(row, width, &lw, &rw);
    gtk_widget_measure(row->left, GTK_ORIENTATION_VERTICAL, lw, NULL, &lh, NULL, NULL);
    gtk_widget_measure(row->right, GTK_ORIENTATION_VERTICAL, rw, NULL, &rh, NULL, NULL);
    gboolean rtl = gtk_widget_get_direction(widget) == GTK_TEXT_DIR_RTL;
    GskTransform *lt = gsk_transform_translate(NULL, &GRAPHENE_POINT_INIT(rtl ? rw + 12 : 0, 0));
    GskTransform *rt = gsk_transform_translate(NULL, &GRAPHENE_POINT_INIT(rtl ? 0 : lw + 12, 0));
    gtk_widget_allocate(row->left, lw, MIN(height, lh), -1, lt);
    gtk_widget_allocate(row->right, rw, MIN(height, rh), -1, rt);
}
static void snapshot(GtkWidget *widget, GtkSnapshot *snapshot)
{
    HbFormRow *row = (HbFormRow *)widget;
    gtk_widget_snapshot_child(widget, row->left, snapshot);
    gtk_widget_snapshot_child(widget, row->right, snapshot);
}
static gboolean focus(GtkWidget *widget, GtkDirectionType direction)
{
    HbFormRow *row = (HbFormRow *)widget;
    gboolean reverse = direction == GTK_DIR_TAB_BACKWARD || direction == GTK_DIR_UP ||
        direction == GTK_DIR_LEFT;
    GtkWidget *first = reverse ? row->right : row->left;
    GtkWidget *second = reverse ? row->left : row->right;
    GtkWidget *current = gtk_widget_get_focus_child(widget);
    if (current == second) return gtk_widget_child_focus(second, direction);
    if (gtk_widget_child_focus(first, direction)) return TRUE;
    return gtk_widget_child_focus(second, direction);
}
static void dispose(GObject *object)
{
    HbFormRow *row = (HbFormRow *)object;
    g_clear_pointer(&row->left, gtk_widget_unparent);
    g_clear_pointer(&row->right, gtk_widget_unparent);
    G_OBJECT_CLASS(hb_form_row_parent_class)->dispose(object);
}
static void hb_form_row_class_init(HbFormRowClass *klass)
{
    G_OBJECT_CLASS(klass)->dispose = dispose;
    klass->get_request_mode = request_mode;
    klass->measure = measure;
    klass->size_allocate = allocate;
    klass->snapshot = snapshot;
    klass->focus = focus;
    gtk_widget_class_set_css_name(klass, "hb-form-row");
    gtk_widget_class_set_accessible_role(klass, GTK_ACCESSIBLE_ROLE_GROUP);
}
static void hb_form_row_init(HbFormRow *row) { row->fraction = .5; }
GtkWidget *hb_form_row_new(GtkWidget *left, GtkWidget *right, double left_weight)
{
    g_return_val_if_fail(left && right && isfinite(left_weight) && left_weight > 0, NULL);
    HbFormRow *row = g_object_new(hb_form_row_get_type(), NULL);
    row->fraction = left_weight / (left_weight + 1);
    row->left = left; row->right = right;
    gtk_widget_set_parent(left, GTK_WIDGET(row));
    gtk_widget_set_parent(right, GTK_WIDGET(row));
    return GTK_WIDGET(row);
}
