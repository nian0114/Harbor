/* Transport event ownership is independent of the SFTP/forward engines. */
#include "harbor/sftp.h"
#include "harbor/pf.h"
#include <stdlib.h>
#include <sodium.h>

void hb_sftp_result_free(hb_sftp_result *r)
{
    if (!r) return;
    free(r->message);
    if (r->data) {
        sodium_memzero(r->data, r->data_len);
        free(r->data);
    }
    free(r->path);
    free(r->partial_path);
    for (size_t i = 0; r->entries && i < r->n; ++i) {
        free(r->entries[i].name);
        free(r->entries[i].link_target);
    }
    free(r->entries);
    free(r);
}

void hb_pf_status_free(hb_pf_status *status)
{
    if (!status) return;
    free(status->message);
    free(status);
}
