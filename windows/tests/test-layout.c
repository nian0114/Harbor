#include "hb_win_layout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void valid(const hb_win_layout *l)
{
    int leaves = 0, branches = 0;
    for (int i = 0; i < HB_WIN_NODES; ++i) if (l->nodes[i].serial) {
        if (l->nodes[i].pane) {
            assert(hb_win_layout_index(l, l->nodes[i].pane) >= 0);
            ++leaves;
        } else {
            assert(l->nodes[i].a >= 0 && l->nodes[i].a < HB_WIN_NODES);
            assert(l->nodes[i].b >= 0 && l->nodes[i].b < HB_WIN_NODES);
            assert(l->nodes[l->nodes[i].a].serial);
            assert(l->nodes[l->nodes[i].b].serial);
            ++branches;
        }
    }
    assert(leaves == l->count && branches == (l->count ? l->count - 1 : 0));
    hb_win_rect boxes[HB_WIN_NODES], gaps[HB_WIN_NODES];
    hb_win_layout snapshot = *l;
    for (int size = 0; size < 1000; size += 13) {
        hb_win_layout_rects(l, (hb_win_rect){6, 80, size, size / 2}, boxes, gaps);
        assert(!memcmp(&snapshot, l, sizeof(snapshot)));
        for (int i = 0; i < HB_WIN_NODES; ++i) if (l->nodes[i].serial) {
            hb_win_rect r = boxes[i];
            assert(r.x >= 6 && r.y >= 80 && r.width >= 0 && r.height >= 0);
            assert(r.x + r.width <= size + 6 && r.y + r.height <= size / 2 + 80);
            if (!l->nodes[i].pane) {
                hb_win_rect a = boxes[l->nodes[i].a], b = boxes[l->nodes[i].b], g = gaps[i];
                if (l->nodes[i].down) {
                    assert(a.height + g.height + b.height == r.height);
                    assert(a.y + a.height == g.y && g.y + g.height == b.y);
                } else {
                    assert(a.width + g.width + b.width == r.width);
                    assert(a.x + a.width == g.x && g.x + g.width == b.x);
                }
            }
        }
    }
}
static void docking(void)
{
    hb_win_layout l;
    hb_win_layout_init(&l, 1, true);
    assert(hb_win_layout_split(&l, 1, 2, false, false));
    uint64_t ancestor = l.nodes[l.root].serial;
    assert(hb_win_layout_ratio(&l, ancestor, .36));
    assert(hb_win_layout_split(&l, 2, 3, true, true));
    assert(hb_win_layout_split(&l, 3, 4, false, true));
    hb_win_layout original = l;
    for (int zone = HB_WIN_DOCK_LEFT; zone <= HB_WIN_DOCK_CENTER; ++zone) {
        l = original;
        assert(hb_win_layout_dock(&l, 4, 2, (hb_win_dock)zone));
        assert(!memcmp(l.panes, original.panes, sizeof(l.panes)));
        assert(l.focused == 3 && l.count == 4);
        assert(l.nodes[l.root].serial == ancestor && l.nodes[l.root].ratio == .36);
        valid(&l);
        hb_win_layout before = l;
        assert(!hb_win_layout_dock(&l, 4, 4, (hb_win_dock)zone));
        assert(!hb_win_layout_dock(&l, 99, 2, (hb_win_dock)zone));
        assert(!hb_win_layout_dock(&l, 4, 99, (hb_win_dock)zone));
        assert(!memcmp(&l, &before, sizeof(l)));
    }
    for (int cycle = 0; cycle < 1000; ++cycle) {
        uint64_t src = l.panes[cycle % 4].id, dst = l.panes[(cycle + 1) % 4].id;
        assert(hb_win_layout_dock(&l, src, dst, (hb_win_dock)(cycle % 5)));
        assert(!memcmp(l.panes, original.panes, sizeof(l.panes)));
        valid(&l);
    }
    assert(hb_win_layout_insert(&l, 2, 5, true, HB_WIN_DOCK_LEFT));
    assert(hb_win_layout_insert(&l, 1, 6, true, HB_WIN_DOCK_TOP));
    assert(l.panes[4].id == 5 && l.panes[5].id == 6);
    hb_win_layout before = l;
    assert(!hb_win_layout_insert(&l, 1, 7, true, HB_WIN_DOCK_RIGHT));
    assert(!hb_win_layout_insert(&l, 1, 2, true, HB_WIN_DOCK_LEFT));
    assert(!memcmp(&l, &before, sizeof(l)));
    assert(hb_win_layout_dock(&l, 6, 1, HB_WIN_DOCK_CENTER));
    assert(hb_win_layout_dock(&l, 6, 5, HB_WIN_DOCK_BOTTOM));
    valid(&l);
}
int main(void)
{
    docking();
    hb_win_layout l;
    hb_win_layout_init(&l, 100, true);
    assert(!l.workspace);
    assert(hb_win_layout_split(&l, 100, 200, false, false));
    uint64_t root = l.nodes[l.root].serial;
    assert(hb_win_layout_ratio(&l, root, .36));
    assert(hb_win_layout_split(&l, 200, 300, false, true));
    assert(hb_win_layout_replace(&l, 200));
    assert(l.panes[1].id == 200 && l.focused == 2);
    assert(hb_win_layout_remove(&l, 300));
    assert(l.nodes[l.root].serial == root && l.nodes[l.root].ratio == .36);
    assert(l.focused == 1);
    assert(hb_win_layout_split(&l, 200, 400, false, true));
    l.focused = 1;
    assert(hb_win_layout_remove(&l, 100));
    assert(l.focused == 1 && l.panes[l.focused].id == 400);
    hb_win_layout snapshot = l;
    assert(!hb_win_layout_remove(&l, 100));
    assert(!hb_win_layout_replace(&l, 100));
    assert(!hb_win_layout_split(&l, 100, 500, true, false));
    assert(!memcmp(&l, &snapshot, sizeof(l)));
    assert(hb_win_layout_remove(&l, 200));
    assert(l.workspace && l.count == 1 && !l.panes[0].real);
    assert(hb_win_layout_replace(&l, 400));
    assert(l.workspace && l.panes[0].id == 400);
    assert(hb_win_layout_split(&l, 400, 500, false, false));
    assert(hb_win_layout_remove(&l, 500));
    assert(!l.workspace && l.panes[0].id == 400);

    hb_win_layout_init(&l, 1, true);
    for (uint64_t id = 2; id <= 6; ++id)
        assert(hb_win_layout_split(&l, id - 1, id, id % 2, id % 2));
    assert(!hb_win_layout_split(&l, 1, 7, false, false));
    snapshot = l;
    assert(hb_win_layout_grid(&l));
    assert(!memcmp(snapshot.panes, l.panes, sizeof(l.panes)));
    assert(l.count == 6 && l.focused == snapshot.focused);
    hb_win_rect boxes[HB_WIN_NODES], gaps[HB_WIN_NODES], pane_boxes[6];
    hb_win_layout_rects(&l, (hb_win_rect){0,0,1200,800}, boxes, gaps);
    for (int i = 0; i < HB_WIN_NODES; ++i) if (l.nodes[i].pane)
        pane_boxes[hb_win_layout_index(&l, l.nodes[i].pane)] = boxes[i];
    assert(pane_boxes[0].y == pane_boxes[1].y);
    assert(pane_boxes[2].y == pane_boxes[3].y && pane_boxes[2].y > pane_boxes[0].y);
    for (int i = 0; i < 4; ++i)
        assert(pane_boxes[i].x + pane_boxes[i].width < pane_boxes[4].x);
    assert(pane_boxes[4].x + pane_boxes[4].width < pane_boxes[5].x);
    root = l.nodes[l.root].serial;
    assert(!hb_win_layout_ratio(&l, root, NAN));
    assert(hb_win_layout_ratio(&l, root, -100) && l.nodes[l.root].ratio == .18);
    assert(hb_win_layout_ratio(&l, root, 100) && l.nodes[l.root].ratio == .82);
    valid(&l);
    /* Repeated removal/reuse must not make a stale splitter serial live. */
    uint64_t id = 7;
    for (int cycle = 0; cycle < 1000; ++cycle) {
        int index = cycle % l.count;
        assert(hb_win_layout_remove(&l, l.panes[index].id));
        assert(hb_win_layout_split(&l, l.panes[(cycle + 1) % l.count].id, id++, true, cycle % 2));
        valid(&l);
        if (cycle % 17 == 0) { assert(hb_win_layout_grid(&l)); valid(&l); }
    }
    for (int i = 0; i < 6; ++i) { assert(hb_win_layout_remove(&l, l.panes[0].id)); valid(&l); }
    assert(l.root == -1);
    puts("Nested layouts, identity, focus, grid retention, ratios and tiny geometry: OK");
    return 0;
}
