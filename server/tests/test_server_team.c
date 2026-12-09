/* Real loopback HTTP + production Core E2EE; only fixture accounts/data. */
#include "../../core/tests/test.h"
#include <harbor/team.h>
#include <harbor/sync.h>
#include "../../core/src/team_wire.h"
#include <libsoup/soup.h>
#include <sodium.h>
#include <sqlite3.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <signal.h>
#include <stdlib.h>
#include <unistd.h>
static SoupSession *http;static char base[128],address[64],folder[512];static pid_t child;
static char *request(const char *method,const char *path,const char *body,const char *token,int expected)
{
    char *url=g_strconcat(base,path,NULL);SoupMessage *message=soup_message_new(method,url);g_free(url);
    if(token){char *value=g_strconcat("Bearer ",token,NULL);soup_message_headers_append(soup_message_get_request_headers(message),"Authorization",value);g_free(value);}
    if(body){GBytes *bytes=g_bytes_new(body,strlen(body));soup_message_set_request_body_from_bytes(message,"application/json",bytes);g_bytes_unref(bytes);}
    GError *error=NULL;GBytes *bytes=soup_session_send_and_read(http,message,NULL,&error);int status=soup_message_get_status(message);
    CHECK_EQ_INT(status,expected);gsize size=0;const char *data=bytes?g_bytes_get_data(bytes,&size):NULL;char *response=data?g_strndup(data,size):g_strdup("");
    if(error){fprintf(stderr,"HTTP fixture: %s\n",error->message);g_error_free(error);}if(bytes)g_bytes_unref(bytes);g_object_unref(message);return response;
}
static void start(void)
{
    child=fork();CHECK(child>=0);if(!child){setenv("HARBOR_SERVER_TEST_IP_LIMIT","10000",1);execl(SERVER_BIN,SERVER_BIN,"--listen",address,"--data",folder,"--log-level","error",NULL);_exit(127);}
    for(int i=0;i<200;i++){int sock=socket(AF_INET,SOCK_STREAM,0);struct sockaddr_in addr={.sin_family=AF_INET,.sin_port=htons((uint16_t)atoi(strchr(address,':')+1))};inet_pton(AF_INET,"127.0.0.1",&addr.sin_addr);int result=connect(sock,(struct sockaddr *)&addr,sizeof addr);close(sock);if(!result)return;usleep(10000);}CHECK(false);
}
static void stop(void){if(child>0){kill(child,SIGTERM);waitpid(child,NULL,0);child=0;}}
typedef struct {char *account,*token,*state;uint8_t vk[32];} user;
static user registration(const char *email)
{
    user u={0};char *body=NULL,*words=NULL,*device=NULL;
    CHECK_EQ_INT(hb_sync_register_body(email,"team-test-password","team fixture","test",2,64*1024*1024,&body,&words,u.vk),HB_OK);
    char *response=request("POST","/v1/register",body,NULL,200);CHECK_EQ_INT(hb_sync_auth_resp_parse(response,&u.account,&device,&u.token),HB_OK);
    free(body);free(words);free(device);g_free(response);return u;
}
static void apply(user *u,const char *packet)
{char *state=NULL;CHECK_EQ_INT(hb_team_apply(u->state,u->vk,packet,&state),HB_OK);if(state){hb_secret_free(u->state);u->state=state;}}
static char *member(user *owner,const char *code,const char *role)
{
    cJSON *op=cJSON_CreateObject();cJSON_AddStringToObject(op,"op","member");cJSON_AddStringToObject(op,"request",code);cJSON_AddStringToObject(op,"role",role);
    char *json=cJSON_PrintUnformatted(op),*body=NULL;CHECK_EQ_INT(hb_team_prepare(owner->state,owner->vk,json,&body),HB_OK);free(json);cJSON_Delete(op);return body;
}
int main(void)
{
    hb_core_init();char temporary[]="/tmp/hb-server-team-XXXXXX";CHECK(mkdtemp(temporary));snprintf(folder,sizeof folder,"%s",temporary);
    int socket_fd=socket(AF_INET,SOCK_STREAM,0);struct sockaddr_in addr={.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};CHECK_EQ_INT(bind(socket_fd,(struct sockaddr *)&addr,sizeof addr),0);socklen_t length=sizeof addr;getsockname(socket_fd,(struct sockaddr *)&addr,&length);close(socket_fd);
    snprintf(address,sizeof address,"127.0.0.1:%u",ntohs(addr.sin_port));snprintf(base,sizeof base,"http://%s",address);http=soup_session_new();g_object_set(http,"timeout",10,NULL);start();atexit(stop);
    user a=registration("team-owner@example.test"),b=registration("team-editor@example.test"),c=registration("team-viewer@example.test");
    char *body=NULL,*response=NULL,*invite=NULL,*br=NULL,*cr=NULL,*info=NULL;
    CHECK_EQ_INT(hb_team_create(base,a.account,a.vk,"Team fixture",&a.state,&body),HB_OK);
    response=request("POST","/v1/teams",body,a.token,201);apply(&a,response);free(body);g_free(response);
    CHECK_EQ_INT(hb_team_info(a.state,&info),HB_OK);cJSON *metadata=cJSON_Parse(info);char *team=strdup(hb__team_str(metadata,"team"));cJSON_Delete(metadata);free(info);char *path=g_strconcat("/v1/teams/",team,NULL);
    response=request("GET",path,NULL,NULL,401);g_free(response);
    CHECK_EQ_INT(hb_team_invite(a.state,&invite),HB_OK);CHECK_EQ_INT(hb_team_join(base,b.account,b.vk,invite,&b.state,&br),HB_OK);CHECK_EQ_INT(hb_team_join(base,c.account,c.vk,invite,&c.state,&cr),HB_OK);
    response=request("GET",path,NULL,b.token,403);g_free(response);body=member(&a,br,"editor");
    char dbpath[600];snprintf(dbpath,sizeof dbpath,"%s/harbor-server.db",folder);sqlite3 *db=NULL;CHECK_EQ_INT(sqlite3_open(dbpath,&db),SQLITE_OK);char *sql=sqlite3_mprintf("CREATE TRIGGER fail_team_member BEFORE INSERT ON team_members WHEN new.account!='%q' BEGIN SELECT RAISE(ABORT,'fixture failure');END",a.account);CHECK_EQ_INT(sqlite3_exec(db,sql,NULL,NULL,NULL),SQLITE_OK);sqlite3_free(sql);
    response=request("PUT",path,body,a.token,500);g_free(response);response=request("GET",path,NULL,b.token,403);g_free(response);
    CHECK_EQ_INT(sqlite3_exec(db,"DROP TRIGGER fail_team_member",NULL,NULL,NULL),SQLITE_OK);
    response=request("PUT",path,body,a.token,200);apply(&a,response);apply(&b,response);g_free(response);free(body);
    body=member(&a,cr,"viewer");response=request("PUT",path,body,a.token,200);apply(&a,response);apply(&b,response);apply(&c,response);g_free(response);free(body);
    const char *put="{\"op\":\"put\",\"item\":{\"id\":\"ec47d9e4-805b-4336-bc5f-c7ff328e5ddb\",\"type\":\"cred\",\"data\":{\"name\":\"HTTP database\"},\"secret\":{\"password\":\"never-on-the-server-fixture\"}}}";
    CHECK_EQ_INT(hb_team_prepare(b.state,b.vk,put,&body),HB_OK);CHECK(!strstr(body,"never-on-the-server-fixture"));response=request("PUT",path,body,c.token,400);g_free(response);
    response=request("PUT",path,body,b.token,200);apply(&a,response);apply(&b,response);apply(&c,response);g_free(response);
    response=request("PUT",path,body,b.token,409);g_free(response);free(body);
    sql=sqlite3_mprintf("UPDATE accounts SET disabled=1 WHERE id='%q'",c.account);CHECK_EQ_INT(sqlite3_exec(db,sql,NULL,NULL,NULL),SQLITE_OK);sqlite3_free(sql);
    CHECK_EQ_INT(hb_team_prepare(b.state,b.vk,"{\"op\":\"rename\",\"name\":\"Disabled member does not freeze edits\"}",&body),HB_OK);
    response=request("PUT",path,body,b.token,200);apply(&a,response);apply(&b,response);apply(&c,response);g_free(response);free(body);
    sql=sqlite3_mprintf("UPDATE accounts SET disabled=0 WHERE id='%q'",c.account);CHECK_EQ_INT(sqlite3_exec(db,sql,NULL,NULL,NULL),SQLITE_OK);sqlite3_free(sql);
    cJSON *revoke=cJSON_CreateObject();cJSON_AddStringToObject(revoke,"op","revoke");cJSON_AddStringToObject(revoke,"account",c.account);char *op=cJSON_PrintUnformatted(revoke);cJSON_Delete(revoke);
    CHECK_EQ_INT(hb_team_prepare(a.state,a.vk,op,&body),HB_OK);free(op);response=request("PUT",path,body,b.token,400);g_free(response);
    response=request("PUT",path,body,a.token,200);apply(&a,response);apply(&b,response);char *denied=NULL;CHECK_EQ_INT(hb_team_apply(c.state,c.vk,response,&denied),HB_ERR_CRYPTO);CHECK(!denied);g_free(response);free(body);
    response=request("GET",path,NULL,c.token,403);g_free(response);response=request("GET","/v1/teams",NULL,c.token,200);CHECK(strstr(response,team)==NULL);g_free(response);
    sqlite3_stmt *st=NULL;CHECK_EQ_INT(sqlite3_prepare_v2(db,"SELECT packet FROM team_vaults",-1,&st,NULL),SQLITE_OK);CHECK_EQ_INT(sqlite3_step(st),SQLITE_ROW);const char *stored=(const char *)sqlite3_column_text(st,0);CHECK(!strstr(stored,"never-on-the-server-fixture"));CHECK(!strstr(stored,"HTTP database"));sqlite3_finalize(st);sqlite3_close(db);
    stop();start();response=request("GET",path,NULL,b.token,200);apply(&b,response);g_free(response);response=request("GET",path,NULL,c.token,403);g_free(response);
    response=request("DELETE",path,NULL,b.token,403);g_free(response);response=request("DELETE",path,NULL,a.token,200);g_free(response);response=request("GET",path,NULL,b.token,403);g_free(response);
    stop();g_object_unref(http);
    user *users[]={&a,&b,&c};for(int i=0;i<3;i++){free(users[i]->account);free(users[i]->token);hb_secret_free(users[i]->state);sodium_memzero(users[i]->vk,32);}
    free(invite);free(br);free(cr);free(team);g_free(path);char *files[]={"harbor-server.db","harbor-server.db-shm","harbor-server.db-wal","server.secret"};for(int i=0;i<4;i++){char p[600];snprintf(p,sizeof p,"%s/%s",folder,files[i]);unlink(p);}rmdir(folder);
    fprintf(stderr,"test_server_team: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
