#include "test.h"
#include "ssh_os.h"

int main(void)
{
    char id[64], pretty[256];
    CHECK(hb__ssh_os_parse("ID=debian\nPRETTY_NAME=\"Debian GNU/Linux 13 (trixie)\"\n", id, sizeof id, pretty, sizeof pretty));
    CHECK_EQ_STR(id, "debian");
    CHECK_EQ_STR(pretty, "Debian GNU/Linux 13 (trixie)");
    CHECK(hb__ssh_os_parse("ID='rocky'\r\nNAME='Rocky Linux'\r\nVERSION_ID=9.6\r\n", id, sizeof id, pretty, sizeof pretty));
    CHECK_EQ_STR(pretty, "Rocky Linux 9.6");
    CHECK(hb__ssh_os_parse("\r\nMicrosoft Windows [Version 10.0.26100.2033]\r\n", id, sizeof id, pretty, sizeof pretty));
    CHECK_EQ_STR(id, "windows"); CHECK_EQ_STR(pretty, "Windows");
    CHECK(!hb__ssh_os_parse("cat: /etc/os-release: No such file\n", id, sizeof id, pretty, sizeof pretty));
    CHECK_EQ_STR(id, ""); CHECK_EQ_STR(pretty, "");
    CHECK(hb__ssh_os_parse("ID=ubuntu\nPRETTY_NAME='$(touch /tmp/probe-must-not-run)'\n", id, sizeof id, pretty, sizeof pretty));
    CHECK_EQ_STR(pretty, "$(touch /tmp/probe-must-not-run)");
    char small_id[4], small_pretty[4];
    CHECK(hb__ssh_os_parse("ID=debian\nPRETTY_NAME=Debian\n",small_id,sizeof small_id,small_pretty,sizeof small_pretty));
    CHECK_EQ_STR(small_id,"deb"); CHECK_EQ_STR(small_pretty,"Deb");
    printf("ssh-os: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
