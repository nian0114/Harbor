#include "hb-ssh-agent.h"
#include "hb-agent-backend.h"
#include "hb-store.h"
#include "hb-sync.h"
#include <errno.h>
#include "hb-dialogs.h"
#include <harbor/keys.h>
#include <json-glib/json-glib.h>
#include <glib/gi18n.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <string.h>

typedef struct {char *id,*name,*secret,*passphrase,*fingerprint;gboolean confirm;} AgentKey;
typedef struct {
    HbStore *store;GMutex mutex;
    HbAgentBackend *backend;
    GPtrArray *ids;GHashTable *fingerprints;
    gboolean enabled,busy,stopping,reload_pending;
    gint generation;guint exported;
    char *sign_token,*import_token,*import_name,*import_passphrase,*last_error,*account_identity;
    guint import_attempt;
    GtkWidget *status_label;AdwDialog *dialog;
} AgentService;
static AgentService service;
static gboolean initialized;
static void reload_service(void);
static void wipe(char *value) { if(value){volatile char *p=value;size_t n=strlen(value);while(n--)*p++=0;g_free(value);} }
static void key_free(gpointer data)
{AgentKey *key=data;g_free(key->id);g_free(key->name);wipe(key->secret);wipe(key->passphrase);g_free(key->fingerprint);g_free(key);}
static char *random_token(void)
{char *a=g_uuid_string_random(),*b=g_uuid_string_random(),*token=g_strconcat(a,b,NULL);g_free(a);g_free(b);return token;}
static void update_status(void)
{
    if(!service.status_label)return;
    char *text=service.last_error?g_strdup(service.last_error):service.busy?g_strdup(_("正在加载所选密钥…")):
        service.backend&&service.enabled?g_strdup_printf(_("SSH Agent 已启动，已加载 %u 个软件密钥"),service.exported):g_strdup(_("SSH Agent 已关闭"));
    gtk_label_set_text(GTK_LABEL(service.status_label),text);g_free(text);
}
static gboolean safe_config(const char *path)
{
    struct stat info;
    if(lstat(path,&info))return errno==ENOENT;
    return S_ISREG(info.st_mode)&&info.st_uid==geteuid()&&info.st_nlink==1&&!(info.st_mode&0077)&&info.st_size<=65536;
}
static char *config_path(void) { return g_build_filename(hb_store_data_dir(service.store),"ssh-agent.json",NULL); }
static gboolean save_config(GError **error)
{
    char *path=config_path();if(!safe_config(path)){g_free(path);g_set_error_literal(error,G_IO_ERROR,G_IO_ERROR_PERMISSION_DENIED,_("SSH Agent 配置文件权限不安全"));return FALSE;}
    JsonBuilder *builder=json_builder_new();json_builder_begin_object(builder);
    json_builder_set_member_name(builder,"enabled");json_builder_add_boolean_value(builder,service.enabled);
    json_builder_set_member_name(builder,"keyIDs");json_builder_begin_array(builder);
    for(guint i=0;i<service.ids->len;i++)json_builder_add_string_value(builder,g_ptr_array_index(service.ids,i));
    json_builder_end_array(builder);json_builder_end_object(builder);
    JsonNode *root=json_builder_get_root(builder);JsonGenerator *generator=json_generator_new();json_generator_set_root(generator,root);
    char *json=json_generator_to_data(generator,NULL);
    gboolean ok=g_file_set_contents_full(path,json,-1,G_FILE_SET_CONTENTS_CONSISTENT|G_FILE_SET_CONTENTS_DURABLE,0600,error);
    if(ok&&chmod(path,0600))ok=FALSE;
    g_free(json);g_free(path);json_node_free(root);g_object_unref(builder);g_object_unref(generator);return ok;
}
static void load_config(void)
{
    char *path=config_path(),*data=NULL;gsize length=0;
    if(!safe_config(path)){service.last_error=g_strdup(_("SSH Agent 配置文件权限不安全"));g_free(path);return;}
    if(!g_file_get_contents(path,&data,&length,NULL)){g_free(path);return;}g_free(path);
    JsonParser *parser=json_parser_new();
    if(length>65536||!json_parser_load_from_data(parser,data,length,NULL)||!JSON_NODE_HOLDS_OBJECT(json_parser_get_root(parser)))goto bad;
    JsonObject *object=json_node_get_object(json_parser_get_root(parser));
    JsonNode *enabled=json_object_get_member(object,"enabled"),*keys=json_object_get_member(object,"keyIDs");
    if(!enabled||json_node_get_value_type(enabled)!=G_TYPE_BOOLEAN||!keys||!JSON_NODE_HOLDS_ARRAY(keys))goto bad;
    JsonArray *array=json_node_get_array(keys);if(json_array_get_length(array)>500)goto bad;
    for(guint i=0;i<json_array_get_length(array);i++){
        JsonNode *node=json_array_get_element(array,i);
        if(json_node_get_value_type(node)!=G_TYPE_STRING)goto bad;
        const char *id=json_node_get_string(node);if(!id||!*id||strlen(id)>128)goto bad;
        if(!g_ptr_array_find_with_equal_func(service.ids,id,(GEqualFunc)g_str_equal,NULL))g_ptr_array_add(service.ids,g_strdup(id));
    }
    service.enabled=json_node_get_boolean(enabled);goto done;
bad:
    service.enabled=FALSE;g_ptr_array_set_size(service.ids,0);service.last_error=g_strdup(_("SSH Agent 配置无效，请重新选择密钥"));
done:
    g_object_unref(parser);g_free(data);
}

typedef struct {
    gatomicrefcount references;GMutex mutex;GCond condition;
    gboolean done,signing;gint generation;
    char *name,*fingerprint,*reply;
    GCancellable *cancel;AdwDialog *dialog;
} Prompt;
static Prompt *prompt_ref(Prompt *prompt) { g_atomic_ref_count_inc(&prompt->references);return prompt; }
static void prompt_unref(gpointer data)
{
    Prompt *prompt=data;if(!g_atomic_ref_count_dec(&prompt->references))return;
    g_mutex_clear(&prompt->mutex);g_cond_clear(&prompt->condition);g_clear_object(&prompt->cancel);
    g_free(prompt->name);g_free(prompt->fingerprint);wipe(prompt->reply);g_free(prompt);
}
static void prompt_finish(Prompt *prompt,const char *reply)
{
    g_mutex_lock(&prompt->mutex);
    if(!prompt->done){
        prompt->done=TRUE;
        if(!g_cancellable_is_cancelled(prompt->cancel)&&prompt->generation==g_atomic_int_get(&service.generation))prompt->reply=g_strdup(reply);
        g_cond_signal(&prompt->condition);
    }
    g_mutex_unlock(&prompt->mutex);
}
static void prompt_secret(const char *secret,gboolean remember,gpointer data)
{(void)remember;Prompt *prompt=data;prompt_finish(prompt,secret);prompt->dialog=NULL;prompt_unref(prompt);}
static void prompt_confirmation(gboolean accepted,gpointer data)
{Prompt *prompt=data;prompt_finish(prompt,accepted?"yes":NULL);prompt->dialog=NULL;prompt_unref(prompt);}
static gboolean show_prompt(gpointer data)
{
    Prompt *prompt=data;
    g_mutex_lock(&prompt->mutex);gboolean done=prompt->done;g_mutex_unlock(&prompt->mutex);
    if(done||g_cancellable_is_cancelled(prompt->cancel)||prompt->generation!=g_atomic_int_get(&service.generation)){prompt_finish(prompt,NULL);return G_SOURCE_REMOVE;}
    GApplication *application=g_application_get_default();GtkWindow *parent=NULL;
    if(GTK_IS_APPLICATION(application)){
        parent=gtk_application_get_active_window(GTK_APPLICATION(application));
        if(!parent){GList *windows=gtk_application_get_windows(GTK_APPLICATION(application));if(windows)parent=windows->data;}
    }
    if(!parent){prompt_finish(prompt,NULL);return G_SOURCE_REMOVE;}
    gtk_window_present(parent);
    if(prompt->signing){
        char *name=g_markup_escape_text(prompt->name,-1),*fingerprint=g_markup_escape_text(prompt->fingerprint,-1);
        char *text=g_strdup_printf(_("允许本机 SSH Agent 使用密钥“%s”进行一次签名？\n%s"),name,fingerprint);
        prompt->dialog=hb_dialog_confirm(GTK_WIDGET(parent),_("SSH Agent 签名确认"),text,_("允许一次"),FALSE,prompt_confirmation,prompt_ref(prompt));
        g_free(name);g_free(fingerprint);g_free(text);
    } else {
        char *text=g_strdup_printf(_("请输入 SSH Agent 所选密钥“%s”的口令"),prompt->name);
        prompt->dialog=hb_dialog_password(parent,text,TRUE,FALSE,FALSE,prompt_secret,prompt_ref(prompt));g_free(text);
    }
    return G_SOURCE_REMOVE;
}
static gboolean close_prompt(gpointer data)
{Prompt *prompt=data;if(prompt->dialog)adw_dialog_force_close(prompt->dialog);return G_SOURCE_REMOVE;}
static char *ask(gint generation,const char *name,const char *fingerprint,gboolean signing,GCancellable *cancel)
{
    Prompt *prompt=g_new0(Prompt,1);g_atomic_ref_count_init(&prompt->references);g_mutex_init(&prompt->mutex);g_cond_init(&prompt->condition);
    prompt->generation=generation;prompt->name=g_strdup(name?name:"");prompt->fingerprint=g_strdup(fingerprint?fingerprint:"");
    prompt->signing=signing;prompt->cancel=g_object_ref(cancel);
    g_main_context_invoke_full(NULL,G_PRIORITY_DEFAULT,show_prompt,prompt_ref(prompt),prompt_unref);
    gint64 deadline=g_get_monotonic_time()+90*G_USEC_PER_SEC;
    g_mutex_lock(&prompt->mutex);
    while(!prompt->done&&!g_cancellable_is_cancelled(cancel)&&generation==g_atomic_int_get(&service.generation)&&g_get_monotonic_time()<deadline)
        g_cond_wait_until(&prompt->condition,&prompt->mutex,g_get_monotonic_time()+50000);
    prompt->done=TRUE;char *reply=prompt->reply;prompt->reply=NULL;g_mutex_unlock(&prompt->mutex);
    if(g_cancellable_is_cancelled(cancel)||generation!=g_atomic_int_get(&service.generation)){wipe(reply);reply=NULL;}
    g_main_context_invoke_full(NULL,G_PRIORITY_DEFAULT,close_prompt,prompt_ref(prompt),prompt_unref);
    prompt_unref(prompt);return reply;
}
static char *fingerprint(const char *prompt)
{
    GRegex *regex=g_regex_new("(?m)^Key fingerprint (SHA256:[A-Za-z0-9+/]{43})\\.?[ \\t\\r]*$",0,0,NULL);
    GMatchInfo *match=NULL;char *result=NULL;g_regex_match(regex,prompt,0,&match);
    while(g_match_info_matches(match)){g_free(result);result=g_match_info_fetch(match,1);g_match_info_next(match,NULL);}
    g_match_info_free(match);g_regex_unref(regex);return result;
}
static char *authorize(const char *token,const char *text,gboolean signing,GCancellable *cancel,gpointer data)
{
    (void)data;gint generation=g_atomic_int_get(&service.generation);char *name=NULL,*fp=NULL,*automatic=NULL;
    g_mutex_lock(&service.mutex);
    if(signing&&g_strcmp0(token,service.sign_token)==0){
        fp=fingerprint(text);if(fp)name=g_strdup(g_hash_table_lookup(service.fingerprints,fp));
    } else if(!signing&&g_strcmp0(token,service.import_token)==0){
        name=g_strdup(service.import_name);
        if(service.import_attempt++==0&&service.import_passphrase)automatic=g_strdup(service.import_passphrase);
    }
    g_mutex_unlock(&service.mutex);
    char *reply=automatic?automatic:name?ask(generation,name,fp,signing,cancel):NULL;
    g_free(name);g_free(fp);return reply;
}

typedef struct {gint generation;HbAgentBackend *backend;GPtrArray *keys;GCancellable *cancel;guint exported;} Load;
static void load_free(gpointer data)
{Load *load=data;g_ptr_array_unref(load->keys);g_clear_object(&load->cancel);g_free(load);}
static void load_keys(GTask *task,gpointer source,gpointer task_data,GCancellable *unused)
{
    (void)source;(void)unused;Load *load=task_data;GError *error=NULL;
    // Inspect every key before loading any: duplicate identities always retain
    // the strictest confirmation policy, regardless of selection order.
    GHashTable *policies=g_hash_table_new_full(g_str_hash,g_str_equal,g_free,NULL);
    for(guint i=0;i<load->keys->len;i++){
        if(load->generation!=g_atomic_int_get(&service.generation)){
            g_set_error_literal(&error,G_IO_ERROR,G_IO_ERROR_CANCELLED,_("SSH Agent 加载已取消"));goto done;
        }
        AgentKey *key=g_ptr_array_index(load->keys,i);hb_key_info info={0};hb_err result=hb_key_inspect((const unsigned char *)key->secret,strlen(key->secret),key->passphrase,&info);
        if(result!=HB_OK){hb_key_info_clear(&info);result=hb_key_inspect((const unsigned char *)key->secret,strlen(key->secret),NULL,&info);}
        for(int attempt=0;attempt<3&&(result!=HB_OK||!info.fingerprint);attempt++){
            hb_key_info_clear(&info);char *pass=ask(load->generation,key->name,NULL,FALSE,load->cancel);
            if(!pass)break;
            wipe(key->passphrase);key->passphrase=pass;result=hb_key_inspect((const unsigned char *)key->secret,strlen(key->secret),pass,&info);
        }
        if(g_cancellable_is_cancelled(load->cancel)||result!=HB_OK||!info.fingerprint||!info.private_text||!info.kind||strstr(info.kind,"-sk")){
            hb_key_info_clear(&info);g_set_error(&error,G_IO_ERROR,G_IO_ERROR_FAILED,_("无法加载所选软件密钥：%s"),key->name);goto done;
        }
        key->fingerprint=g_strdup(info.fingerprint);
        gboolean strict=key->confirm||GPOINTER_TO_INT(g_hash_table_lookup(policies,info.fingerprint));
        g_hash_table_replace(policies,g_strdup(info.fingerprint),GINT_TO_POINTER(strict));
        // Use the validated normalized private representation, not a disk file.
        wipe(key->secret);key->secret=g_strdup(info.private_text);hb_key_info_clear(&info);
    }
    if(!hb_agent_backend_start(load->backend,service.sign_token,&error))goto done;
    g_mutex_lock(&service.mutex);
    if(load->generation==g_atomic_int_get(&service.generation)){
        for(guint i=0;i<load->keys->len;i++){
            AgentKey *key=g_ptr_array_index(load->keys,i);g_hash_table_replace(service.fingerprints,g_strdup(key->fingerprint),g_strdup(key->name));
        }
    }
    g_mutex_unlock(&service.mutex);
    for(guint i=0;i<load->keys->len;i++){
        AgentKey *key=g_ptr_array_index(load->keys,i);char *token=random_token();
        g_mutex_lock(&service.mutex);wipe(service.import_token);service.import_token=g_strdup(token);
        g_free(service.import_name);service.import_name=g_strdup(key->name);wipe(service.import_passphrase);
        service.import_passphrase=g_strdup(key->passphrase);service.import_attempt=0;g_mutex_unlock(&service.mutex);
        gboolean ok=hb_agent_backend_add(load->backend,key->secret,GPOINTER_TO_INT(g_hash_table_lookup(policies,key->fingerprint)),token,&error);
        wipe(token);if(!ok)goto done;load->exported++;
    }
done:
    g_hash_table_unref(policies);
    g_mutex_lock(&service.mutex);wipe(service.import_token);service.import_token=NULL;wipe(service.import_passphrase);service.import_passphrase=NULL;
    g_clear_pointer(&service.import_name,g_free);g_mutex_unlock(&service.mutex);
    if(error)g_task_return_error(task,error);else g_task_return_boolean(task,TRUE);
}
static void loaded(GObject *source,GAsyncResult *result,gpointer unused)
{
    (void)source;(void)unused;GTask *task=G_TASK(result);Load *load=g_task_get_task_data(task);GError *error=NULL;
    gboolean ok=g_task_propagate_boolean(task,&error);service.busy=FALSE;
    if(!ok||!service.enabled||load->generation!=g_atomic_int_get(&service.generation)){
        hb_agent_backend_free(load->backend);if(service.backend==load->backend)service.backend=NULL;
        service.exported=0;
        if(load->generation==g_atomic_int_get(&service.generation)&&service.enabled){g_free(service.last_error);service.last_error=g_strdup(error?error->message:_("SSH Agent 启动失败"));}
    } else service.exported=load->exported;
    g_clear_error(&error);update_status();
    if(service.reload_pending&&!service.stopping){service.reload_pending=FALSE;reload_service();}
}
static void reload_service(void)
{
    g_atomic_int_inc(&service.generation);service.exported=0;g_clear_pointer(&service.last_error,g_free);
    g_mutex_lock(&service.mutex);g_hash_table_remove_all(service.fingerprints);g_mutex_unlock(&service.mutex);
    if(service.backend)hb_agent_backend_cancel(service.backend);
    if(service.busy){service.reload_pending=TRUE;update_status();return;}
    if(service.backend){hb_agent_backend_free(service.backend);service.backend=NULL;}
    if(!service.enabled||service.stopping){update_status();return;}
    if(!service.ids->len){service.last_error=g_strdup(_("请至少选择一个软件密钥"));update_status();return;}
    Load *load=g_new0(Load,1);load->generation=g_atomic_int_get(&service.generation);
    load->keys=g_ptr_array_new_with_free_func(key_free);load->cancel=g_cancellable_new();
    // Secret reads happen only on the Vault's main/UI thread; workers own copies.
    for(guint i=0;i<service.ids->len;i++){
        const char *id=g_ptr_array_index(service.ids,i);hb_obj *object=NULL;
        if(hb_vault_get(hb_store_vault(service.store),id,&object)!=HB_OK||!object)goto unavailable;
        if(hb_obj_tombstone(object)||g_strcmp0(hb_obj_type(object),"key")){hb_obj_free(object);goto unavailable;}
        const char *kind=hb_obj_get_str(object,"kind"),*certificate=hb_obj_get_str(object,"certificate");
        if((kind&&strstr(kind,"-sk"))||(certificate&&*certificate)||g_str_has_prefix(id,"team:")){hb_obj_free(object);goto unavailable;}
        AgentKey *key=g_new0(AgentKey,1);key->id=g_strdup(id);key->name=g_strdup(hb_obj_get_str(object,"name"));
        key->confirm=hb_obj_get_bool(object,"confirm",FALSE);
        char *secret=hb_vault_get_secret(hb_store_vault(service.store),id,"private");key->secret=g_strdup(secret);hb_secret_free(secret);
        secret=hb_vault_get_secret(hb_store_vault(service.store),id,"passphrase");key->passphrase=g_strdup(secret);hb_secret_free(secret);hb_obj_free(object);
        if(!key->secret||!*key->secret){key_free(key);goto unavailable;}
        g_ptr_array_add(load->keys,key);
    }
    {
        char *hash=g_compute_checksum_for_string(G_CHECKSUM_SHA256,hb_store_data_dir(service.store),-1);
        char *directory=g_strdup_printf("/tmp/harbor-agent-%lu-%.16s",(unsigned long)geteuid(),hash);g_free(hash);
        char *helper=g_file_read_link("/proc/self/exe",NULL);
        if(!helper){g_free(directory);goto unavailable;}
        g_mutex_lock(&service.mutex);wipe(service.sign_token);service.sign_token=random_token();g_mutex_unlock(&service.mutex);
        service.backend=hb_agent_backend_new(directory,helper,authorize,NULL);load->backend=service.backend;
        g_free(directory);g_free(helper);
        service.busy=TRUE;
        GTask *task=g_task_new(NULL,NULL,loaded,NULL);g_task_set_task_data(task,load,load_free);g_task_run_in_thread(task,load_keys);g_object_unref(task);
        update_status();return;
    }
unavailable:
    load_free(load);service.last_error=g_strdup(_("所选密钥已不可用或不支持 SSH Agent，请重新选择"));update_status();
}
static void changed(HbStore *store,const char *type,const char *id,gpointer data)
{(void)store;(void)id;(void)data;if(service.enabled&&(!g_strcmp0(type,"key")||!g_strcmp0(type,"team_access")||!g_strcmp0(type,"account")||!g_strcmp0(type,"reset")))reload_service();}
static void account_changed(HbSyncService *sync,gpointer unused)
{
    (void)unused;char *identity=g_strdup_printf("%s|%s|%d",hb_sync_service_server(sync)?hb_sync_service_server(sync):"",
        hb_sync_service_email(sync)?hb_sync_service_email(sync):"",hb_sync_service_state(sync)==HB_SYNC_SIGNED_OUT);
    gboolean different=g_strcmp0(identity,service.account_identity)!=0;
    g_free(service.account_identity);service.account_identity=identity;
    if(different&&service.enabled)reload_service();
}
void hb_ssh_agent_start_configured(void)
{
    if(initialized)return;
    initialized=TRUE;g_mutex_init(&service.mutex);service.store=hb_store_default();
    service.ids=g_ptr_array_new_with_free_func(g_free);service.fingerprints=g_hash_table_new_full(g_str_hash,g_str_equal,g_free,g_free);
    load_config();g_signal_connect(service.store,"changed",G_CALLBACK(changed),NULL);
    HbSyncService *sync=hb_sync_service_default();
    g_signal_connect(sync,"changed",G_CALLBACK(account_changed),NULL);
    account_changed(sync,NULL);if(service.enabled&&!service.busy)reload_service();
}
void hb_ssh_agent_shutdown(void)
{
    if(!initialized)return;
    service.stopping=TRUE;service.enabled=FALSE;reload_service();
    // Import cancellation and prompt replies complete on the main context.
    // Allow bounded cleanup before process exit, including socket removal.
    gint64 deadline=g_get_monotonic_time()+500000;
    while(service.busy&&g_get_monotonic_time()<deadline){
        while(g_main_context_iteration(NULL,FALSE)){}
        g_usleep(1000);
    }
}
const char *hb_ssh_agent_socket(void)
{return initialized&&service.enabled&&!service.busy&&service.backend?hb_agent_backend_socket(service.backend):NULL;}

typedef struct {GtkWidget *enabled,*error;GPtrArray *checks,*ids;AdwDialog *dialog;} AgentEditor;
static void editor_free(gpointer data)
{AgentEditor *editor=data;g_ptr_array_unref(editor->checks);g_ptr_array_unref(editor->ids);g_free(editor);}
static void save_editor(GtkButton *button,gpointer data)
{
    (void)button;AgentEditor *editor=data;GPtrArray *selected=g_ptr_array_new_with_free_func(g_free);
    for(guint i=0;i<editor->checks->len;i++)if(gtk_check_button_get_active(g_ptr_array_index(editor->checks,i)))g_ptr_array_add(selected,g_strdup(g_ptr_array_index(editor->ids,i)));
    gboolean enabled=gtk_check_button_get_active(GTK_CHECK_BUTTON(editor->enabled));
    if(enabled&&!selected->len){gtk_label_set_text(GTK_LABEL(editor->error),_("请至少选择一个软件密钥"));g_ptr_array_unref(selected);return;}
    if(selected->len>500){gtk_label_set_text(GTK_LABEL(editor->error),_("最多选择 500 个软件密钥"));g_ptr_array_unref(selected);return;}
    GPtrArray *original=service.ids;gboolean old_enabled=service.enabled;service.ids=selected;service.enabled=enabled;
    GError *error=NULL;
    if(!save_config(&error)){
        service.ids=original;service.enabled=old_enabled;g_ptr_array_unref(selected);
        gtk_label_set_text(GTK_LABEL(editor->error),error?error->message:_("SSH Agent 配置保存失败"));g_clear_error(&error);return;
    }
    g_ptr_array_unref(original);reload_service();update_status();
}
static void copy_socket(GtkButton *button,gpointer data)
{
    (void)data;const char *socket=hb_ssh_agent_socket();if(!socket){hb_toast(GTK_WIDGET(button),_("SSH Agent 尚未就绪"));return;}
    char *quoted=g_shell_quote(socket),*command=g_strconcat("export SSH_AUTH_SOCK=",quoted,NULL);
    gdk_clipboard_set_text(gtk_widget_get_clipboard(GTK_WIDGET(button)),command);hb_toast(GTK_WIDGET(button),_("已复制 SSH_AUTH_SOCK 设置命令"));g_free(quoted);g_free(command);
}
void hb_ssh_agent_present(GtkWidget *parent)
{
    hb_ssh_agent_start_configured();if(service.dialog)return;
    GtkWidget *body,*foot;AdwDialog *dialog=hb_modal_new(_("Harbor SSH Agent"),&body,&foot);
    service.dialog=dialog;g_object_add_weak_pointer(G_OBJECT(dialog),(gpointer *)&service.dialog);
    AgentEditor *editor=g_new0(AgentEditor,1);editor->dialog=dialog;editor->checks=g_ptr_array_new();editor->ids=g_ptr_array_new_with_free_func(g_free);
    g_object_set_data_full(G_OBJECT(dialog),"agent-editor",editor,editor_free);
    GtkWidget *hint=gtk_label_new(_("仅将明确选择的软件密钥提供给本机其他程序。签名由系统 OpenSSH 完成，私钥不写临时文件；开启使用确认的密钥每次签名都需允许。设置只保存在本机，退出 Harbor 会清空 Agent。当前支持个人软件密钥，FIDO2、SSH 用户证书及团队凭据不导出。"));
    gtk_label_set_wrap(GTK_LABEL(hint),TRUE);gtk_label_set_xalign(GTK_LABEL(hint),0);gtk_box_append(GTK_BOX(body),hint);
    editor->enabled=gtk_check_button_new_with_label(_("启用 Harbor SSH Agent"));gtk_check_button_set_active(GTK_CHECK_BUTTON(editor->enabled),service.enabled);gtk_box_append(GTK_BOX(body),editor->enabled);
    if(service.status_label)g_object_remove_weak_pointer(G_OBJECT(service.status_label),(gpointer *)&service.status_label);
    service.status_label=gtk_label_new("");g_object_add_weak_pointer(G_OBJECT(service.status_label),(gpointer *)&service.status_label);gtk_label_set_wrap(GTK_LABEL(service.status_label),TRUE);gtk_box_append(GTK_BOX(body),service.status_label);update_status();
    size_t count=0;hb_obj **keys=hb_store_list(service.store,"key",&count);
    for(size_t i=0;i<count;i++){
        const char *id=hb_obj_id(keys[i]),*kind=hb_obj_get_str(keys[i],"kind"),*certificate=hb_obj_get_str(keys[i],"certificate");
        if((kind&&strstr(kind,"-sk"))||(certificate&&*certificate)||g_str_has_prefix(id,"team:"))continue;
        const char *name=hb_obj_get_str(keys[i],"name"),*fp=hb_obj_get_str(keys[i],"fingerprint");
        char *text=g_strdup_printf("%s · %s",name?name:"",fp?fp:"");GtkWidget *check=gtk_check_button_new_with_label(text);g_free(text);
        gtk_check_button_set_active(GTK_CHECK_BUTTON(check),g_ptr_array_find_with_equal_func(service.ids,id,(GEqualFunc)g_str_equal,NULL));
        gtk_box_append(GTK_BOX(body),check);g_ptr_array_add(editor->checks,check);g_ptr_array_add(editor->ids,g_strdup(id));
    }
    if(keys)hb_obj_list_free(keys,count);
    editor->error=gtk_label_new("");gtk_label_set_wrap(GTK_LABEL(editor->error),TRUE);gtk_widget_add_css_class(editor->error,"error");gtk_box_append(GTK_BOX(body),editor->error);
    GtkWidget *copy=gtk_button_new_with_label(_("复制连接命令"));g_signal_connect(copy,"clicked",G_CALLBACK(copy_socket),NULL);gtk_box_append(GTK_BOX(foot),copy);
    GtkWidget *save=gtk_button_new_with_label(_("保存并应用"));gtk_widget_add_css_class(save,"suggested-action");g_signal_connect(save,"clicked",G_CALLBACK(save_editor),editor);gtk_box_append(GTK_BOX(foot),save);
    adw_dialog_present(dialog,parent);
}
