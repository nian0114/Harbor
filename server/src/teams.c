/* Team metadata and encrypted snapshots. Authoritative roster/key rotation and
 * document replacement commit in one transaction under an exact revision CAS. */
#include "srv.h"
#include "../../core/src/team_wire.h"
#include <string.h>
#include <stdlib.h>

static sqlite3_stmt *prepare(sqlite3 *db,const char *sql)
{ sqlite3_stmt *s=NULL;if(sqlite3_prepare_v2(db,sql,-1,&s,NULL)!=SQLITE_OK)return NULL;return s; }
static void database_error(SoupServerMessage *msg)
{ hbu_error(msg,500,"server_error","team database operation failed",NULL); }
static bool execute(sqlite3_stmt *statement)
{ bool ok=statement&&sqlite3_step(statement)==SQLITE_DONE;sqlite3_finalize(statement);return ok; }
static bool member(sqlite3 *db,const char *team,const char *account,char **role)
{
    sqlite3_stmt *s=prepare(db,"SELECT role FROM team_members WHERE team=? AND account=?");if(!s)return false;
    sqlite3_bind_text(s,1,team,-1,SQLITE_TRANSIENT);sqlite3_bind_text(s,2,account,-1,SQLITE_TRANSIENT);
    bool found=sqlite3_step(s)==SQLITE_ROW;if(found&&role)*role=g_strdup((const char *)sqlite3_column_text(s,0));sqlite3_finalize(s);return found;
}
static void get_team(hb_srv *srv,SoupServerMessage *msg,const char *team,const char *account)
{
    if(!member(srv->db,team,account,NULL)){hbu_error(msg,403,"team_access_denied","team access is unavailable",NULL);return;}
    sqlite3_stmt *s=prepare(srv->db,"SELECT packet FROM team_vaults WHERE id=?");if(!s){database_error(msg);return;}
    sqlite3_bind_text(s,1,team,-1,SQLITE_TRANSIENT);int rc=sqlite3_step(s);
    if(rc==SQLITE_ROW)hbu_respond_json(msg,200,(const char *)sqlite3_column_text(s,0));else database_error(msg);sqlite3_finalize(s);
}
static void list_teams(hb_srv *srv,SoupServerMessage *msg,const char *account)
{
    sqlite3_stmt *s=prepare(srv->db,"SELECT t.id,t.owner,t.revision,t.epoch,m.role FROM team_vaults t JOIN team_members m ON t.id=m.team WHERE m.account=? ORDER BY t.id LIMIT 501");
    if(!s){database_error(msg);return;}sqlite3_bind_text(s,1,account,-1,SQLITE_TRANSIENT);
    cJSON *root=cJSON_CreateObject(),*items=cJSON_AddArrayToObject(root,"teams");int rc,count=0;
    while((rc=sqlite3_step(s))==SQLITE_ROW){
        if(++count>500){rc=SQLITE_TOOBIG;break;}
        cJSON *item=cJSON_CreateObject();cJSON_AddStringToObject(item,"id",(const char *)sqlite3_column_text(s,0));cJSON_AddStringToObject(item,"owner",(const char *)sqlite3_column_text(s,1));
        cJSON_AddNumberToObject(item,"revision",(double)sqlite3_column_int64(s,2));cJSON_AddNumberToObject(item,"epoch",(double)sqlite3_column_int64(s,3));cJSON_AddStringToObject(item,"role",(const char *)sqlite3_column_text(s,4));cJSON_AddItemToArray(items,item);
    }
    sqlite3_finalize(s);char *json=rc==SQLITE_DONE?cJSON_PrintUnformatted(root):NULL;
    if(json)hbu_respond_json(msg,200,json);else database_error(msg);free(json);cJSON_Delete(root);
}
static void put_team(hb_srv *srv,SoupServerMessage *msg,const char *path_team,const char *account,bool creating)
{
    GBytes *bytes=soup_message_body_flatten(soup_server_message_get_request_body(msg));gsize size_in=0;
    const char *data=g_bytes_get_data(bytes,&size_in);
    char *json=data&&size_in<=HB_TEAM_PACKET_MAX&&!memchr(data,0,size_in)?g_strndup(data,size_in):NULL;
    cJSON *input=hb__team_json(json,HB_TEAM_PACKET_MAX);g_free(json);g_bytes_unref(bytes);
    if(!input){hbu_error(msg,400,"bad_request","invalid team snapshot",NULL);return;}
    int64_t base=hb__team_num(input,"base");const char *initial_key=hb__team_str(input,"owner_key");
    size_t size=0;uint8_t *encoded=hb__team_unb64(hb__team_str(input,"manifest"),128*1024,&size);cJSON *manifest=encoded?hb__team_json((char *)encoded,128*1024):NULL;
    const char *team=path_team?path_team:hb__team_str(manifest,"team");char *team_copy=team?g_strdup(team):NULL;sodium_free(encoded);cJSON_Delete(manifest);
    if(!hb__team_uuid(team_copy)||base<0||(creating&&base!=0)){hbu_error(msg,400,"bad_request","invalid team identity or revision",NULL);goto done;}
    if(sqlite3_exec(srv->db,"BEGIN IMMEDIATE",NULL,NULL,NULL)!=SQLITE_OK){database_error(msg);goto done;}
    bool transaction=true;char *owner=NULL,*owner_key=NULL,*previous_packet=NULL;int64_t revision=0,epoch=0;sqlite3_stmt *s=prepare(srv->db,"SELECT owner,owner_key,revision,epoch,packet FROM team_vaults WHERE id=?");
    if(!s)goto db_fail;sqlite3_bind_text(s,1,team_copy,-1,SQLITE_TRANSIENT);int rc=sqlite3_step(s);
    if(rc==SQLITE_ROW){owner=g_strdup((const char *)sqlite3_column_text(s,0));owner_key=g_strdup((const char *)sqlite3_column_text(s,1));revision=sqlite3_column_int64(s,2);epoch=sqlite3_column_int64(s,3);previous_packet=g_strdup((const char *)sqlite3_column_text(s,4));}
    sqlite3_finalize(s);s=NULL;if(rc!=SQLITE_ROW&&rc!=SQLITE_DONE)goto db_fail;
    if(creating&&owner){hbu_error(msg,409,"team_conflict","team already exists",NULL);goto rollback;}
    if(!creating&&(!owner||!member(srv->db,team_copy,account,NULL))){hbu_error(msg,403,"team_access_denied","team access is unavailable",NULL);goto rollback;}
    if(base!=revision){hbu_error(msg,409,"team_conflict","refresh the team before writing",NULL);goto rollback;}
    char *packet=cJSON_PrintUnformatted(input);hb_team_wire wire={0},previous={0};
    hb_err valid=packet?hb__team_wire_parse(packet,team_copy,owner_key?owner_key:initial_key,&wire):HB_ERR_NOMEM;
    if(valid!=HB_OK||strcmp(account,wire.writer?wire.writer:"")||(owner&&strcmp(owner,wire.owner))||wire.revision!=base+1){free(packet);hb__team_wire_clear(&wire);hbu_error(msg,400,"invalid_team_signature","invalid signed team snapshot",NULL);goto rollback;}
    bool roster_changed=true;
    if(previous_packet){
        if(hb__team_wire_parse(previous_packet,team_copy,owner_key,&previous)!=HB_OK){free(packet);hb__team_wire_clear(&wire);goto db_fail;}
        roster_changed=strcmp(previous.manifest_bytes,wire.manifest_bytes)!=0;
    }
    if((creating&&(strcmp(account,wire.owner)||wire.epoch!=1))||
       (!creating&&(roster_changed?(strcmp(account,owner)||wire.epoch!=epoch+1):wire.epoch!=epoch))){
        free(packet);hb__team_wire_clear(&wire);hb__team_wire_clear(&previous);hbu_error(msg,403,"team_permission_denied","only the owner may change membership",NULL);goto rollback;
    }
    if(!creating){
        cJSON *actor=hb__team_member(previous.manifest,account);const char *role=hb__team_str(actor,"role");
        if(!role||!strcmp(role,"viewer")){free(packet);hb__team_wire_clear(&wire);hb__team_wire_clear(&previous);hbu_error(msg,403,"team_permission_denied","read-only team member",NULL);goto rollback;}
    }
    cJSON *entry;bool accounts_ok=true;
    cJSON_ArrayForEach(entry,cJSON_GetObjectItemCaseSensitive(wire.manifest,"members")){
        /* Disabling another existing member must not block every editor.
         * Authentication already denies that account; new grants still need
         * an available account. Revocation/rekey remains the owner's action. */
        if(previous.manifest&&hb__team_member(previous.manifest,hb__team_str(entry,"id")))continue;
        HbAcct *acct=NULL;int found=hbd_acct_by_id(srv->db,hb__team_str(entry,"id"),&acct);
        bool usable=found==0&&acct&&!acct->disabled;hbd_acct_free(acct);if(!usable){accounts_ok=false;break;}
    }
    if(!accounts_ok){free(packet);hb__team_wire_clear(&wire);hb__team_wire_clear(&previous);hbu_error(msg,400,"invalid_team_member","a member account is unavailable",NULL);goto rollback;}
    if(creating){
        s=prepare(srv->db,"SELECT COUNT(*) FROM team_vaults WHERE owner=?");if(!s){free(packet);hb__team_wire_clear(&wire);hb__team_wire_clear(&previous);goto db_fail;}
        sqlite3_bind_text(s,1,account,-1,SQLITE_TRANSIENT);bool quota=sqlite3_step(s)==SQLITE_ROW&&sqlite3_column_int(s,0)<100;sqlite3_finalize(s);s=NULL;
        if(!quota){free(packet);hb__team_wire_clear(&wire);hb__team_wire_clear(&previous);hbu_error(msg,429,"team_limit","team limit reached",NULL);goto rollback;}
    }
    s=prepare(srv->db,"INSERT INTO team_vaults(id,owner,owner_key,revision,epoch,packet) VALUES(?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET revision=excluded.revision,epoch=excluded.epoch,packet=excluded.packet");
    if(s){sqlite3_bind_text(s,1,team_copy,-1,SQLITE_TRANSIENT);sqlite3_bind_text(s,2,wire.owner,-1,SQLITE_TRANSIENT);sqlite3_bind_text(s,3,owner_key?owner_key:initial_key,-1,SQLITE_TRANSIENT);sqlite3_bind_int64(s,4,wire.revision);sqlite3_bind_int64(s,5,wire.epoch);sqlite3_bind_text(s,6,packet,-1,SQLITE_TRANSIENT);}
    bool ok=execute(s);s=NULL;
    if(ok){s=prepare(srv->db,"DELETE FROM team_members WHERE team=?");if(s)sqlite3_bind_text(s,1,team_copy,-1,SQLITE_TRANSIENT);ok=execute(s);s=NULL;}
    cJSON_ArrayForEach(entry,cJSON_GetObjectItemCaseSensitive(wire.manifest,"members")){
        if(!ok)break;s=prepare(srv->db,"INSERT INTO team_members(team,account,role) VALUES(?,?,?)");
        if(s){sqlite3_bind_text(s,1,team_copy,-1,SQLITE_TRANSIENT);sqlite3_bind_text(s,2,hb__team_str(entry,"id"),-1,SQLITE_TRANSIENT);sqlite3_bind_text(s,3,hb__team_str(entry,"role"),-1,SQLITE_TRANSIENT);}ok=execute(s);s=NULL;
    }
    if(ok)ok=sqlite3_exec(srv->db,"COMMIT",NULL,NULL,NULL)==SQLITE_OK;
    if(ok){transaction=false;hbu_respond_json(msg,creating?201:200,packet);}else database_error(msg);
    free(packet);hb__team_wire_clear(&wire);hb__team_wire_clear(&previous);goto rollback;
db_fail:database_error(msg);
rollback:
    if(transaction)sqlite3_exec(srv->db,"ROLLBACK",NULL,NULL,NULL);
    g_free(owner);g_free(owner_key);g_free(previous_packet);
done:g_free(team_copy);cJSON_Delete(input);
}
static void delete_team(hb_srv *srv,SoupServerMessage *msg,const char *team,const char *account)
{
    if(sqlite3_exec(srv->db,"BEGIN IMMEDIATE",NULL,NULL,NULL)!=SQLITE_OK){database_error(msg);return;}
    sqlite3_stmt *s=prepare(srv->db,"SELECT owner FROM team_vaults WHERE id=?");
    if(!s){sqlite3_exec(srv->db,"ROLLBACK",NULL,NULL,NULL);database_error(msg);return;}
    sqlite3_bind_text(s,1,team,-1,SQLITE_TRANSIENT);bool owner=sqlite3_step(s)==SQLITE_ROW&&!strcmp(account,(const char *)sqlite3_column_text(s,0));sqlite3_finalize(s);
    if(!owner){sqlite3_exec(srv->db,"ROLLBACK",NULL,NULL,NULL);hbu_error(msg,403,"team_permission_denied","only the owner may delete a team",NULL);return;}
    s=prepare(srv->db,"DELETE FROM team_members WHERE team=?");if(s)sqlite3_bind_text(s,1,team,-1,SQLITE_TRANSIENT);bool ok=execute(s);
    if(ok){s=prepare(srv->db,"DELETE FROM team_vaults WHERE id=? AND owner=?");if(s){sqlite3_bind_text(s,1,team,-1,SQLITE_TRANSIENT);sqlite3_bind_text(s,2,account,-1,SQLITE_TRANSIENT);}ok=execute(s);}
    if(ok)ok=sqlite3_exec(srv->db,"COMMIT",NULL,NULL,NULL)==SQLITE_OK;
    if(ok)hbu_respond_json(msg,200,"{\"deleted\":true}");else {sqlite3_exec(srv->db,"ROLLBACK",NULL,NULL,NULL);database_error(msg);}
}
void hb_team_route(hb_srv *srv,SoupServerMessage *msg,const char *path,GHashTable *query)
{
    (void)query;char *account=NULL,*device=NULL;if(!hb_auth_check(srv,msg,&account,&device))return;
    const char *method=soup_server_message_get_method(msg),*team=NULL;
    if(!strcmp(path,"/v1/teams")){
        if(!strcmp(method,"GET"))list_teams(srv,msg,account);
        else if(!strcmp(method,"POST"))put_team(srv,msg,NULL,account,true);
        else hbu_error(msg,405,"method_not_allowed","unsupported team method",NULL);
    }else if(g_str_has_prefix(path,"/v1/teams/")&&hb__team_uuid(team=path+10)){
        if(!strcmp(method,"GET"))get_team(srv,msg,team,account);
        else if(!strcmp(method,"PUT"))put_team(srv,msg,team,account,false);
        else if(!strcmp(method,"DELETE"))delete_team(srv,msg,team,account);
        else hbu_error(msg,405,"method_not_allowed","unsupported team method",NULL);
    }else hbu_error(msg,404,"not_found","unknown team route",NULL);
    g_free(account);g_free(device);
}
