#pragma once
#include <netdb.h>
#include <stdbool.h>
#include <stdint.h>

enum hb_resolve_result { HB_RES_OK, HB_RES_ERROR, HB_RES_CANCEL, HB_RES_TIMEOUT };

/* Only the caller thread accesses ctx. The DNS worker owns its input copy. */
enum hb_resolve_result hb__resolve(const char *host, int port, int64_t deadline,
                                   bool (*cancel)(void *), void *ctx,
                                   struct addrinfo **out, int *gai_error);
