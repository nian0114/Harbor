#include "harbor/hostio.h"
#include <string.h>

void hb_import_result_free(hb_import_result *r)
{
    if (!r) return;
    hb_strfreev(r->warnings, r->nwarn);
    hb_strfreev(r->created_ids, r->ncreated);
    memset(r, 0, sizeof *r);
}
