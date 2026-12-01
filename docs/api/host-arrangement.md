# Host arrangement

`hb_vault_reorder_hosts(vault, ids, count)` commits the selected live host IDs in the supplied order within the global slots previously occupied by that selection. Unselected hosts keep their slots. IDs must be distinct, live host objects; fewer than two, duplicates, missing objects, or tombstones fail without resurrecting records.

The function reads current objects, updates only the standard integer `order` field, and sets `settings.hosts_sort` to `manual` in the same SQLite transaction. Credentials, secret bytes, endpoint configuration, and unrelated metadata remain intact. Failure rolls back the entire batch, including sort preference, and emits no change notification. Host and settings change notifications fire only after commit, using the existing field version / dirty / encrypted sync mechanisms. No sync or backup wire format changes.

Desktop drag previews are transient and must not call this API until release is accepted. Search/group filtering supplies the visible IDs only; the operation preserves hidden slots. A group-chip drop is a separate update of the latest host object's `group` field and must not persist a prior reorder preview or stale host snapshot. Dropping on All means the empty group, while the SSH tunnel filter is not a group drop target.
