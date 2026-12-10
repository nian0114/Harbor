#ifndef HB_AGENT_H
#define HB_AGENT_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define HB_AGENT_TOKEN_MAX 128U
#define HB_AGENT_PROMPT_MAX 65536U
#define HB_AGENT_REPLY_MAX 65536U
/* Minimal, headless OpenSSH askpass client. Reads a private same-user Unix
 * broker path and scoped role token from HARBOR_AGENT_{BROKER,TOKEN}.
 * Prints only an authorized reply; never opens a Vault or a GUI. */
int hb_agent_askpass(const char *prompt);
/* Headless owner of ssh-agent: prints its child PID, then watches stdin EOF. */
int hb_agent_supervise(const char *socket_path);
#ifdef __cplusplus
}
#endif
#endif
