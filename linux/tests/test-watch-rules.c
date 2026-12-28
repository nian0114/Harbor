/* Exercise the production parser without a display or a running session. */
#include "../src/hb-watch-ui.c"

static void invalid_suffix(void)
{
    const char *texts[] = {
        "compile: Build succeeded\nnot a rule",
        "# note\ncompile: Build succeeded\n!failed: Error\nbroken: [",
        "compile: Build succeeded\n: missing name",
    };
    int errors[] = {2, 4, 2};
    for (guint i = 0; i < G_N_ELEMENTS(texts); i++) {
        size_t count = 99;
        int line = -1;
        hb_watch_rule *rules = hb_watch_rules_parse_text(texts[i], &count, &line);
        g_assert_null(rules);
        g_assert_cmpint(line, ==, errors[i]);
        g_assert_cmpuint(count, ==, 0);
    }
}

static void empty_rules(void)
{
    const char *texts[] = {NULL, "", " \t\n\n", "# note\n  # another note\n"};
    for (guint i = 0; i < G_N_ELEMENTS(texts); i++) {
        size_t count = 99;
        int line = -1;
        hb_watch_rule *rules = hb_watch_rules_parse_text(texts[i], &count, &line);
        /* A valid empty list must be distinguishable from invalid input. */
        g_assert_nonnull(rules);
        g_assert_cmpuint(count, ==, 0);
        g_assert_cmpint(line, ==, 0);
        hb_watch_rules_free(rules, count);
    }
}

static void valid_rules(void)
{
    size_t count = 99;
    int line = -1;
    hb_watch_rule *rules = hb_watch_rules_parse_text(
        " # note\n compile: Build succeeded \n\t!failed: Error.* [0-9]\n", &count, &line);
    g_assert_nonnull(rules);
    g_assert_cmpuint(count, ==, 2);
    g_assert_cmpint(line, ==, 0);
    g_assert_cmpstr(rules[0].name, ==, "compile");
    g_assert_cmpstr(rules[0].ok_re, ==, "Build succeeded");
    g_assert_null(rules[0].err_re);
    g_assert_cmpstr(rules[1].name, ==, "failed");
    g_assert_cmpstr(rules[1].err_re, ==, "Error.* [0-9]");
    g_assert_null(rules[1].ok_re);
    hb_watch_rules_free(rules, count);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_test_add_func("/watch-rules/invalid-suffix", invalid_suffix);
    g_test_add_func("/watch-rules/empty", empty_rules);
    g_test_add_func("/watch-rules/valid", valid_rules);
    return g_test_run();
}
