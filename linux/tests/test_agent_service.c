#include "hb-linux-platform.h"
/* Exercise the actual Vault -> selected keys -> Agent service, with synthetic
 * keys only. Run under an isolated D-Bus session so Secret Service is private. */
#include "hb-ssh-agent.h"
#include "hb-store.h"
#include <harbor/agent.h>
#include <harbor/keys.h>
#include <adwaita.h>
#include <glib/gstdio.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int hb_opt_restart;
static void drain(void){while(g_main_context_iteration(NULL,FALSE)){}g_usleep(1000);}
static gboolean wait_ready(void)
{
    gint64 deadline=g_get_monotonic_time()+15000000;
    while(!hb_ssh_agent_socket()&&g_get_monotonic_time()<deadline)drain();
    return hb_ssh_agent_socket()!=NULL;
}
typedef struct {gboolean done,ok;} Wait;
static void waited(GObject *object,GAsyncResult *result,gpointer data)
{Wait *wait=data;wait->ok=g_subprocess_wait_check_finish(G_SUBPROCESS(object),result,NULL);wait->done=TRUE;}
static gboolean sign(const char *socket,const char *file)
{
    GSubprocessLauncher *launcher=g_subprocess_launcher_new(G_SUBPROCESS_FLAGS_STDOUT_SILENCE|G_SUBPROCESS_FLAGS_STDERR_SILENCE);
    g_subprocess_launcher_setenv(launcher,"SSH_AUTH_SOCK",socket,TRUE);
    GSubprocess *process=g_subprocess_launcher_spawn(launcher,NULL,"/usr/bin/ssh-add","-T",file,NULL);g_object_unref(launcher);
    g_assert_nonnull(process);Wait wait={0};g_subprocess_wait_check_async(process,NULL,waited,&wait);
    gint64 deadline=g_get_monotonic_time()+5000000;
    while(!wait.done&&g_get_monotonic_time()<deadline)drain();
    if(!wait.done){g_subprocess_force_exit(process);while(!wait.done)drain();g_assert_not_reached();}
    g_object_unref(process);return wait.ok;
}
static hb_obj *key(hb_vault *vault,const hb_key_info *info,const char *name,gboolean confirm)
{
    hb_obj *object=hb_obj_new("key");hb_obj_set_str(object,"name",name);hb_obj_set_str(object,"kind",info->kind);
    hb_obj_set_bool(object,"confirm",confirm);g_assert_cmpint(hb_vault_create_key(vault,object,info->private_text,NULL),==,HB_OK);return object;
}
int main(int argc,char **argv)
{
    if(argc==3&&!strcmp(argv[1],"--agent-supervise"))return hb_agent_supervise(argv[2]);
    if(getenv("HARBOR_AGENT_ASKPASS"))return argc>1?hb_agent_askpass(argv[argc-1]):1;
    if(!g_getenv("DBUS_SESSION_BUS_ADDRESS")||!gtk_init_check())return 77;
    adw_init();hb_core_init();
    char *root=g_dir_make_tmp("hb-agent-service-XXXXXX",NULL);g_assert_nonnull(root);g_setenv("HARBOR_DATA_DIR",root,TRUE);
    g_assert_cmpint(hb_linux_platform_register(NULL), ==, HB_OK);
    hb_vault *vault=hb_store_vault(hb_store_default());g_assert_nonnull(vault);
    hb_key_info duplicate={0},allowed={0},unselected={0};
    g_assert_cmpint(hb_key_generate(HB_KEY_ED25519,0,"duplicate",&duplicate),==,HB_OK);
    g_assert_cmpint(hb_key_generate(HB_KEY_ED25519,0,"allowed",&allowed),==,HB_OK);
    g_assert_cmpint(hb_key_generate(HB_KEY_ED25519,0,"unselected",&unselected),==,HB_OK);
    hb_obj *strict=key(vault,&duplicate,"strict",TRUE),*weak=key(vault,&duplicate,"weak",FALSE);
    hb_obj *yes=key(vault,&allowed,"allowed",FALSE),*no=key(vault,&unselected,"unselected",FALSE);
    char *config=g_build_filename(root,"ssh-agent.json",NULL);
    char *json=g_strdup_printf("{\"enabled\":true,\"keyIDs\":[\"%s\",\"%s\",\"%s\"]}",hb_obj_id(strict),hb_obj_id(weak),hb_obj_id(yes));
    g_assert_true(g_file_set_contents_full(config,json,-1,G_FILE_SET_CONTENTS_CONSISTENT,0600,NULL));g_free(json);
    char *pub=g_build_filename(root,"public.pub",NULL);
    hb_ssh_agent_start_configured();g_assert_true(wait_ready());char *socket=g_strdup(hb_ssh_agent_socket());
    g_assert_true(g_file_set_contents(pub,allowed.public_line,-1,NULL));g_assert_true(sign(socket,pub));
    g_assert_true(g_file_set_contents(pub,unselected.public_line,-1,NULL));g_assert_false(sign(socket,pub));
    // A duplicate with weaker policy must never bypass the strict identity.
    // There is no active application window here, so confirmation is denied.
    g_assert_true(g_file_set_contents(pub,duplicate.public_line,-1,NULL));g_assert_false(sign(socket,pub));
    g_assert_cmpint(hb_vault_delete(vault,hb_obj_id(yes)),==,HB_OK);
    g_assert_null(hb_ssh_agent_socket());g_assert_true(g_file_set_contents(pub,allowed.public_line,-1,NULL));g_assert_false(sign(socket,pub));
    // Tombstones cannot be silently loaded again from a persisted selection.
    gint64 deadline=g_get_monotonic_time()+1000000;while(g_get_monotonic_time()<deadline)drain();g_assert_null(hb_ssh_agent_socket());
    hb_ssh_agent_shutdown();g_assert_false(g_file_test(socket,G_FILE_TEST_EXISTS));
    hb_obj_free(strict);hb_obj_free(weak);hb_obj_free(yes);hb_obj_free(no);
    hb_key_info_clear(&duplicate);hb_key_info_clear(&allowed);hb_key_info_clear(&unselected);
    g_free(socket);g_free(config);g_free(pub);
    char *quoted=g_shell_quote(root),*cleanup=g_strconcat("rm -rf -- ",quoted,NULL);g_spawn_command_line_sync(cleanup,NULL,NULL,NULL,NULL);
    g_free(quoted);g_free(cleanup);g_free(root);g_print("agent-service: selection, strict duplicates, omission, deletion and shutdown passed\n");return 0;
}
