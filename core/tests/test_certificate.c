#include "test.h"
#include "harbor/keys.h"
#include "harbor/vault.h"
#include <sqlite3.h>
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
static void test_attach(const char *pub, const char *line)
{
    char path[] = "/tmp/harbor-cert-vault-XXXXXX";
    int fd = mkstemp(path); CHECK(fd >= 0); if (fd < 0) return; close(fd);
    const uint8_t dek[32] = {0};
    hb_vault *v = NULL;
    CHECK_EQ_INT(hb_vault_open(path, dek, &v), HB_OK);
    hb_obj *key = hb_obj_new("key"), *stored = NULL;
    hb_obj_set_str(key, "public", pub);
    hb_obj_set_str(key, "name", "retained-name");
    CHECK_EQ_INT(hb_vault_create_key(v, key, "private-fixture", "pass-fixture"), HB_OK);
    sqlite3 *db = NULL; CHECK_EQ_INT(sqlite3_open(path, &db), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_exec(db, "CREATE TRIGGER deny_cert BEFORE UPDATE OF data ON objects BEGIN SELECT RAISE(ABORT,'denied'); END", NULL,NULL,NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_attach_key_certificate(v, hb_obj_id(key), line), HB_ERR_DB);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &stored), HB_OK);
    CHECK(hb_obj_get_str(stored, "certificate") == NULL); hb_obj_free(stored);
    CHECK_EQ_INT(sqlite3_exec(db, "DROP TRIGGER deny_cert",NULL,NULL,NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_attach_key_certificate(v, hb_obj_id(key), line), HB_OK);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &stored), HB_OK);
    CHECK(hb_obj_get_str(stored, "certificate") != NULL);
    CHECK_EQ_STR(hb_obj_get_str(stored, "name"), "retained-name"); hb_obj_free(stored);
    char *secret = hb_vault_get_secret(v, hb_obj_id(key), "private");
    CHECK_EQ_STR(secret, "private-fixture"); hb_secret_free(secret);
    CHECK_EQ_INT(hb_vault_attach_key_certificate(v, hb_obj_id(key), "invalid"), HB_ERR_INVALID);
    hb_key_info other = {0}; CHECK_EQ_INT(hb_key_generate(HB_KEY_ED25519,0,NULL,&other), HB_OK);
    hb_obj_set_str(key, "public", other.public_line);
    CHECK_EQ_INT(hb_vault_put(v,key), HB_OK);
    CHECK_EQ_INT(hb_vault_attach_key_certificate(v, hb_obj_id(key), line), HB_ERR_INVALID);
    CHECK_EQ_INT(hb_vault_delete(v, hb_obj_id(key)), HB_OK);
    CHECK_EQ_INT(hb_vault_attach_key_certificate(v, hb_obj_id(key), line), HB_ERR_NOT_FOUND);
    hb_key_info_clear(&other); hb_obj_free(key); sqlite3_close(db); hb_vault_close(v); unlink(path);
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
    char *valid=fixture("ed25519-cert.pub"); test_attach(pub,valid); free(valid);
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
