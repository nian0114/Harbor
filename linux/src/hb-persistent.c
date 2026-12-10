#include "hb-persistent.h"
#include <glib.h>
#include <unistd.h>
#ifndef HB_PERSISTENT_DIR
#define HB_PERSISTENT_DIR "/usr/share/harbor/PersistentHost"
#endif
const char *hb_persistent_bundle_directory(void)
{
    static char *directory;
    if(directory)return directory;
    // Resolve alongside the executable so relocatable AppImages use their own
    // verified bundle instead of a different host installation's resources.
    char *executable=g_file_read_link("/proc/self/exe",NULL);
    char *bin=executable?g_path_get_dirname(executable):NULL;
    char *candidate=bin?g_build_filename(bin,"..","share","harbor","PersistentHost",NULL):NULL;
    char *manifest=candidate?g_build_filename(candidate,"manifest.json",NULL):NULL;
    if(manifest&&g_file_test(manifest,G_FILE_TEST_IS_REGULAR))directory=g_canonicalize_filename(candidate,NULL);
    g_free(executable);g_free(bin);g_free(candidate);g_free(manifest);
    if(!directory){
        manifest=g_build_filename(HB_PERSISTENT_DIR,"manifest.json",NULL);
        if(g_file_test(manifest,G_FILE_TEST_IS_REGULAR))directory=g_strdup(HB_PERSISTENT_DIR);
        g_free(manifest);
    }
    return directory; // NULL deliberately permits only a preinstalled host.
}
