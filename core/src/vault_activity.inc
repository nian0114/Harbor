/* Activity tables retain local integer UI identifiers. Only stable object UUIDs
 * cross devices, through the existing authenticated E2EE object envelope.
 * Included by vault.c to share its transaction and field-version machinery. */
static bool activity_type(const char *type)
{
    return !strcmp(type,"history") || !strcmp(type,"logs");
}

static hb_err activity_map_set(hb_vault *v,const char *type,int64_t row,
                               const char *id,const char *origin)
{
    sqlite3_stmt *st;
    if (sqlite3_prepare_v2(v->db,"INSERT INTO activity_map VALUES(?1,?2,?3,?4) ON CONFLICT(object_id) DO UPDATE SET row_id=excluded.row_id",-1,&st,NULL)!=SQLITE_OK) return HB_ERR_DB;
    sqlite3_bind_text(st,1,type,-1,SQLITE_TRANSIENT);sqlite3_bind_int64(st,2,row);
    sqlite3_bind_text(st,3,id,-1,SQLITE_TRANSIENT);sqlite3_bind_text(st,4,origin,-1,SQLITE_TRANSIENT);
    hb_err e=sqlite3_step(st)==SQLITE_DONE?HB_OK:HB_ERR_DB;sqlite3_finalize(st);return e;
}

static const char *const HISTORY_FIELDS[]={"ts","host_id","cmd"};
static const char *const LOG_FIELDS[]={"ts","user","host","host_id","proto","result","reason","duration_s","saved"};

/* The caller owns the transaction, including the preference and cursor when
 * preparing activity as part of a scope change. */
static hb_err activity_prepare_locked(hb_vault *v)
{
    const char *types[]={"history","logs"};
    for (size_t t=0;t<2;t++) {
        const char *type=types[t];char key[64],*on=NULL;
        snprintf(key,sizeof key,"sync.scope.%s",type);
        hb_err e=meta_get(v,key,&on);bool enabled=e==HB_OK && on && !strcmp(on,"1");free(on);
        if (e!=HB_OK && e!=HB_ERR_NOT_FOUND) return e;
        if (!enabled) continue;
        char *sql=sqlite3_mprintf("INSERT OR IGNORE INTO activity_dirty SELECT '%q',id FROM %s WHERE NOT EXISTS(SELECT 1 FROM activity_map WHERE type='%q' AND row_id=%s.id)",type,type,type,type);
        e=sql_exec(v,sql);sqlite3_free(sql);
        sqlite3_stmt *st=NULL;
        if (e==HB_OK && sqlite3_prepare_v2(v->db,"SELECT row_id FROM activity_dirty WHERE type=?1",-1,&st,NULL)!=SQLITE_OK) e=HB_ERR_DB;
        if (e==HB_OK) sqlite3_bind_text(st,1,type,-1,SQLITE_TRANSIENT);
        int step=SQLITE_DONE;
        while (e==HB_OK && (step=sqlite3_step(st))==SQLITE_ROW) {
            int64_t row=sqlite3_column_int64(st,0);
            sqlite3_stmt *map=NULL,*record=NULL;
            char id[37],origin[37];id[0]=0;snprintf(origin,sizeof origin,"%s",v->device_id);
            if (sqlite3_prepare_v2(v->db,"SELECT object_id,origin FROM activity_map WHERE type=?1 AND row_id=?2",-1,&map,NULL)!=SQLITE_OK) { e=HB_ERR_DB;break; }
            sqlite3_bind_text(map,1,type,-1,SQLITE_TRANSIENT);sqlite3_bind_int64(map,2,row);
            int ms=sqlite3_step(map);
            if (ms==SQLITE_ROW) { snprintf(id,sizeof id,"%s",sqlite3_column_text(map,0));snprintf(origin,sizeof origin,"%s",sqlite3_column_text(map,1)); }
            else if (ms!=SQLITE_DONE) e=HB_ERR_DB;
            sqlite3_finalize(map);
            sql=sqlite3_mprintf(t==0?"SELECT ts,host_id,cmd FROM history WHERE id=%lld":"SELECT ts,user,host,host_id,proto,result,reason,duration_s,saved FROM logs WHERE id=%lld",(long long)row);
            if (e==HB_OK && sqlite3_prepare_v2(v->db,sql,-1,&record,NULL)!=SQLITE_OK) e=HB_ERR_DB;
            sqlite3_free(sql);
            if (e!=HB_OK) break;
            int rs=sqlite3_step(record);
            if (rs==SQLITE_ROW) {
                if (!id[0]) { hb_uuid(id);e=activity_map_set(v,type,row,id,origin); }
                hb_obj *o=hb_obj_new_with_id(type,id);
                if (!o) e=HB_ERR_NOMEM;
                else {
                    const char *const *fields=t==0?HISTORY_FIELDS:LOG_FIELDS;
                    size_t n=t==0?3:9;
                    for (size_t c=0;c<n;c++) {
                        if (c==0 || (t==1 && c>=7)) hb_obj_set_int(o,fields[c],sqlite3_column_int64(record,(int)c));
                        else hb_obj_set_str(o,fields[c],(const char *)sqlite3_column_text(record,(int)c));
                    }
                    hb_obj_set_str(o,"source_device",origin);
                    if (e==HB_OK) e=put_locked(v,o,NULL);
                    hb_obj_free(o);
                }
            } else if (rs==SQLITE_DONE) {
                if (id[0]) { e=set_tombstone(v,id,1);if(e==HB_ERR_NOT_FOUND)e=HB_OK; }
            } else e=HB_ERR_DB;
            sqlite3_finalize(record);
        }
        if (step!=SQLITE_DONE && e==HB_OK) e=HB_ERR_DB;
        sqlite3_finalize(st);
        if (e==HB_OK) {
            sql=sqlite3_mprintf("DELETE FROM activity_dirty WHERE type='%q'",type);e=sql_exec(v,sql);sqlite3_free(sql);
        }
        if (e!=HB_OK) return e;
    }
    return HB_OK;
}

hb_err hb__vault_activity_prepare(hb_vault *v)
{
    if (!v) return HB_ERR_INVALID;
    hb_err e = txn_begin(v);
    if (e != HB_OK) return e;
    uint64_t counter = v->counter;
    e = activity_prepare_locked(v);
    if (e == HB_OK) e = txn_commit(v);
    if (e != HB_OK) {
        txn_rollback(v);
        v->counter = counter;
    }
    return e;
}

hb_err hb__vault_scope_set(hb_vault *v, const char *scope, bool on)
{
    hb_err e = txn_begin(v);
    if (e != HB_OK) return e;
    uint64_t counter = v->counter;
    char key[64], *value = NULL;
    bool was = !activity_type(scope);
    snprintf(key, sizeof key, "sync.scope.%s", scope);
    e = meta_get(v, key, &value);
    if (e == HB_OK && value) was = strcmp(value, "0") != 0;
    free(value);
    if (e == HB_ERR_NOT_FOUND) e = HB_OK;

    /* Capture opted-in edits before disabling; later local-only deletions must
     * not be mistaken for cloud tombstones when capture is enabled again. */
    if (e == HB_OK && was && !on) e = activity_prepare_locked(v);
    if (e == HB_OK) e = meta_set(v, key, on ? "1" : "0");
    if (e == HB_OK && on && !was) {
        e = activity_prepare_locked(v);
        if (e == HB_OK) e = meta_set(v, "sync.cursor", "0");
    }
    if (e == HB_OK) e = txn_commit(v);
    if (e != HB_OK) {
        txn_rollback(v);
        v->counter = counter;
    }
    return e;
}

/* Called inside the same transaction as hb__vault_apply. Trigger suppression is
 * transactional too: a projection failure cannot leave a half-applied object. */
static hb_err activity_project(hb_vault *v,const char *id,const char *type,
                               const char *json,int tomb)
{
    cJSON *data=cJSON_Parse(json);
    if (!cJSON_IsObject(data)) { cJSON_Delete(data);return HB_ERR_INVALID; }
    const char *const *fields=!strcmp(type,"history")?HISTORY_FIELDS:LOG_FIELDS;
    int count=!strcmp(type,"history")?3:9;
    cJSON *origin=cJSON_GetObjectItemCaseSensitive(data,"source_device");
    if (!tomb && (!cJSON_IsString(origin) || strlen(origin->valuestring)!=36)) { cJSON_Delete(data);return HB_ERR_INVALID; }
    for (int i=0;!tomb && i<count;i++) {
        cJSON *x=cJSON_GetObjectItemCaseSensitive(data,fields[i]);
        bool number=i==0 || (count==9 && i>=7);
        if (number?(!cJSON_IsNumber(x) || x->valuedouble < -9007199254740991.0 || x->valuedouble > 9007199254740991.0):(x && !cJSON_IsNull(x) && !cJSON_IsString(x))) { cJSON_Delete(data);return HB_ERR_INVALID; }
        if (!number && cJSON_IsString(x) && strlen(x->valuestring)>8192) { cJSON_Delete(data);return HB_ERR_INVALID; }
    }
    sqlite3_stmt *st=NULL;hb_err e=HB_OK;int64_t row=0;
    if (sqlite3_prepare_v2(v->db,"SELECT row_id FROM activity_map WHERE object_id=?1 AND type=?2",-1,&st,NULL)!=SQLITE_OK) e=HB_ERR_DB;
    if (e==HB_OK) {
        sqlite3_bind_text(st,1,id,-1,SQLITE_TRANSIENT);sqlite3_bind_text(st,2,type,-1,SQLITE_TRANSIENT);
        int rc=sqlite3_step(st);if(rc==SQLITE_ROW)row=sqlite3_column_int64(st,0);else if(rc!=SQLITE_DONE)e=HB_ERR_DB;
    }
    sqlite3_finalize(st);st=NULL;
    if (e==HB_OK) e=meta_set(v,"activity.applying","1");
    bool expired=false;
    if (!tomb && count==9) {
        char *cutoff=NULL;
        if (meta_get(v,"activity.logs_cutoff",&cutoff)==HB_OK && cutoff)
            expired=cJSON_GetObjectItemCaseSensitive(data,"ts")->valuedouble<strtoll(cutoff,NULL,10);
        free(cutoff);
    }
    if (e==HB_OK && (tomb || expired)) {
        if (row) {
            char *sql=sqlite3_mprintf("DELETE FROM %s WHERE id=%lld",type,(long long)row);e=sql_exec(v,sql);sqlite3_free(sql);
        }
    } else if (e==HB_OK) {
        const char *sql=count==3?
            "INSERT INTO history(id,ts,host_id,cmd) VALUES(?1,?2,?3,?4) ON CONFLICT(id) DO UPDATE SET ts=excluded.ts,host_id=excluded.host_id,cmd=excluded.cmd":
            "INSERT INTO logs(id,ts,user,host,host_id,proto,result,reason,duration_s,saved) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10) ON CONFLICT(id) DO UPDATE SET ts=excluded.ts,user=excluded.user,host=excluded.host,host_id=excluded.host_id,proto=excluded.proto,result=excluded.result,reason=excluded.reason,duration_s=excluded.duration_s,saved=excluded.saved";
        if (sqlite3_prepare_v2(v->db,sql,-1,&st,NULL)!=SQLITE_OK) e=HB_ERR_DB;
        else {
            if(row)sqlite3_bind_int64(st,1,row);else sqlite3_bind_null(st,1);
            for (int i=0;i<count;i++) {
                cJSON *x=cJSON_GetObjectItemCaseSensitive(data,fields[i]);
                if(cJSON_IsNumber(x))sqlite3_bind_int64(st,i+2,(int64_t)x->valuedouble);
                else if(cJSON_IsString(x))sqlite3_bind_text(st,i+2,x->valuestring,-1,SQLITE_TRANSIENT);
                else sqlite3_bind_null(st,i+2);
            }
            if (sqlite3_step(st)!=SQLITE_DONE)e=HB_ERR_DB;
            else if(!row)row=sqlite3_last_insert_rowid(v->db);
        }
        sqlite3_finalize(st);st=NULL;
        if(e==HB_OK)e=activity_map_set(v,type,row,id,origin->valuestring);
    }
    if (e==HB_OK)e=hb__vault_meta_del(v,"activity.applying");
    cJSON_Delete(data);return e;
}

static hb_err activity_purge(hb_vault *v,const char *type)
{
    hb_err e=txn_begin(v);if(e!=HB_OK)return e;
    e=meta_set(v,"activity.applying","1");
    char *sql=sqlite3_mprintf("DELETE FROM %s;DELETE FROM activity_map WHERE type='%q';DELETE FROM activity_dirty WHERE type='%q';DELETE FROM objects WHERE type='%q'",type,type,type,type);
    if(e==HB_OK)e=sql_exec(v,sql);sqlite3_free(sql);
    if(e==HB_OK)e=hb__vault_meta_del(v,"activity.applying");
    if(e==HB_OK)e=txn_commit(v);
    if(e!=HB_OK)txn_rollback(v);
    return e;
}

bool hb_vault_activity_has_data(hb_vault *v,const char *type)
{
    if(!v || !type || !activity_type(type))return false;
    char *sql=sqlite3_mprintf("SELECT 1 FROM %s LIMIT 1",type);sqlite3_stmt *st=NULL;
    bool found=sqlite3_prepare_v2(v->db,sql,-1,&st,NULL)==SQLITE_OK && sqlite3_step(st)==SQLITE_ROW;
    sqlite3_finalize(st);sqlite3_free(sql);return found;
}
