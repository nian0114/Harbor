#ifndef HB_SSH_AGENT_H
#define HB_SSH_AGENT_H
#include <gtk/gtk.h>
void hb_ssh_agent_start_configured(void);
void hb_ssh_agent_shutdown(void);
void hb_ssh_agent_present(GtkWidget *parent);
/* Borrowed; newly created local terminals inherit this explicit service. */
const char *hb_ssh_agent_socket(void);
#endif
