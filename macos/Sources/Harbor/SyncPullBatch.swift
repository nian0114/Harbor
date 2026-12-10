import CHarbor

/// Parsing owns only its response tree; application stays on the Vault's
/// existing UI executor. Abandoning a stale round frees data without a commit.
final class SyncPullBatch {
    let job: OpaquePointer
    init?(body: String) {
        var result: OpaquePointer?
        guard hb_sync_pull_job_new(body, &result) == HB_OK, let result else { return nil }
        job = result
    }
    deinit { hb_sync_pull_job_free(job) }
}
