#include "test.h"
#include "harbor/ssh.h"
#include <stdlib.h>

/* Fixed public host-key digest and output independently obtained with OpenSSH
 * ssh-keygen -lv -E sha256. A crowded cell must reach '^', not stop at '/'. */
static void openssh_vector(void)
{
    const unsigned char hash[32] = {
        0x1f,0xeb,0x0b,0x6c,0xd3,0x91,0x2f,0x01,
        0x37,0xfa,0x6d,0x4a,0x10,0xff,0x96,0x9c,
        0x64,0xc6,0x83,0x3d,0xb2,0xf1,0xed,0x8f,
        0x5e,0x4d,0x2a,0x1c,0x76,0x7b,0xf1,0xb8
    };
    const char *expected =
        "+--[ED25519 256]--+\n"
        "|                 |\n"
        "|                 |\n"
        "|        o o      |\n"
        "|         * *     |\n"
        "|        S X @ ...|\n"
        "|       . = ^ O =+|\n"
        "|        = O & = =|\n"
        "|       . = = o = |\n"
        "|          +. .E..|\n"
        "+----[SHA256]-----+\n";
    char *art = hb_ssh_randomart("ED25519 256", hash, sizeof hash);
    CHECK_EQ_STR(art, expected);
    free(art);
}

static void saturated_cell_and_markers(void)
{
    unsigned char hash[32] = {0};
    /* Spend most steps at the top-left corner, then leave it visible. */
    hash[31] = 0xff;
    char *art = hb_ssh_randomart("ED25519 256", hash, sizeof hash);
    CHECK(art != NULL);
    if (!art) return;
    const char *field = strchr(art, '\n') + 1;
    CHECK_EQ_INT(field[1], '^');
    CHECK_EQ_INT(field[4 * 20 + 1 + 8], 'S');
    CHECK_EQ_INT(field[4 * 20 + 1 + 4], 'E');
    CHECK_EQ_INT(strlen(art), 11 * 20);
    free(art);

    /* A walk returning to its origin displays E, overriding S. */
    memset(hash, 0xcc, sizeof hash);
    art = hb_ssh_randomart("ED25519 256", hash, sizeof hash);
    CHECK(art != NULL);
    if (!art) return;
    field = strchr(art, '\n') + 1;
    CHECK_EQ_INT(field[4 * 20 + 1 + 8], 'E');
    CHECK(strstr(field, "|        S") == NULL);
    free(art);
}

int main(void)
{
    openssh_vector();
    saturated_cell_and_markers();
    CHECK(hb_ssh_randomart("ED25519 256", NULL, 32) == NULL);
    CHECK(hb_ssh_randomart("ED25519 256", (const unsigned char *)"", 0) == NULL);
    printf("ssh-randomart: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
