#include "test.h"
#define hb__persist_install fixture_install
#include "../src/persistent_install.c"
#include <unistd.h>
static void write_bytes(const char *path,const void *bytes,size_t size)
{
    FILE *f=fopen(path,"wb");CHECK(f!=NULL);if(f){CHECK_EQ_INT(fwrite(bytes,1,size,f),size);fclose(f);}
}
int main(void)
{
    CHECK_EQ_STR(artifact_architecture("Linux","aarch64"),"arm64");
    CHECK_EQ_STR(artifact_architecture("Linux","x86_64"),"x86_64");
    CHECK_EQ_STR(artifact_architecture("Linux","armv7l"),"armv7");
    CHECK_EQ_STR(artifact_architecture("Linux","armv8l"),"armv7");
    CHECK_EQ_STR(artifact_architecture("Linux","i686"),"x86");
    CHECK_EQ_STR(artifact_architecture("Linux","riscv64"),"riscv64");
    CHECK(artifact_architecture("Linux","armv6l")==NULL);
    CHECK(artifact_architecture("Linux","i586")==NULL);
    CHECK(artifact_architecture("Darwin","i686")==NULL);
    hb_core_init();char root[]="/tmp/hbpt-artifact-XXXXXX";CHECK(mkdtemp(root)!=NULL);
    const char payload[]="synthetic host artifact";unsigned char expected[32],actual[32];char hex[65],path[512],json[1024];
    crypto_hash_sha256(expected,(const unsigned char *)payload,sizeof payload);sodium_bin2hex(hex,sizeof hex,expected,32);
    snprintf(path,sizeof path,"%s/host-Linux-arm64",root);write_bytes(path,payload,sizeof payload);
    snprintf(json,sizeof json,"{\"version\":\"0.1.0\",\"protocol\":1,\"artifacts\":[{\"os\":\"Linux\",\"arch\":\"arm64\",\"file\":\"host-Linux-arm64\",\"sha256\":\"%s\"}]}",hex);
    snprintf(path,sizeof path,"%s/manifest.json",root);write_bytes(path,json,strlen(json));
    size_t size=0;uint8_t *bytes=artifact(root,"Linux","arm64",&size,actual);CHECK(bytes!=NULL);CHECK_EQ_INT(size,sizeof payload);CHECK(!memcmp(expected,actual,32));free(bytes);
    CHECK(artifact(root,"Linux","x86_64",&size,actual)==NULL);
    snprintf(path,sizeof path,"%s/host-Linux-arm64",root);write_bytes(path,"tampered",8);CHECK(artifact(root,"Linux","arm64",&size,actual)==NULL);
    unlink(path);CHECK_EQ_INT(symlink("/etc/passwd",path),0);CHECK(artifact(root,"Linux","arm64",&size,actual)==NULL);unlink(path);
    snprintf(path,sizeof path,"%s/manifest.json",root);unlink(path);CHECK_EQ_INT(symlink("/etc/passwd",path),0);CHECK(artifact(root,"Linux","arm64",&size,actual)==NULL);unlink(path);rmdir(root);
    CHECK(!safe_filename("../other"));CHECK(!safe_filename("x;echo"));CHECK(!safe_filename("/tmp/bin"));
    fprintf(stderr,"test_persistent_artifacts: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
