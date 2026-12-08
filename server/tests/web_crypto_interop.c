/* Test bridge: verify browser-produced keys with the shipped native client core. */
#include <harbor/sync.h>
#include <json-glib/json-glib.h>
#include <sodium.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define REQUIRE(c) do { if (!(c)) { fprintf(stderr,"native crypto interop failed at line %d\n",__LINE__); return 1; } } while(0)
static char *serialize(JsonObject *o) {
    JsonNode *node=json_node_new(JSON_NODE_OBJECT); json_node_set_object(node,o);
    char *text=json_to_string(node,FALSE); json_node_free(node); return text;
}
int main(int argc,char **argv) {
    REQUIRE(sodium_init()>=0);
    if (argc==2 && !strcmp(argv[1],"generate")) {
        char *body=NULL,*words=NULL; uint8_t vk[32]; char hex[65];
        const char *password="Native compatible passphrase 123!";
        REQUIRE(hb_sync_register_body("native@harbor.invalid",password,"native","linux",2,67108864,&body,&words,vk)==HB_OK);
        g_autoptr(JsonParser) parser=json_parser_new(); REQUIRE(json_parser_load_from_data(parser,body,-1,NULL));
        JsonObject *o=json_object_new(); json_object_set_object_member(o,"body",json_object_ref(json_node_get_object(json_parser_get_root(parser))));
        sodium_bin2hex(hex,sizeof hex,vk,sizeof vk); json_object_set_string_member(o,"vk",hex); json_object_set_string_member(o,"password",password); json_object_set_string_member(o,"words",words);
        char *out=serialize(o); puts(out); free(out); json_object_unref(o); free(body); free(words); sodium_memzero(vk,sizeof vk); return 0;
    }
    GString *input=g_string_new(NULL); char buffer[4096]; size_t n;
    while ((n=fread(buffer,1,sizeof buffer,stdin))) { g_string_append_len(input,buffer,n); REQUIRE(input->len<131072); }
    g_autoptr(JsonParser) parser=json_parser_new(); REQUIRE(json_parser_load_from_data(parser,input->str,input->len,NULL)); g_string_free(input,TRUE);
    JsonObject *fixture=json_node_get_object(json_parser_get_root(parser)),*body=json_object_get_object_member(fixture,"body");
    const char *password=json_object_get_string_member(fixture,"password"), *words=json_object_get_string_member(fixture,"words"), *expected=json_object_get_string_member(fixture,"vk");
    JsonObject *pre=json_object_new(); json_object_set_object_member(pre,"kdf",json_object_ref(json_object_get_object_member(body,"kdf")));
    char *prelogin=serialize(pre); json_object_unref(pre); uint8_t salt[16],wrap[32],vk[32]; uint64_t ops, mem;
    REQUIRE(hb_sync_prelogin_parse(prelogin,salt,&ops,&mem)==HB_OK); free(prelogin);
    char *login=NULL; REQUIRE(hb_sync_login_body("test@harbor.invalid",password,salt,ops,mem,NULL,"test","linux",&login,wrap)==HB_OK);
    g_autoptr(JsonParser) lp=json_parser_new(); REQUIRE(json_parser_load_from_data(lp,login,-1,NULL)); free(login);
    REQUIRE(!strcmp(json_object_get_string_member(json_node_get_object(json_parser_get_root(lp)),"auth_key"),json_object_get_string_member(body,"auth_key")));
    char *response=serialize(body); REQUIRE(hb_sync_login_parse(response,wrap,vk,NULL,NULL,NULL,NULL)==HB_OK); free(response);
    char hex[65]; sodium_bin2hex(hex,sizeof hex,vk,sizeof vk); REQUIRE(!strcmp(hex,expected));
    char *recover=NULL; REQUIRE(hb_sync_recover_start_body("test@harbor.invalid",words,&recover)==HB_OK);
    g_autoptr(JsonParser) rp=json_parser_new(); REQUIRE(json_parser_load_from_data(rp,recover,-1,NULL)); free(recover);
    REQUIRE(!strcmp(json_object_get_string_member(json_node_get_object(json_parser_get_root(rp)),"rc_auth"),json_object_get_string_member(body,"rc_auth")));
    JsonObject *rc=json_object_new(); json_object_set_string_member(rc,"recovery_token","test-token"); json_object_set_string_member(rc,"wrapped_vk_rc",json_object_get_string_member(body,"wrapped_vk_rc"));
    response=serialize(rc); json_object_unref(rc); char *token=NULL;
    REQUIRE(hb_sync_recover_start_parse(response,words,vk,&token)==HB_OK); free(response); free(token);
    sodium_bin2hex(hex,sizeof hex,vk,sizeof vk); REQUIRE(!strcmp(hex,expected)); sodium_memzero(vk,sizeof vk); sodium_memzero(wrap,sizeof wrap);
    puts("native/browser auth, password wrapping and recovery wrapping: PASS"); return 0;
}
