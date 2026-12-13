#include "HarborFrameTestSupport.h"
#include <stdlib.h>
/* Reuse the core's isolated rootless sshd; never touch user configuration. */
#include "../../../core/tests/sshd_fixture.c"
typedef struct { hb_sshd ssh;const char *known[1]; } sftp_fixture;
void *hb_test_sshd_start(int *status)
{
    return hb_test_sshd_start_home(status,NULL);
}
void *hb_test_sshd_start_home(int *status,const char *home)
{
    sftp_fixture *fixture=calloc(1,sizeof *fixture);
    if(!fixture){*status=-1;return NULL;}
    if(home){
        if(strncmp(home,"/tmp/hb-board-",14) || strlen(home)>64 ||
           strspn(home+14,"0123456789ABCDEF-")!=strlen(home+14)){
            *status=-1;free(fixture);return NULL;
        }
        snprintf(fixture->ssh.extra_cfg,sizeof fixture->ssh.extra_cfg,"SetEnv HOME=%s\n",home);
    }
    *status=hb_sshd_start(&fixture->ssh);
    if(*status){hb_sshd_stop(&fixture->ssh);free(fixture);return NULL;}
    fixture->known[0]=fixture->ssh.khline;
    return fixture;
}
void hb_test_sshd_options(void *value,hb_ssh_opts *options)
{
    sftp_fixture *fixture=value;memset(options,0,sizeof *options);
    options->mode=HB_SSH_MODE_SFTP;
    options->target.host="127.0.0.1";options->target.port=fixture->ssh.port;
    options->target.user=fixture->ssh.user;options->target.auth=HB_SSH_AUTH_KEY;options->target.privkey=fixture->ssh.key;
    options->known_lines=fixture->known;options->nknown=1;options->connect_timeout_s=5;
}
void hb_test_sshd_stop(void *value)
{
    sftp_fixture *fixture=value;
    if(fixture){hb_sshd_stop(&fixture->ssh);free(fixture);}
}
