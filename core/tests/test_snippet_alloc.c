/* Allocation faults must never turn a snippet into a partial command. */
#include "test.h"
#include "../src/strutil.h"
#include <stdlib.h>
#include <string.h>

static int allocation, fail_at;
static void *fault_realloc(void *ptr, size_t size)
{
    if (allocation++ == fail_at) return NULL;
    return realloc(ptr, size);
}
static char *fault_strndup(const char *s, size_t n)
{
    if (allocation++ == fail_at) return NULL;
    return hb__strndup(s, n);
}
#define hb__strndup fault_strndup
#define realloc fault_realloc
#define hb_snippet_vars_checked fault_snippet_vars_checked
#define hb_snippet_vars fault_snippet_vars
#define hb_snippet_render fault_snippet_render
#include "../src/snippet.c"
#undef realloc
#undef hb__strndup

int main(void)
{
    char value[1025];
    memset(value, 'x', sizeof(value) - 1);
    value[sizeof(value) - 1] = 0;
    const char *names[] = {"value"};
    const char *values[] = {value};
    const char *body = "prefix {{value}} suffix";
    fail_at = -1;
    char *result = fault_snippet_render(body, names, values, 1);
    CHECK(result != NULL);
    CHECK_EQ_INT(strlen(result), strlen(value) + strlen("prefix  suffix"));
    int allocations = allocation;
    free(result);
    CHECK(allocations >= 2);
    for (int i = 0; i < allocations; ++i) {
        allocation = 0;
        fail_at = i;
        result = fault_snippet_render(body, names, values, 1);
        CHECK(result == NULL);
        free(result);
    }
    allocation = 0;
    fail_at = 0;
    result = fault_snippet_render("literal", NULL, NULL, 0);
    CHECK(result == NULL);
    free(result);
    char **ns = NULL, **ds = NULL;
    size_t count = 99;
    allocation = 0; fail_at = -1;
    CHECK_EQ_INT(fault_snippet_vars_checked("{{a=first}} {{b}}", &ns, &ds, &count), HB_OK);
    CHECK_EQ_INT(count, 2);
    allocations = allocation;
    hb_strfreev(ns, count); hb_strfreev(ds, count);
    for (int i = 0; i < allocations; ++i) {
        allocation = 0; fail_at = i; count = 99;
        CHECK_EQ_INT(fault_snippet_vars_checked("{{a=first}} {{b}}", &ns, &ds, &count), HB_ERR_NOMEM);
        CHECK(ns == NULL && ds == NULL && count == 0);
    }
    allocation = 0; fail_at = -1;
    CHECK_EQ_INT(fault_snippet_vars_checked("literal", &ns, &ds, &count), HB_OK);
    CHECK(ns == NULL && ds == NULL && count == 0);
    count = 99;
    CHECK_EQ_INT(fault_snippet_vars_checked(NULL, &ns, &ds, &count), HB_ERR_INVALID);
    CHECK(ns == NULL && ds == NULL && count == 0);
    CHECK_EQ_INT(fault_snippet_vars_checked("literal", &ns, &ds, NULL), HB_ERR_INVALID);
    CHECK_EQ_INT(fault_snippet_vars_checked("{{a}}", NULL, NULL, &count), HB_OK);
    CHECK_EQ_INT(count, 1);
    fprintf(stderr, "test_snippet_alloc: %d checks, %d failures\n",
            hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
