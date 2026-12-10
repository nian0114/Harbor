# Terminal search snapshots

`hb_vt_search_snapshot_new(vt, &info)` captures the screen and retained history as immutable code points under the VT lock. `info` records generation, total pushed rows, first relative row, row/column counts and alternate-screen state. Allocation failure returns `NULL`.

`hb_vt_search_snapshot_find(snapshot, needle, case_insensitive, &matches)` performs the existing per-row search against that capture without accessing the live VT. The result is a malloc-owned array of `hb_vt_match`, with relative row/column/cell lengths at capture time. ASCII case folding and the 256-code-point Core query limit match `hb_vt_search`; UI callers reject overlong queries instead of silently searching a prefix. Each worker owns its result array.

The VT can be resized, cleared or freed after capture. Free the snapshot with `hb_vt_search_snapshot_free`; do not free it while another thread is searching it. Consumers must discard results from retired queries/sources and reconcile absolute row anchors against current history retention before displaying them.

The synchronous `hb_vt_search` API remains available and uses the same snapshot/search implementation. Snapshots contain terminal text in memory and must never be written to diagnostic logs.
