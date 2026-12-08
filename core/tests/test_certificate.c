#include "test.h"
#include "harbor/keys.h"
#include "ssh_priv.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *fixture(const char *name)
{
    char path[2048];snprintf(path,sizeof path,"%s/%s",CERT_FIXTURE_DIR,name);
    FILE *f=fopen(path,"rb");CHECK(f!=NULL);if(!f)return NULL;
    char *s=calloc(1,131073);size_t n=fread(s,1,131072,f);fclose(f);s[n]=0;return s;
}
int main(void)
{
    hb_core_init();char *pub=fixture("user.pub");
    const char *names[]={"ed25519-cert.pub","rsa-cert.pub","ecdsa-cert.pub"};
    hb_key_info unrelated={0};CHECK_EQ_INT(hb_key_generate(HB_KEY_ED25519,0,"unrelated",&unrelated),HB_OK);
    for(size_t i=0;i<3;i++) {
        char *line=fixture(names[i]);hb_key_certificate cert={0};
        CHECK_EQ_INT(hb_key_certificate_inspect(line,pub,1800000000,&cert),HB_OK);
        CHECK(cert.principals&&!strcmp(cert.principals,"deploy, alice"));CHECK(cert.key_id&&!strcmp(cert.key_id,"fixture"));
        CHECK(cert.ca_fingerprint&&!strncmp(cert.ca_fingerprint,"SHA256:",7));
        uint64_t after=cert.valid_after,before=cert.valid_before;
        hb_key_certificate_clear(&cert);
        CHECK_EQ_INT(hb_key_certificate_inspect(line,pub,after-1,&cert),HB_ERR_INVALID);
        CHECK_EQ_INT(hb_key_certificate_inspect(line,pub,before,&cert),HB_ERR_INVALID);
        CHECK_EQ_INT(hb_key_certificate_inspect(line,unrelated.public_line,1800000000,&cert),HB_ERR_INVALID);
        char *tampered=strdup(line);size_t end=strcspn(strchr(tampered,' ')+1," \n");
        char *p=strchr(tampered,' ')+1+end-8;*p=*p=='A'?'B':'A';
        CHECK_EQ_INT(hb_key_certificate_inspect(tampered,pub,1800000000,&cert),HB_ERR_INVALID);
        free(tampered);free(line);
    }
    char *host=fixture("host-cert.pub");hb_key_certificate cert={0};
    CHECK_EQ_INT(hb_key_certificate_inspect(host,pub,1800000000,&cert),HB_ERR_INVALID);
    CHECK_EQ_INT(hb_key_certificate_inspect("ssh-ed25519 AAAA",pub,1800000000,&cert),HB_ERR_INVALID);
    CHECK_EQ_INT(hb_key_certificate_inspect(NULL,pub,1800000000,&cert),HB_ERR_INVALID);
    char path[]="/tmp/harbor-certificate-file-XXXXXX";
    int fd=mkstemp(path);CHECK(fd>=0);
    if(fd>=0) {
        CHECK_EQ_INT(write(fd,host,strlen(host)),strlen(host));close(fd);
        char *read=hb__ssh_certificate_file(path);CHECK(read&&!strcmp(read,host));free(read);
        fd=open(path,O_WRONLY);CHECK(fd>=0);if(fd>=0){CHECK_EQ_INT(ftruncate(fd,131073),0);close(fd);}
        CHECK(hb__ssh_certificate_file(path)==NULL);unlink(path);
        CHECK_EQ_INT(mkfifo(path,0600),0);CHECK(hb__ssh_certificate_file(path)==NULL);unlink(path);
    }
    CHECK(hb__ssh_certificate_file("/tmp")==NULL);
    free(host);free(pub);hb_key_info_clear(&unrelated);
    printf("certificate: %d checks, %d failures\n",hb_t_checks,hb_t_failures);return hb_t_failures?1:0;
}
