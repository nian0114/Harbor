#include "test.h"
#define hb__sftp_eng_bind channel_test_hb__sftp_eng_bind
#define hb__sftp_eng_free channel_test_hb__sftp_eng_free
#define hb__sftp_eng_new channel_test_hb__sftp_eng_new
#define hb__sftp_name_ok channel_test_hb__sftp_name_ok
#define hb__sftp_normpath channel_test_hb__sftp_normpath
#define hb__sftp_path_under channel_test_hb__sftp_path_under
#define hb__sftp_run channel_test_hb__sftp_run
#define hb_sftp_cancel channel_test_hb_sftp_cancel
#define hb_sftp_control channel_test_hb_sftp_control
#define hb_sftp_chmod channel_test_hb_sftp_chmod
#define hb_sftp_download channel_test_hb_sftp_download
#define hb_sftp_download_resumable channel_test_hb_sftp_download_resumable
#define hb_sftp_list channel_test_hb_sftp_list
#define hb_sftp_mkdir channel_test_hb_sftp_mkdir
#define hb_sftp_pause channel_test_hb_sftp_pause
#define hb_sftp_realpath channel_test_hb_sftp_realpath
#define hb_sftp_read channel_test_hb_sftp_read
#define hb_sftp_remove channel_test_hb_sftp_remove
#define hb_sftp_rename channel_test_hb_sftp_rename
#define hb_sftp_result_free channel_test_hb_sftp_result_free
#define hb_sftp_set_concurrency channel_test_hb_sftp_set_concurrency
#define hb_sftp_stat channel_test_hb_sftp_stat
#define hb_sftp_upload channel_test_hb_sftp_upload
#define hb_sftp_upload_resumable channel_test_hb_sftp_upload_resumable
#include "../src/sftp.c"
/* Block the pump before I/O: observe the actual control-slot owner without
 * requiring a system sshd or constructing a libssh2 private SFTP object. */
int main(void)
{
    int metadata_marker=0,transfer_marker=0;
    eng e={0};sfreq request={0},other={0};xfr transfer={0};
    e.sf=(LIBSSH2_SFTP *)&metadata_marker;transfer.sf=(LIBSSH2_SFTP *)&transfer_marker;
    request.x=&transfer;e.io_owner=&other;
    int operations[]={CTL_OPEN_R,CTL_OPEN_W};
    for(size_t i=0;i<sizeof operations/sizeof operations[0];i++){
        CHECK_EQ_INT(ctl_do(&e,&request,operations[i],"fixture",NULL,0600,NULL,NULL),ST_BLK);
        CHECK(e.ctl.sf==transfer.sf);ctl_drop(&e,&request);
    }
    CHECK_EQ_INT(ctl_do(&e,&request,CTL_LSTAT,"fixture",NULL,0,NULL,NULL),ST_BLK);
    CHECK(e.ctl.sf==e.sf);ctl_drop(&e,&request);
    fprintf(stderr,"test_sftp_channels: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
