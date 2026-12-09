#ifndef HB_TEAM_WIRE_H
#define HB_TEAM_WIRE_H
#include "harbor/common.h"
#include "cJSON.h"
#include <stddef.h>
#include <stdint.h>
#define HB_TEAM_MEMBERS_MAX 100
#define HB_TEAM_ITEMS_MAX 256
#define HB_TEAM_CONTENT_MAX (512*1024)
#define HB_TEAM_PACKET_MAX (2*1024*1024)
typedef struct {
    cJSON *packet,*manifest,*document;
    char *manifest_bytes,*document_bytes;
    size_t manifest_len,document_len;
    const char *team,*owner,*writer;
    int64_t epoch,revision;
} hb_team_wire;
const char *hb__team_str(const cJSON *o,const char *key);
int64_t hb__team_num(const cJSON *o,const char *key);
bool hb__team_uuid(const char *s);
cJSON *hb__team_json(const char *s,size_t maximum);
void hb__team_wipe_json(cJSON *j);
char *hb__team_b64(const uint8_t *bytes,size_t size);
uint8_t *hb__team_unb64(const char *s,size_t maximum,size_t *size);
hb_err hb__team_wire_parse(const char *json,const char *team,const char *owner_key,hb_team_wire *out);
void hb__team_wire_clear(hb_team_wire *wire);
cJSON *hb__team_member(const cJSON *manifest,const char *account);
#endif
