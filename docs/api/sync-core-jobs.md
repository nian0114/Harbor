# Incremental Core pull application

The HTTP sync protocol is unchanged. `hb_sync_pull_job_new(response, &job)` validates and parses the response without accessing a Vault; it can run on a parsing worker. `hb_sync_pull_job_free(job)` releases only that response tree.

The Vault owner calls `hb_sync_pull_job_step(sync, job, max_objects, &stats, &done)` serially. A step consumes at most `max_objects` and returns cumulative statistics. The server cursor is committed only after all objects have been consumed and `done` becomes true. A completed job can be stepped again without applying twice. Freeing an unfinished job preserves the previous cursor; retrying the response uses the normal idempotent merge rules. The job must be discarded after account/round invalidation and must not be concurrently stepped or freed.

The synchronous `hb_sync_apply_pull` wrapper still applies a whole response. macOS parses on a worker, then applies at most eight objects or roughly 2 ms per UI turn, yielding between turns. Each individual object and initial activity preparation remain indivisible; the time budget is cooperative rather than a hard deadline. Main-thread ownership of Vault transactions is preserved.

Push construction reads dirty objects only. Remote merge looks up the matching local object by primary key instead of materializing the whole Vault for every object. Local-only settings and existing conflict semantics remain covered by Core sync tests.
