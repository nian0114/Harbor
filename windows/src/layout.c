#include "hb_win_layout.h"
#include <string.h>

int hb_win_layout_index(const hb_win_layout *l, uint64_t id)
{
    for (int i = 0; i < l->count; ++i) if (l->panes[i].id == id) return i;
    return -1;
}
static int node_new(hb_win_layout *l, uint64_t pane)
{
    for (int i = 0; i < HB_WIN_NODES; ++i) if (!l->nodes[i].serial) {
        l->nodes[i] = (hb_win_split){++l->serial, pane, -1, -1, false, .5};
        return i;
    }
    return -1;
}
void hb_win_layout_init(hb_win_layout *l, uint64_t id, bool real)
{
    memset(l, 0, sizeof(*l));
    l->root = -1;
    if (!id) return;
    l->panes[0] = (hb_win_pane){id, real};
    l->count = 1; l->root = node_new(l, id); l->workspace = !real;
}
bool hb_win_layout_split(hb_win_layout *l, uint64_t target, uint64_t id, bool real, bool down)
{
    if (!id || l->count >= HB_WIN_PANES || hb_win_layout_index(l, id) >= 0 ||
        hb_win_layout_index(l, target) < 0) return false;
    int n;
    for (n = 0; n < HB_WIN_NODES; ++n) if (l->nodes[n].pane == target) break;
    if (n == HB_WIN_NODES) return false;
    int a = node_new(l, target), b = node_new(l, id);
    if (a < 0 || b < 0) {
        if (a >= 0) memset(&l->nodes[a], 0, sizeof(l->nodes[a]));
        return false;
    }
    l->nodes[n] = (hb_win_split){++l->serial, 0, a, b, down, .5};
    l->panes[l->count] = (hb_win_pane){id, real};
    l->focused = l->count++; l->workspace = true;
    return true;
}
bool hb_win_layout_remove(hb_win_layout *l, uint64_t id)
{
    int index = hb_win_layout_index(l, id);
    if (index < 0) return false;
    int leaf;
    for (leaf = 0; leaf < HB_WIN_NODES; ++leaf) if (l->nodes[leaf].pane == id) break;
    if (leaf == HB_WIN_NODES) return false;
    if (leaf == l->root) l->root = -1;
    else {
        int parent;
        for (parent = 0; parent < HB_WIN_NODES; ++parent) {
            hb_win_split *n = &l->nodes[parent];
            if (n->serial && !n->pane && (n->a == leaf || n->b == leaf)) break;
        }
        if (parent == HB_WIN_NODES) return false;
        hb_win_split *p = &l->nodes[parent];
        int sibling = p->a == leaf ? p->b : p->a;
        *p = l->nodes[sibling];
        memset(&l->nodes[sibling], 0, sizeof(l->nodes[sibling]));
    }
    memset(&l->nodes[leaf], 0, sizeof(l->nodes[leaf]));
    memmove(l->panes + index, l->panes + index + 1,
            (size_t)(--l->count - index) * sizeof(l->panes[0]));
    if (l->focused >= l->count) l->focused = l->count ? l->count - 1 : 0;
    if (l->count == 1 && l->panes[0].real) l->workspace = false;
    return true;
}
bool hb_win_layout_replace(hb_win_layout *l, uint64_t id)
{
    int i = hb_win_layout_index(l, id);
    if (i < 0 || l->panes[i].real) return false;
    l->panes[i].real = true; /* lone picker retains Workspace identity */
    return true;
}
bool hb_win_layout_grid(hb_win_layout *l)
{
    if (l->count < 4) return false;
    hb_win_layout grid;
    hb_win_layout_init(&grid, l->panes[0].id, l->panes[0].real);
    grid.serial = l->serial;
    hb_win_layout_split(&grid, l->panes[0].id, l->panes[2].id, l->panes[2].real, true);
    hb_win_layout_split(&grid, l->panes[0].id, l->panes[1].id, l->panes[1].real, false);
    hb_win_layout_split(&grid, l->panes[2].id, l->panes[3].id, l->panes[3].real, false);
    for (int i = 4; i < l->count; ++i) {
        int leaf = node_new(&grid, l->panes[i].id);
        int parent = node_new(&grid, 0);
        grid.nodes[parent].a = grid.root; grid.nodes[parent].b = leaf;
        grid.root = parent; ++grid.count;
    }
    memcpy(grid.panes, l->panes, sizeof(grid.panes));
    grid.focused = l->focused;
    *l = grid;
    return true;
}
bool hb_win_layout_ratio(hb_win_layout *l, uint64_t serial, double ratio)
{
    if (!(ratio == ratio)) return false;
    for (int i = 0; i < HB_WIN_NODES; ++i) {
        hb_win_split *n = &l->nodes[i];
        if (n->serial == serial && serial && !n->pane) {
            n->ratio = ratio < .18 ? .18 : ratio > .82 ? .82 : ratio;
            return true;
        }
    }
    return false;
}
bool hb_win_layout_insert(hb_win_layout *l, uint64_t target, uint64_t id,
                          bool real, hb_win_dock zone)
{
    if (zone < HB_WIN_DOCK_LEFT || zone >= HB_WIN_DOCK_CENTER) return false;
    hb_win_layout next = *l;
    if (!hb_win_layout_split(&next, target, id, real,
                             zone == HB_WIN_DOCK_TOP || zone == HB_WIN_DOCK_BOTTOM)) return false;
    if (zone == HB_WIN_DOCK_LEFT || zone == HB_WIN_DOCK_TOP) {
        /* The newest serial belongs to the new parent. Leaves retain IDs. */
        for (int i = 0; i < HB_WIN_NODES; ++i) if (next.nodes[i].serial == next.serial) {
            int tmp = next.nodes[i].a;
            next.nodes[i].a = next.nodes[i].b; next.nodes[i].b = tmp; break;
        }
    }
    *l = next;
    return true;
}
bool hb_win_layout_dock(hb_win_layout *l, uint64_t source, uint64_t target,
                        hb_win_dock zone)
{
    int src = hb_win_layout_index(l, source), dst = hb_win_layout_index(l, target);
    if (source == target || src < 0 || dst < 0 ||
        zone < HB_WIN_DOCK_LEFT || zone > HB_WIN_DOCK_CENTER) return false;
    hb_win_layout next = *l;
    if (zone == HB_WIN_DOCK_CENTER) {
        for (int i = 0; i < HB_WIN_NODES; ++i) {
            if (next.nodes[i].pane == source) next.nodes[i].pane = target;
            else if (next.nodes[i].pane == target) next.nodes[i].pane = source;
        }
    } else {
        if (!hb_win_layout_remove(&next, source) ||
            !hb_win_layout_insert(&next, target, source, l->panes[src].real, zone)) return false;
        memcpy(next.panes, l->panes, sizeof(l->panes));
    }
    next.focused = src; next.workspace = l->workspace;
    *l = next;
    return true;
}
static void rects(const hb_win_layout *l, int i, hb_win_rect r,
                  hb_win_rect *nodes, hb_win_rect *gaps)
{
    if (i < 0) return;
    nodes[i] = r;
    const hb_win_split *n = &l->nodes[i];
    if (n->pane) return;
    int size = n->down ? r.height : r.width;
    int gap = size < 6 ? size : 6;
    int first = (int)(size * n->ratio + .5) - gap / 2;
    if (first < 0) first = 0;
    if (first > size - gap) first = size - gap;
    hb_win_rect a = r, b = r, g = r;
    if (n->down) {
        a.height = first; g.y += first; g.height = gap;
        b.y += first + gap; b.height -= first + gap;
    } else {
        a.width = first; g.x += first; g.width = gap;
        b.x += first + gap; b.width -= first + gap;
    }
    gaps[i] = g;
    rects(l, n->a, a, nodes, gaps); rects(l, n->b, b, nodes, gaps);
}
void hb_win_layout_rects(const hb_win_layout *l, hb_win_rect r,
                         hb_win_rect nodes[HB_WIN_NODES], hb_win_rect gaps[HB_WIN_NODES])
{
    memset(nodes, 0, HB_WIN_NODES * sizeof(*nodes));
    memset(gaps, 0, HB_WIN_NODES * sizeof(*gaps));
    if (r.width < 0) r.width = 0;
    if (r.height < 0) r.height = 0;
    rects(l, l->root, r, nodes, gaps);
}
