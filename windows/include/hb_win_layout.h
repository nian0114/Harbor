#ifndef HB_WIN_LAYOUT_H
#define HB_WIN_LAYOUT_H
#include <stdbool.h>
#include <stdint.h>

/* Session ownership stays in the view. Tree order never changes creation order. */
#define HB_WIN_PANES 6
#define HB_WIN_NODES (2 * HB_WIN_PANES - 1)
typedef struct { uint64_t id; bool real; } hb_win_pane;
typedef struct {
    uint64_t serial, pane; /* pane != 0 for leaves */
    int a, b;
    bool down;
    double ratio;
} hb_win_split;
typedef struct {
    hb_win_pane panes[HB_WIN_PANES];
    hb_win_split nodes[HB_WIN_NODES];
    int count, focused, root;
    uint64_t serial;
    bool workspace;
} hb_win_layout;
typedef struct { int x, y, width, height; } hb_win_rect;
typedef enum {
    HB_WIN_DOCK_LEFT, HB_WIN_DOCK_RIGHT, HB_WIN_DOCK_TOP,
    HB_WIN_DOCK_BOTTOM, HB_WIN_DOCK_CENTER
} hb_win_dock;
/* Atomic model edits; no session ownership changes. Invalid IDs leave it intact. */
bool hb_win_layout_insert(hb_win_layout *layout, uint64_t target, uint64_t id,
                          bool real, hb_win_dock zone);
bool hb_win_layout_dock(hb_win_layout *layout, uint64_t source, uint64_t target,
                        hb_win_dock zone);
void hb_win_layout_init(hb_win_layout *layout, uint64_t id, bool real);
int hb_win_layout_index(const hb_win_layout *layout, uint64_t id);
bool hb_win_layout_split(hb_win_layout *layout, uint64_t target, uint64_t id, bool real, bool down);
bool hb_win_layout_remove(hb_win_layout *layout, uint64_t id);
bool hb_win_layout_replace(hb_win_layout *layout, uint64_t id);
/* Requires at least four panes; preserves extras and focus. */
bool hb_win_layout_grid(hb_win_layout *layout);
bool hb_win_layout_ratio(hb_win_layout *layout, uint64_t serial, double ratio);
/* Pure geometry: it never writes back ratios, including for empty/tiny bounds. */
void hb_win_layout_rects(const hb_win_layout *layout, hb_win_rect bounds,
                         hb_win_rect nodes[HB_WIN_NODES], hb_win_rect gaps[HB_WIN_NODES]);
#endif
