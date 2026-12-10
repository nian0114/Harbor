#include "../src/hb-agent-backend.h"
#include <harbor/keys.h>
#include <harbor/common.h>
#include <glib/gstdio.h>
#include <sys/stat.h>
#include <unistd.h>
#include <string.h>
#include <signal.h>
#include <stdio.h>
#ifndef AGENT_KEY_FIXTURE
#define AGENT_KEY_FIXTURE "core/tests/data/agent/encrypted-ed25519"
#endif
static const char *helper;
typedef struct {gboolean allow,encrypted,block;gint signs,imports;} Authorization;
static char *authorize(const char *token,const char *prompt,gboolean signing,GCancellable *cancel,gpointer data)
{
    Authorization *state=data;
    if(signing){
        g_atomic_int_inc(&state->signs);
        g_assert_cmpstr(token,==,"sign-role");g_assert_nonnull(strstr(prompt,"Key fingerprint SHA256:"));
        while(state->block&&!g_cancellable_is_cancelled(cancel))g_usleep(1000);
        return state->allow&&!g_cancellable_is_cancelled(cancel)?g_strdup("yes"):NULL;
    }
    g_atomic_int_inc(&state->imports);g_assert_cmpstr(token,==,"import-role");
    return state->encrypted?g_strdup("harbor-agent-fixture"):NULL;
}
static HbAgentBackend *start(const char *root,Authorization *state)
{
    char *directory=g_build_filename(root,"runtime",NULL);HbAgentBackend *backend=hb_agent_backend_new(directory,helper,authorize,state);g_free(directory);
    GError *error=NULL;g_assert_true(hb_agent_backend_start(backend,"sign-role",&error));g_assert_no_error(error);return backend;
}
static gboolean ssh_add_path(const char *socket,const char *option,const char *file)
{
    GSubprocessLauncher *launcher=g_subprocess_launcher_new(G_SUBPROCESS_FLAGS_STDOUT_SILENCE|G_SUBPROCESS_FLAGS_STDERR_SILENCE);
    g_subprocess_launcher_setenv(launcher,"SSH_AUTH_SOCK",socket,TRUE);
    const char *arguments[]={"/usr/bin/ssh-add",option,file,NULL};GError *error=NULL;
    GSubprocess *process=g_subprocess_launcher_spawnv(launcher,arguments,&error);g_object_unref(launcher);g_assert_no_error(error);g_assert_nonnull(process);
    gboolean ok=g_subprocess_wait_check(process,NULL,&error);g_clear_error(&error);g_object_unref(process);return ok;
}
static gboolean ssh_add(HbAgentBackend *backend,const char *option,const char *file)
{return ssh_add_path(hb_agent_backend_socket(backend),option,file);}
static char *public_file(const char *root,const hb_key_info *key)
{
    char *file=g_build_filename(root,"public.pub",NULL);g_assert_true(g_file_set_contents(file,key->public_line,-1,NULL));return file;
}
static void cleanup(char *root)
{
    GDir *directory=g_dir_open(root,0,NULL);const char *name;
    while(directory&&(name=g_dir_read_name(directory))){
        char *path=g_build_filename(root,name,NULL);
        if(g_file_test(path,G_FILE_TEST_IS_DIR)){
            GDir *child=g_dir_open(path,0,NULL);const char *leaf;
            while(child&&(leaf=g_dir_read_name(child))){char *item=g_build_filename(path,leaf,NULL);g_unlink(item);g_free(item);}
            if(child)g_dir_close(child);
            g_rmdir(path);
        } else g_unlink(path);
        g_free(path);
    }
    if(directory)g_dir_close(directory);
    g_rmdir(root);g_free(root);
}
static void algorithms(void)
{
    char *root=g_dir_make_tmp("hb-agent-algorithms-XXXXXX",NULL);Authorization state={.allow=TRUE};HbAgentBackend *backend=start(root,&state);
    for(int type=HB_KEY_ED25519;type<=HB_KEY_RSA;type++){
        hb_key_info key={0};g_assert_cmpint(hb_key_generate(type,type==HB_KEY_RSA?3072:0,"Harbor fixture",&key),==,HB_OK);
        GError *error=NULL;g_assert_true(hb_agent_backend_add(backend,key.private_text,FALSE,"import-role",&error));g_assert_no_error(error);
        char *file=public_file(root,&key);g_assert_true(ssh_add(backend,"-T",file));g_assert_true(hb_agent_backend_remove_all(backend,&error));g_assert_no_error(error);
        g_free(file);hb_key_info_clear(&key);
    }
    char *socket=g_strdup(hb_agent_backend_socket(backend));hb_agent_backend_free(backend);g_assert_false(g_file_test(socket,G_FILE_TEST_EXISTS));g_free(socket);cleanup(root);
}
static void confirmation(void)
{
    hb_key_info key={0};g_assert_cmpint(hb_key_generate(HB_KEY_ED25519,0,"misleading name",&key),==,HB_OK);
    for(int allow=0;allow<=1;allow++){
        char *root=g_dir_make_tmp("hb-agent-confirm-XXXXXX",NULL);Authorization state={.allow=allow};HbAgentBackend *backend=start(root,&state);
        GError *error=NULL;g_assert_true(hb_agent_backend_add(backend,key.private_text,TRUE,"import-role",&error));g_assert_no_error(error);
        char *file=public_file(root,&key);g_assert_cmpint(ssh_add(backend,"-T",file),==,allow);g_assert_cmpint(g_atomic_int_get(&state.signs),>,0);
        g_free(file);hb_agent_backend_free(backend);cleanup(root);
    }
    hb_key_info_clear(&key);
}
static void encrypted(void)
{
    char *root=g_dir_make_tmp("hb-agent-encrypted-XXXXXX",NULL);Authorization state={.allow=TRUE,.encrypted=TRUE};HbAgentBackend *backend=start(root,&state);
    char *key=NULL;g_assert_true(g_file_get_contents(AGENT_KEY_FIXTURE,&key,NULL,NULL));GError *error=NULL;
    g_assert_true(hb_agent_backend_add(backend,key,TRUE,"import-role",&error));g_assert_no_error(error);
    char *public=g_strconcat(AGENT_KEY_FIXTURE,".pub",NULL);g_assert_true(ssh_add(backend,"-T",public));
    g_assert_cmpint(g_atomic_int_get(&state.imports),>,0);g_assert_cmpint(g_atomic_int_get(&state.signs),>,0);
    memset(key,0,strlen(key));g_free(key);g_free(public);hb_agent_backend_free(backend);cleanup(root);
}
static void competing_and_spoofed(void)
{
    char *root=g_dir_make_tmp("hb-agent-owner-XXXXXX",NULL);Authorization state={.allow=TRUE};HbAgentBackend *backend=start(root,&state);
    char *runtime=g_build_filename(root,"runtime",NULL);HbAgentBackend *other=hb_agent_backend_new(runtime,helper,authorize,&state);GError *error=NULL;
    g_assert_false(hb_agent_backend_start(other,"another-role",&error));g_assert_error(error,G_IO_ERROR,G_IO_ERROR_BUSY);g_clear_error(&error);hb_agent_backend_free(other);
    g_assert_true(g_file_test(hb_agent_backend_socket(backend),G_FILE_TEST_EXISTS));
    struct stat info;g_assert_cmpint(g_stat(runtime,&info),==,0);g_assert_cmpint(info.st_mode&0777,==,0700);
    char *broker=g_build_filename(runtime,"askpass.sock",NULL);g_assert_cmpint(g_stat(broker,&info),==,0);g_assert_cmpint(info.st_mode&0777,==,0600);
    GSubprocessLauncher *launcher=g_subprocess_launcher_new(G_SUBPROCESS_FLAGS_STDOUT_SILENCE|G_SUBPROCESS_FLAGS_STDERR_SILENCE);
    g_subprocess_launcher_setenv(launcher,"HARBOR_AGENT_BROKER",broker,TRUE);g_subprocess_launcher_setenv(launcher,"HARBOR_AGENT_TOKEN","sign-role",TRUE);
    GSubprocess *process=g_subprocess_launcher_spawn(launcher,&error,helper,"forged request",NULL);g_assert_no_error(error);g_assert_nonnull(process);
    g_assert_false(g_subprocess_wait_check(process,NULL,&error));g_clear_error(&error);g_assert_cmpint(state.signs,==,0);g_assert_cmpint(state.imports,==,0);
    g_object_unref(process);g_object_unref(launcher);g_free(runtime);g_free(broker);hb_agent_backend_free(backend);cleanup(root);
}
typedef struct {HbAgentBackend *backend;char *file;gboolean result;} Sign;
static gpointer sign_thread(gpointer value) { Sign *state=value;state->result=ssh_add(state->backend,"-T",state->file);return NULL; }
static void cancel_pending(void)
{
    char *root=g_dir_make_tmp("hb-agent-cancel-XXXXXX",NULL);Authorization state={.allow=TRUE,.block=TRUE};HbAgentBackend *backend=start(root,&state);
    hb_key_info key={0};g_assert_cmpint(hb_key_generate(HB_KEY_ED25519,0,"cancel fixture",&key),==,HB_OK);
    GError *error=NULL;g_assert_true(hb_agent_backend_add(backend,key.private_text,TRUE,"import-role",&error));g_assert_no_error(error);
    Sign signing={.backend=backend,.file=public_file(root,&key)};GThread *thread=g_thread_new("sign-test",sign_thread,&signing);
    gint64 end=g_get_monotonic_time()+5000000;
    while(!g_atomic_int_get(&state.signs)&&g_get_monotonic_time()<end)g_usleep(1000);
    g_assert_cmpint(g_atomic_int_get(&state.signs),>,0);gint64 start_time=g_get_monotonic_time();
    hb_agent_backend_cancel(backend);g_thread_join(thread);hb_agent_backend_free(backend);
    g_assert_cmpint(g_get_monotonic_time()-start_time,<,1500000);g_assert_false(signing.result);
    g_free(signing.file);hb_key_info_clear(&key);cleanup(root);
}
typedef struct {const char *root;Authorization *auth;HbAgentBackend *backend;} WorkerStart;
static gpointer transient_start(gpointer data)
{WorkerStart *state=data;state->backend=start(state->root,state->auth);return NULL;}
static void worker_lifetime(void)
{
    char *root=g_dir_make_tmp("hb-agent-worker-XXXXXX",NULL);Authorization auth={.allow=TRUE};WorkerStart state={.root=root,.auth=&auth};
    GThread *worker=g_thread_new("transient-owner",transient_start,&state);g_thread_join(worker);
    hb_key_info key={0};g_assert_cmpint(hb_key_generate(HB_KEY_ED25519,0,"worker fixture",&key),==,HB_OK);
    g_assert_true(hb_agent_backend_add(state.backend,key.private_text,FALSE,"import-role",NULL));
    char *file=public_file(root,&key);g_assert_true(ssh_add(state.backend,"-T",file));
    hb_agent_backend_free(state.backend);g_free(file);hb_key_info_clear(&key);cleanup(root);
}
static int owner_fixture(const char *root)
{
    Authorization auth={.allow=TRUE};HbAgentBackend *backend=start(root,&auth);hb_key_info key={0};
    g_assert_cmpint(hb_key_generate(HB_KEY_ED25519,0,"owner death fixture",&key),==,HB_OK);
    g_assert_true(hb_agent_backend_add(backend,key.private_text,FALSE,"import-role",NULL));
    char *file=public_file(root,&key);g_free(file);hb_key_info_clear(&key);
    printf("%s\n",hb_agent_backend_socket(backend));fflush(stdout);for(;;)pause();
    return 0;
}
static void owner_death(void)
{
    char *root=g_dir_make_tmp("hb-agent-death-XXXXXX",NULL),*self=g_file_read_link("/proc/self/exe",NULL);GError *error=NULL;
    GSubprocess *owner=g_subprocess_new(G_SUBPROCESS_FLAGS_STDOUT_PIPE,&error,self,"--owner-fixture",helper,root,NULL);
    g_assert_no_error(error);g_assert_nonnull(owner);
    GDataInputStream *input=g_data_input_stream_new(g_subprocess_get_stdout_pipe(owner));
    char *socket=g_data_input_stream_read_line(input,NULL,NULL,&error);g_assert_no_error(error);g_assert_nonnull(socket);
    char *file=g_build_filename(root,"public.pub",NULL);g_assert_true(ssh_add_path(socket,"-T",file));
    g_subprocess_force_exit(owner);g_assert_true(g_subprocess_wait(owner,NULL,&error));g_assert_no_error(error);
    gint64 deadline=g_get_monotonic_time()+3000000;gboolean alive;
    do{alive=ssh_add_path(socket,"-T",file);if(alive)g_usleep(10000);}while(alive&&g_get_monotonic_time()<deadline);
    g_assert_false(alive);g_object_unref(input);g_object_unref(owner);g_free(self);g_free(file);g_free(socket);cleanup(root);
}
int main(int argc,char **argv)
{
    if(argc==4&&!strcmp(argv[1],"--owner-fixture")){helper=argv[2];hb_core_init();return owner_fixture(argv[3]);}
    g_assert_cmpint(argc,>=,2);helper=argv[1];argc=1;hb_core_init();g_test_init(&argc,&argv,NULL);
    g_test_add_func("/agent/algorithms",algorithms);g_test_add_func("/agent/confirmation",confirmation);
    g_test_add_func("/agent/encrypted",encrypted);g_test_add_func("/agent/competing-spoofed",competing_and_spoofed);
    g_test_add_func("/agent/cancel",cancel_pending);
    g_test_add_func("/agent/worker-lifetime",worker_lifetime);g_test_add_func("/agent/owner-death",owner_death);return g_test_run();
}
