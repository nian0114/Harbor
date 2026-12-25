#include "harbor/platform.h"
/* rd_rdp.c — RDP 后端（FreeRDP 3 client-common）。所有 FreeRDP 调用只在 rd worker
 * 线程发生；UI 线程仅经输入队列/答复通道交互。
 *
 * 证书：Harbor 是信任唯一来源。隧道下总是连 127.0.0.1:<随机端口>，FreeRDP 自带的
 * host:port known_hosts 没法用——VerifyX509Certificate/Verify*CertificateEx 里
 * 自己算 "SHA256:" + DER SHA256 base64 指纹与 opts.cert_fp 比对，接受也一律只
 * 限本次会话（返回 2，从不返回 1 → FreeRDP 永不写它的证书库）。 */

#include "rd_priv.h"
#include "rd_file_offer.h"
#include "rd_clip_receive.h"
#include "rd_rail.h"
#include "cJSON.h"

#include <freerdp/freerdp.h>
#include <freerdp/config.h>
#include <freerdp/client.h>
#ifdef __linux__
#include <freerdp/addin.h>
#include <freerdp/client/channels.h>
#endif
#include <freerdp/client/cmdline.h>
#include <freerdp/channels/channels.h>
#include <freerdp/client/cliprdr.h>
#include <freerdp/client/disp.h>
#include <freerdp/client/drdynvc.h>
#include <freerdp/client/rdpgfx.h>
#include <freerdp/gdi/gdi.h>
#include <freerdp/gdi/gfx.h>
#include <freerdp/gdi/region.h>
#if defined(__APPLE__) && defined(WITH_VIDEOTOOLBOX)
#include <freerdp/codec/harbor-videotoolbox.h>
#endif
#include <freerdp/input.h>
#include <freerdp/locale/keyboard.h>
#include <freerdp/crypto/certificate.h>
#include <freerdp/error.h>
#include <winpr/wlog.h>
#include <winpr/synch.h>
#include <winpr/sysinfo.h>
#include <winpr/string.h>
#include <winpr/collections.h>

#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <sodium.h>

/* rdpClientContext 是 FreeRDP 私有布局（client-common 要求 ContextSize >=
 * 其大小），把我们的 rd 指针放进 context 会撞上它——改用 context→rd 静态小映射。 */

static pthread_mutex_t rdp_map_mu = PTHREAD_MUTEX_INITIALIZER;
static struct { const rdpContext *c; hb_rd *rd; } rdp_map[16];

static void rdp_map_put(const rdpContext *c, hb_rd *rd)
{
    pthread_mutex_lock(&rdp_map_mu);
    for (size_t i = 0; i < sizeof rdp_map / sizeof rdp_map[0]; i++)
        if (!rdp_map[i].c) {
            rdp_map[i].c = c;
            rdp_map[i].rd = rd;
            break;
        }
    pthread_mutex_unlock(&rdp_map_mu);
}

static hb_rd *rdp_map_get(const rdpContext *c)
{
    hb_rd *rd = NULL;
    pthread_mutex_lock(&rdp_map_mu);
    for (size_t i = 0; i < sizeof rdp_map / sizeof rdp_map[0]; i++)
        if (rdp_map[i].c == c) {
            rd = rdp_map[i].rd;
            break;
        }
    pthread_mutex_unlock(&rdp_map_mu);
    return rd;
}

static void rdp_map_del(const rdpContext *c)
{
    pthread_mutex_lock(&rdp_map_mu);
    for (size_t i = 0; i < sizeof rdp_map / sizeof rdp_map[0]; i++)
        if (rdp_map[i].c == c)
            rdp_map[i].c = NULL, rdp_map[i].rd = NULL;
    pthread_mutex_unlock(&rdp_map_mu);
}

typedef struct {
    hb_rd_file_offer *files;
    uint64_t id,total,prefix[HB_RD_FILE_OFFER_LIMIT];
    bool touched[HB_RD_FILE_OFFER_LIMIT],ready,sent;
    unsigned refs;
} rdp_file_offer;
#define RDP_FILE_FORMAT 0xC001u
#define RDP_FILE_LOCKS 4

typedef struct {
    hb_rd *rd;
    freerdp *instance;
    rdpContext *ctx;
    pthread_mutex_t mu;
    CliprdrClientContext *clip;
    DispClientContext *disp;
    DISPLAY_CONTROL_MONITOR_LAYOUT pending_display;
    bool display_pending,display_ready;
    uint64_t display_max_area;
    RdpgfxClientContext *gfx;
    pcRdpgfxSurfaceCommand surface_command;
    char *clip_text;         /* 本地剪贴板缓存 UTF-8，供 ServerFormatDataRequest 用 */
    pthread_mutex_t clip_mu;
    rdp_file_offer *file_offer;
    struct { UINT32 id;rdp_file_offer *offer; } file_locks[RDP_FILE_LOCKS];
    UINT32 file_peer_flags;
    bool file_caps_received;
    hb_rd_clip_receiver *receiver;
    hb_rd_rail *rail;
    pthread_mutex_t display_mu;
    unsigned prev_buttons;
    bool prompt_used;
    bool unattended_auth_used;
    bool connected;
    bool force_32;
    char sec_desc[64];
    char fp[128];            /* 最近看到的指纹 */
    char accepted_fp[128];   /* trust only the same certificate during fallback */
    hb_rd_err last_err;
    char last_det[512];
} rd_rdp;

static rd_rdp *bep(hb_rd *rd) { return rd->be; }
static hb_rd *ctx_rd(const rdpContext *c) { return rdp_map_get(c); }
#ifdef __APPLE__
static uint64_t hb_dvc_grant(rdpContext *context)
{
    hb_rd *rd=ctx_rd(context);
    uint64_t grant=rd ? atomic_load(&rd->helper_catalog) : 0;
    return (grant&1) && !atomic_load(&rd->view_only) ? grant : 0;
}

static bool hb_dvc_catalog(rdpContext *context,uint64_t grant,const uint8_t *data,size_t size)
{
    hb_rd *rd=ctx_rd(context);
    const char prefix[]="HarborRemoteApps/1 ";
    size_t offset=sizeof(prefix)-1;
    if (!rd || !grant || hb_dvc_grant(context)!=grant || size<=offset || memchr(data,0,size)) return false;
    bool extended=!memcmp(data,"HarborRemoteApps/2 ",offset);
    if (!extended && (size>262144 || memcmp(data,prefix,offset))) return false;
    unsigned char *decoded=malloc(size+1);
    size_t length=0;
    if (!decoded) return false;
    bool valid=sodium_base642bin(decoded,size,(const char *)data+offset,size-offset,
                                 NULL,&length,NULL,sodium_base64_VARIANT_ORIGINAL)==0 &&
               length>=4 && decoded[0]=='[' && decoded[length-1]==']' && !memchr(decoded,0,length);
    free(decoded);
    if (!valid || !atomic_compare_exchange_strong(&rd->helper_catalog,&grant,grant+1)) return false;
    hb_rd_event ev={.type=HB_RD_EV_HELPER_CATALOG,.id=grant,.text=strndup((const char *)data,size)};
    return ev.text && hb__rd_push_owned(rd,&ev);
}
static bool hb_dvc_pair(rdpContext *context,const void *owner,
                        const hb_agent_pair *request,hb_agent_pair *reply)
{
    hb_rd *rd=ctx_rd(context);
    if (!rd) return false;
    pthread_mutex_lock(&rd->rp_mu);
    bool ok=request && !rd->closing && !atomic_load(&rd->view_only) &&
            hb_pair_exchange(&rd->pairing,owner,request,reply);
    if (!ok) hb_pair_clear(&rd->pairing,owner);
    pthread_mutex_unlock(&rd->rp_mu);
    return ok;
}
#include "rd_dvc.h"
#endif
hb_rd *hb__rd_rdp_context(const rdpContext *c) { return ctx_rd(c); }
hb_rd_rail *hb__rd_rdp_rail_context(const rdpContext *c) { hb_rd *rd=ctx_rd(c);return rd&&bep(rd)?bep(rd)->rail:NULL; }
bool hb__rd_rdp_rail_release(hb_rd *rd,int x,int y)
{
    rd_rdp *be=bep(rd);rdpContext *context=be?(rdpContext *)be->ctx:NULL;
    if(!context||!context->input||!freerdp_input_send_mouse_event(context->input,PTR_FLAGS_BUTTON1,(UINT16)x,(UINT16)y))return false;
    be->prev_buttons&=~1u;return true;
}

static BOOL apply_remote_application(rdpSettings *settings,const hb_rd_opts *options)
{
    if(!options->remote_app)return TRUE;
    /* Some Windows hosts reset legacy-only RAIL before ARC completes. */
    return freerdp_settings_set_bool(settings,FreeRDP_RemoteApplicationMode,TRUE)&&
        freerdp_settings_set_bool(settings,FreeRDP_SupportGraphicsPipeline,TRUE)&&
        freerdp_settings_set_bool(settings,FreeRDP_GfxProgressive,FALSE)&&
        freerdp_settings_set_bool(settings,FreeRDP_GfxH264,options->remote_app_avc420 &&
            freerdp_settings_get_bool(settings,FreeRDP_GfxH264))&&
        freerdp_settings_set_bool(settings,FreeRDP_GfxAVC444,FALSE)&&
        freerdp_settings_set_bool(settings,FreeRDP_GfxAVC444v2,FALSE)&&
        freerdp_settings_set_bool(settings,FreeRDP_Workarea,TRUE)&&
        freerdp_settings_set_bool(settings,FreeRDP_RemoteAppLanguageBarSupported,FALSE)&&
        freerdp_settings_set_uint32(settings,FreeRDP_RemoteAppFeatureFlags,hb__rd_rail_client_flags(options))&&
        freerdp_settings_set_uint32(settings,FreeRDP_RemoteAppNumIconCaches,HB_RAIL_ICON_CACHES)&&
        freerdp_settings_set_uint32(settings,FreeRDP_RemoteAppNumIconCacheEntries,HB_RAIL_ICON_ENTRIES)&&
        /* FreeRDP checks this mask before dispatching a server HandshakeEx. */
        freerdp_settings_set_uint32(settings,FreeRDP_RemoteApplicationSupportMask,
                                    RAIL_LEVEL_SUPPORTED | RAIL_LEVEL_HANDSHAKE_EX_SUPPORTED)&&
        freerdp_settings_set_string(settings,FreeRDP_RemoteApplicationProgram,options->remote_app)&&
        freerdp_settings_set_string(settings,FreeRDP_RemoteApplicationCmdLine,options->remote_app_arguments)&&
        freerdp_settings_set_string(settings,FreeRDP_RemoteApplicationWorkingDir,options->remote_app_directory);
}

static UINT32 desktop_scale(int scale) { return scale>=100 && scale<=500 ? (UINT32)scale : 100; }
static UINT32 device_scale(int scale) { return scale==140 || scale==180 ? (UINT32)scale : 100; }
static UINT32 physical_mm(int pixels,UINT32 scale)
{
    double mm=pixels*25.4/(96.0*scale/100.0);
    return (UINT32)(mm<10 ? 10 : mm>10000 ? 10000 : mm);
}
static void apply_initial_display(rdpSettings *settings,const hb_rd_opts *options)
{
    UINT32 scale=desktop_scale(options->desktop_scale_factor);
    UINT32 width=options->width>0 ? (UINT32)options->width : 1024;
    UINT32 height=options->height>0 ? (UINT32)options->height : 768;
    freerdp_settings_set_uint32(settings,FreeRDP_DesktopWidth,width);
    freerdp_settings_set_uint32(settings,FreeRDP_DesktopHeight,height);
    freerdp_settings_set_uint32(settings,FreeRDP_DesktopScaleFactor,scale);
    freerdp_settings_set_uint32(settings,FreeRDP_DeviceScaleFactor,device_scale(options->device_scale_factor));
    freerdp_settings_set_uint32(settings,FreeRDP_DesktopPhysicalWidth,physical_mm((int)width,scale));
    freerdp_settings_set_uint32(settings,FreeRDP_DesktopPhysicalHeight,physical_mm((int)height,scale));
}

/* ---------- 指纹 ---------- */

/* DER → "SHA256:<base64 no pad>"，写入 buf（>=45 字节） */
static void fp_of_der(const BYTE *der, size_t dlen, char *buf, size_t blen)
{
    unsigned char dg[crypto_hash_sha256_BYTES];
    crypto_hash_sha256(dg, der, dlen);
    char b64[64];
    sodium_bin2base64(b64, sizeof b64, dg, sizeof dg, sodium_base64_VARIANT_ORIGINAL);
    snprintf(buf, blen, "SHA256:%s", b64);
    char *eq = strchr(buf, '=');
    if (eq)
        *eq = 0;
}

/* PEM 首块 → 证书 → 指纹 + subject/issuer 摘要（text2 由调用方组装） */
static bool fp_of_pem(const char *pem, size_t plen, char *fp, size_t flen,
                      char *subj, size_t slen, char *issuer, size_t ilen)
{
    const char *end = strstr(pem, "-----END CERTIFICATE-----");
    if (!end)
        return false;
    size_t n = (size_t)(end - pem) + strlen("-----END CERTIFICATE-----");
    char *block = strndup(pem, n < plen ? n : plen);
    if (!block)
        return false;
    rdpCertificate *cert = freerdp_certificate_new_from_pem(block);
    free(block);
    if (!cert)
        return false;
    BYTE *der = NULL;
    size_t dlen = 0;
    BOOL ok = FALSE;
    der = freerdp_certificate_get_der(cert, &dlen);
    if (der) {
        fp_of_der(der, dlen, fp, flen);
        char *s = freerdp_certificate_get_subject(cert);
        char *i = freerdp_certificate_get_issuer(cert);
        snprintf(subj, slen, "%s", s ? s : "?");
        snprintf(issuer, ilen, "%s", i ? i : "?");
        free(s);
        free(i);
        ok = TRUE;
    }
    freerdp_certificate_free(cert);
    return ok;
}

/* CERT 事件 + 等待答复；true = 本次会话接受 */
static bool cert_prompt(hb_rd *rd, int changed, const char *fp,
                        const char *subj, const char *issuer, const char *host)
{
    rd_rdp *be = bep(rd);
    if (*be->accepted_fp) {
        if (strcmp(be->accepted_fp, fp) == 0)
            return true;
        /* A format retry must not silently change the authenticated peer. */
        rd->closing = true;
        return false;
    }
    if (rd->o.cert_fp && strcmp(rd->o.cert_fp, fp) == 0) {
        snprintf(be->fp, sizeof be->fp, "%s", fp);
        snprintf(be->accepted_fp, sizeof be->accepted_fp, "%s", fp);
        return true; /* 与受信指纹一致：直接接受（本次会话） */
    }
    if (rd->o.noninteractive) {
        snprintf(be->fp,sizeof be->fp,"%s",fp);
        rd->closing=true; return false;
    }
    /* Harbor 以 vault 指纹为准：已存指纹且不符即"证书变更"，
     * 与 freerdp 自身 known_hosts 视角的 CHANGED 标志无关（它对
     * 隧道随机端口永远无知，FLAG 恒为 0）。 */
    changed = changed || (rd->o.cert_fp != NULL);
    char sum[640];
    snprintf(sum, sizeof sum, HB_TR("CN=%s\n颁发者: %s\n主机: %s"),
             subj && *subj ? subj : "?", issuer && *issuer ? issuer : "?",
             host ? host : "?");
    hb__rd_conn_guard_pause(rd);
    hb__rd_arm_cert(rd);
    hb_rd_event ev = { .type = HB_RD_EV_CERT,
                       .code = changed ? 1 : 0,
                       .text = (char *)fp,
                       .text2 = sum };
    hb__rd_push(rd, &ev);
    bool acc = hb__rd_wait_cert(rd);
    hb__rd_conn_guard_resume(rd);
    if (acc)
        snprintf(be->accepted_fp, sizeof be->accepted_fp, "%s", fp);
    if (!acc)
        rd->closing = true; /* 拒绝 → 断开并走 CANCELLED/CERT_REJECTED 映射 */
    return acc;
}

/* ---------- FreeRDP 回调 ---------- */

static int rdp_verify_x509(freerdp *instance, const BYTE *data, size_t length,
                           const char *hostname, UINT16 port, DWORD flags)
{
    hb_rd *rd = ctx_rd(instance->context);
    (void)port;
    char fp[128] = { 0 }, subj[256] = { 0 }, iss[256] = { 0 };
    if (!fp_of_pem((const char *)data, length, fp, sizeof fp, subj, sizeof subj,
                   iss, sizeof iss))
        return 0; /* 解析不了 → 拒绝 */
    rd_rdp *be = bep(rd);
    snprintf(be->fp, sizeof be->fp, "%s", fp);
    const char *host = rd->o.tls_hostname ? rd->o.tls_hostname
                                          : (hostname ? hostname : "?");
    int changed = (flags & VERIFY_CERT_FLAG_CHANGED) ? 1 : 0;
    return cert_prompt(rd, changed, fp, subj, iss, host) ? 2 : 0;
}

static DWORD rdp_verify_cert_ex(freerdp *instance, const char *host, UINT16 port,
                                const char *common_name, const char *subject,
                                const char *issuer, const char *fingerprint,
                                DWORD flags)
{
    hb_rd *rd = ctx_rd(instance->context);
    rd_rdp *be = bep(rd);
    (void)common_name;
    char fp[128] = { 0 }, subj[256], iss[256];
    snprintf(subj, sizeof subj, "%s", subject ? subject : "?");
    snprintf(iss, sizeof iss, "%s", issuer ? issuer : "?");
    if ((flags & VERIFY_CERT_FLAG_FP_IS_PEM) && fingerprint &&
        fp_of_pem(fingerprint, strlen(fingerprint), fp, sizeof fp, NULL, 0, NULL, 0)) {
        /* 正常路径：拿到 PEM，算 DER 指纹 */
    } else if (fingerprint) {
        /* 旧路径：FreeRDP 内部指纹格式（hex），无法换算成 DER 指纹——原样展示 */
        snprintf(fp, sizeof fp, "%s", fingerprint);
    } else
        snprintf(fp, sizeof fp, "?");
    snprintf(be->fp, sizeof be->fp, "%s", fp);
    const char *hn = rd->o.tls_hostname ? rd->o.tls_hostname : (host ? host : "?");
    (void)port;
    int changed = (flags & VERIFY_CERT_FLAG_CHANGED) ? 1 : 0;
    return cert_prompt(rd, changed, fp, subj, iss, hn) ? 2 : 0;
}

static DWORD rdp_verify_changed_ex(freerdp *instance, const char *host, UINT16 port,
                                   const char *common_name, const char *subject,
                                   const char *issuer, const char *new_fingerprint,
                                   const char *old_subject, const char *old_issuer,
                                   const char *old_fingerprint, DWORD flags)
{
    (void)old_subject;
    (void)old_issuer;
    (void)old_fingerprint;
    return rdp_verify_cert_ex(instance, host, port, common_name, subject, issuer,
                              new_fingerprint, flags | VERIFY_CERT_FLAG_CHANGED);
}

static BOOL rdp_authenticate(freerdp *instance, char **username, char **password,
                           char **domain, rdp_auth_reason reason)
{
    hb_rd *rd = ctx_rd(instance->context);
    rd_rdp *be = bep(rd);
    (void)reason;
    if (rd->o.noninteractive && be->unattended_auth_used) return FALSE;
    hb__rd_stage(rd, HB_RD_STAGE_AUTHENTICATION, HB_TR("RDP 凭据认证…"));
    if (rd->password) {
        if (rd->o.noninteractive) be->unattended_auth_used=true;
        *username = _strdup(rd->o.user ? rd->o.user : "");
        *password = _strdup(rd->password);
        *domain = _strdup(rd->o.domain ? rd->o.domain : "");
        return TRUE;
    }
    if (rd->o.noninteractive || be->prompt_used) /* No unattended challenges or repeated rejected credentials. */
        return FALSE;
    hb__rd_conn_guard_pause(rd);
    hb__rd_arm_prompt(rd);
    hb_rd_event ev = { .type = HB_RD_EV_PROMPT,
                       .code = 1,
                       .text = (char *)HB_TR("需要 RDP 凭据（用户名 / 密码 / 域）") };
    hb__rd_push(rd, &ev);
    char *u = NULL, *p = NULL, *d = NULL;
    bool prompted = hb__rd_wait_prompt(rd, &u, &p, &d);
    hb__rd_conn_guard_resume(rd);
    if (!prompted) {
        free(u);
        free(d);
        return FALSE;
    }
    be->prompt_used = true;
    *username = _strdup(u ? u : "");
    *password = _strdup(p ? p : "");
    *domain = _strdup(d ? d : "");
    /* Retain the prompted credentials only until a successful PostConnect,
     * so a graphics-format fallback does not ask for credentials again. */
    free((char *)rd->o.user);
    free((char *)rd->o.domain);
    rd->o.user = u;
    rd->o.domain = d;
    rd->password = p;
    return TRUE;
}

/* cliprdr: text plus bounded local FileGroupDescriptorW/FileContents offers.
 * clip_mu owns offer handles and clipboard locks. No file contents in state. */

static void file_event(rd_rdp *be,uint64_t id,int code,uint64_t done,uint64_t total,const char *reason)
{
    hb_rd_event ev={.type=HB_RD_EV_FILE_CLIPBOARD,.id=id,.code=code,.done=done,.total=total,.text=(char *)reason};hb__rd_push(be->rd,&ev);
}
static void file_release(rdp_file_offer *offer)
{
    if(offer&&!--offer->refs){hb__rd_file_offer_free(offer->files);free(offer);}
}
static bool file_revoke_locked(rd_rdp *be,uint64_t id)
{
    bool changed=false;
    if(be->file_offer&&be->file_offer->id==id){rdp_file_offer *old=be->file_offer;be->file_offer=NULL;file_release(old);changed=true;}
    for(size_t i=0;i<RDP_FILE_LOCKS;i++)if(be->file_locks[i].offer&&be->file_locks[i].offer->id==id){
        rdp_file_offer *old=be->file_locks[i].offer;be->file_locks[i].offer=NULL;file_release(old);changed=true;
    }
    return changed;
}
static void file_reset_locked(rd_rdp *be)
{
    file_release(be->file_offer);be->file_offer=NULL;
    for(size_t i=0;i<RDP_FILE_LOCKS;i++){file_release(be->file_locks[i].offer);be->file_locks[i].offer=NULL;}
}
static rdp_file_offer *file_find_id_locked(rd_rdp *be,uint64_t id)
{
    if(be->file_offer&&be->file_offer->id==id)return be->file_offer;
    for(size_t i=0;i<RDP_FILE_LOCKS;i++)if(be->file_locks[i].offer&&be->file_locks[i].offer->id==id)return be->file_locks[i].offer;
    return NULL;
}
static void file_progress_locked(rd_rdp *be,rdp_file_offer *offer,bool report_progress)
{
    uint64_t done=0;bool complete=true;
    for(uint32_t i=0;i<hb__rd_file_offer_count(offer->files);i++){
        uint64_t size=0;done+=offer->prefix[i];
        if(!hb__rd_file_offer_size(offer->files,i,&size)||offer->prefix[i]!=size||!offer->touched[i])complete=false;
    }
    if(!offer->sent&&(complete||report_progress)){file_event(be,offer->id,complete?HB_RD_FILE_SENT:HB_RD_FILE_PROGRESS,done,offer->total,NULL);offer->sent=complete;}
}
static void file_ready_locked(rd_rdp *be)
{
    rdp_file_offer *offer=be->file_offer;if(!offer||offer->ready||!be->file_caps_received)return;
    const char *failure=(be->file_peer_flags&CB_STREAM_FILECLIP_ENABLED)?NULL:"unsupported";
    for(uint32_t i=0;!failure&&i<hb__rd_file_offer_count(offer->files);i++){
        uint64_t size=0;if(!hb__rd_file_offer_size(offer->files,i,&size))failure="source_changed";
        else if(size>=(UINT64_C(1)<<31)&&!(be->file_peer_flags&CB_HUGE_FILE_SUPPORT_ENABLED))failure="unsupported";
    }
    if(failure){uint64_t id=offer->id;file_revoke_locked(be,id);file_event(be,id,HB_RD_FILE_FAILED,0,0,failure);return;}
    offer->ready=true;file_event(be,offer->id,HB_RD_FILE_OFFERED,0,offer->total,NULL);
}
static void file_offer_input(rd_rdp *be,const rd_in *in)
{
    if(!hb__rd_clip_send(be->rd)||atomic_load(&be->rd->view_only)) {file_event(be,in->id,HB_RD_FILE_FAILED,0,0,"policy");return;}
    cJSON *array=in->text&&strlen(in->text)<=2*1024*1024?cJSON_Parse(in->text):NULL;
    const char *paths[HB_RD_FILE_OFFER_LIMIT];int count=cJSON_IsArray(array)?cJSON_GetArraySize(array):0;
    bool valid=count>0&&count<=HB_RD_FILE_OFFER_LIMIT;
    for(int i=0;valid&&i<count;i++){cJSON *value=cJSON_GetArrayItem(array,i);valid=cJSON_IsString(value)&&value->valuestring;paths[i]=valid?value->valuestring:NULL;}
    hb_rd_file_offer *files=valid?hb__rd_file_offer_new(paths,(size_t)count):NULL;cJSON_Delete(array);
    if(!files){file_event(be,in->id,HB_RD_FILE_FAILED,0,0,"invalid_files");return;}
    rdp_file_offer *offer=calloc(1,sizeof *offer);
    if(!offer){hb__rd_file_offer_free(files);file_event(be,in->id,HB_RD_FILE_FAILED,0,0,"storage");return;}
    offer->files=files;offer->id=in->id;offer->refs=1;
    for(size_t i=0;i<hb__rd_file_offer_count(files);i++){
        uint64_t size=0;if(!hb__rd_file_offer_size(files,(uint32_t)i,&size)){file_release(offer);file_event(be,in->id,HB_RD_FILE_FAILED,0,0,"source_changed");return;}
        offer->total+=size;
    }
    pthread_mutex_lock(&be->clip_mu);
    if(!hb__rd_clip_send(be->rd)||atomic_load(&be->rd->view_only)){file_release(offer);file_event(be,in->id,HB_RD_FILE_FAILED,0,0,"policy");}
    else {
        // Validate capability before replacing the current clipboard selection.
        bool supported=!be->file_caps_received||(be->file_peer_flags&CB_STREAM_FILECLIP_ENABLED);
        for(size_t i=0;supported&&be->file_caps_received&&i<hb__rd_file_offer_count(files);i++){
            uint64_t size=0;supported=hb__rd_file_offer_size(files,(uint32_t)i,&size)&&(size<(UINT64_C(1)<<31)||(be->file_peer_flags&CB_HUGE_FILE_SUPPORT_ENABLED));
        }
        if(!supported){file_release(offer);file_event(be,in->id,HB_RD_FILE_FAILED,0,0,"unsupported");}
        else {file_release(be->file_offer);be->file_offer=offer;free(be->clip_text);be->clip_text=NULL;file_ready_locked(be);
            if(be->file_offer)hb__rd_clip_receiver_local_copy(be->receiver);}
    }
    pthread_mutex_unlock(&be->clip_mu);
}

static void clip_send_format_list(rd_rdp *be, BOOL have_text)
{
    if (!be->clip)
        return;
    have_text = have_text && hb__rd_clip_send(be->rd) && !atomic_load(&be->rd->view_only);
    CLIPRDR_FORMAT fmt = { 0 };
    pthread_mutex_lock(&be->clip_mu);
    bool files=have_text&&be->file_offer&&be->file_offer->ready;
    fmt.formatId = files?RDP_FILE_FORMAT:CF_UNICODETEXT;
    fmt.formatName = files?"FileGroupDescriptorW":NULL;
    pthread_mutex_unlock(&be->clip_mu);
    CLIPRDR_FORMAT_LIST l = { 0 };
    l.numFormats = have_text ? 1 : 0;
    l.formats = have_text ? &fmt : NULL;
    be->clip->ClientFormatList(be->clip, &l);
}

static UINT clip_monitor_ready(CliprdrClientContext *c,
                               const CLIPRDR_MONITOR_READY *mr)
{
    rd_rdp *be = c->custom;
    (void)mr;
    CLIPRDR_GENERAL_CAPABILITY_SET gs = { 0 };
    CLIPRDR_CAPABILITIES caps = { 0 };
    caps.common.msgType = CB_CLIP_CAPS;
    caps.cCapabilitiesSets = 1;
    caps.capabilitySets = (CLIPRDR_CAPABILITY_SET *)&gs;
    gs.capabilitySetType = CB_CAPSTYPE_GENERAL;
    gs.capabilitySetLength = CB_CAPSTYPE_GENERAL_LEN;
    gs.version = CB_CAPS_VERSION_2;
    gs.generalFlags = CB_USE_LONG_FORMAT_NAMES|CB_STREAM_FILECLIP_ENABLED|CB_FILECLIP_NO_FILE_PATHS|CB_CAN_LOCK_CLIPDATA|CB_HUGE_FILE_SUPPORT_ENABLED;
    c->ClientCapabilities(c, &caps);
    clip_send_format_list(be, TRUE); /* 声明我们能提供 CF_UNICODETEXT */
    return CHANNEL_RC_OK;
}

static UINT clip_server_capabilities(CliprdrClientContext *c,const CLIPRDR_CAPABILITIES *caps)
{
    rd_rdp *be=c->custom;UINT32 flags=0;
    // FreeRDP normalizes each parsed General capability to a singleton callback.
    if(caps&&caps->cCapabilitiesSets==1&&caps->capabilitySets&&caps->capabilitySets->capabilitySetType==CB_CAPSTYPE_GENERAL&&caps->capabilitySets->capabilitySetLength>=CB_CAPSTYPE_GENERAL_LEN)
        flags=((const CLIPRDR_GENERAL_CAPABILITY_SET *)caps->capabilitySets)->generalFlags;
    pthread_mutex_lock(&be->clip_mu);be->file_caps_received=true;be->file_peer_flags=flags;
    if(!(flags&CB_STREAM_FILECLIP_ENABLED)){
        uint64_t id=be->file_offer?be->file_offer->id:0;file_reset_locked(be);if(id)file_event(be,id,HB_RD_FILE_FAILED,0,0,"unsupported");
    } else file_ready_locked(be);
    pthread_mutex_unlock(&be->clip_mu);
    hb__rd_clip_receiver_caps(be->receiver,flags);
    clip_send_format_list(be,TRUE);return CHANNEL_RC_OK;
}

static UINT clip_server_file_lock(CliprdrClientContext *c,const CLIPRDR_LOCK_CLIPBOARD_DATA *request)
{
    rd_rdp *be=c->custom;pthread_mutex_lock(&be->clip_mu);
    if(be->file_offer&&be->file_offer->ready&&hb__rd_clip_send(be->rd)&&!atomic_load(&be->rd->view_only)){
        size_t empty=RDP_FILE_LOCKS;
        for(size_t i=0;i<RDP_FILE_LOCKS;i++){
            if(be->file_locks[i].offer&&be->file_locks[i].id==request->clipDataId){pthread_mutex_unlock(&be->clip_mu);return CHANNEL_RC_OK;}
            if(!be->file_locks[i].offer)empty=i;
        }
        if(empty<RDP_FILE_LOCKS){be->file_locks[empty].id=request->clipDataId;be->file_locks[empty].offer=be->file_offer;be->file_offer->refs++;}
    }
    pthread_mutex_unlock(&be->clip_mu);return CHANNEL_RC_OK;
}
static UINT clip_server_file_unlock(CliprdrClientContext *c,const CLIPRDR_UNLOCK_CLIPBOARD_DATA *request)
{
    rd_rdp *be=c->custom;pthread_mutex_lock(&be->clip_mu);
    for(size_t i=0;i<RDP_FILE_LOCKS;i++)if(be->file_locks[i].offer&&be->file_locks[i].id==request->clipDataId){file_release(be->file_locks[i].offer);be->file_locks[i].offer=NULL;break;}
    pthread_mutex_unlock(&be->clip_mu);return CHANNEL_RC_OK;
}
static UINT clip_server_file_contents(CliprdrClientContext *c,const CLIPRDR_FILE_CONTENTS_REQUEST *request)
{
    rd_rdp *be=c->custom;
    CLIPRDR_FILE_CONTENTS_RESPONSE response={.common={.msgType=CB_FILECONTENTS_RESPONSE,.msgFlags=CB_RESPONSE_FAIL,.dataLen=4},.streamId=request->streamId};
    uint8_t *bytes=NULL;size_t length=0;uint8_t size_bytes[8];bool revoked=false;
    pthread_mutex_lock(&be->clip_mu);
    rdp_file_offer *offer=request->haveClipDataId?NULL:be->file_offer;
    if(request->haveClipDataId)for(size_t i=0;i<RDP_FILE_LOCKS;i++)if(be->file_locks[i].offer&&be->file_locks[i].id==request->clipDataId){offer=be->file_locks[i].offer;break;}
    uint64_t size=0,offset=((uint64_t)request->nPositionHigh<<32)|request->nPositionLow;
    bool eligible=offer&&offer->ready&&(be->file_peer_flags&CB_STREAM_FILECLIP_ENABLED)&&hb__rd_clip_send(be->rd)&&!atomic_load(&be->rd->view_only)&&request->listIndex<hb__rd_file_offer_count(offer->files);
    bool valid=eligible&&hb__rd_file_offer_size(offer->files,request->listIndex,&size);
    bool is_size=request->dwFlags==FILECONTENTS_SIZE&&request->cbRequested==8;
    bool is_range=request->dwFlags==FILECONTENTS_RANGE&&request->cbRequested>0&&request->cbRequested<=HB_RD_FILE_CHUNK_LIMIT&&offset<=size;
    if(valid&&is_size){for(int i=0;i<8;i++)size_bytes[i]=(uint8_t)(size>>(8*i));length=8;response.requestedData=size_bytes;}
    else if(valid&&is_range){valid=hb__rd_file_offer_read(offer->files,request->listIndex,offset,request->cbRequested,&bytes,&length);response.requestedData=bytes;}
    else valid=false;
    if(valid&&(is_size||is_range)){response.common.msgFlags=CB_RESPONSE_OK;response.cbRequested=(UINT32)length;response.common.dataLen=(UINT32)length+4;}
    UINT result=c->ClientFileContentsResponse(c,&response);
    if(valid&&result==CHANNEL_RC_OK){
        if(is_size&&size==0)offer->touched[request->listIndex]=true;
        if(is_range){offer->touched[request->listIndex]=true;if(offset<=offer->prefix[request->listIndex]&&offset+length>offer->prefix[request->listIndex])offer->prefix[request->listIndex]=offset+length;}
        file_progress_locked(be,offer,true);
    } else if(eligible&&!hb__rd_file_offer_size(offer->files,request->listIndex,&size)){
        uint64_t id=offer->id;revoked=file_revoke_locked(be,id);file_event(be,id,HB_RD_FILE_FAILED,0,0,"source_changed");
    }
    pthread_mutex_unlock(&be->clip_mu);free(bytes);if(revoked)clip_send_format_list(be,TRUE);return result;
}

static UINT clip_server_format_list(CliprdrClientContext *c,
                                    const CLIPRDR_FORMAT_LIST *fl)
{
    rd_rdp *be = c->custom;
    CLIPRDR_FORMAT_LIST_RESPONSE r = { 0 };
    r.common.msgType = CB_FORMAT_LIST_RESPONSE;
    r.common.msgFlags = CB_RESPONSE_OK;
    c->ClientFormatListResponse(c, &r);
    return hb__rd_clip_receiver_list(be->receiver,fl);
}

static UINT clip_server_data_request(CliprdrClientContext *c,
                                     const CLIPRDR_FORMAT_DATA_REQUEST *rq)
{
    rd_rdp *be = c->custom;
    CLIPRDR_FORMAT_DATA_RESPONSE r = { 0 };
    r.common.msgType = CB_FORMAT_DATA_RESPONSE;
    if(rq->requestedFormatId==RDP_FILE_FORMAT){
        uint8_t *data=NULL;size_t length=0;pthread_mutex_lock(&be->clip_mu);
        bool permitted=hb__rd_clip_send(be->rd)&&!atomic_load(&be->rd->view_only)&&be->file_offer&&be->file_offer->ready;
        bool valid=permitted&&hb__rd_file_offer_descriptor(be->file_offer->files,&data,&length);
        uint64_t id=valid?be->file_offer->id:0;
        if(permitted&&!valid){uint64_t id=be->file_offer->id;file_revoke_locked(be,id);file_event(be,id,HB_RD_FILE_FAILED,0,0,"source_changed");}
        pthread_mutex_unlock(&be->clip_mu);
        r.common.msgFlags=valid?CB_RESPONSE_OK:CB_RESPONSE_FAIL;r.common.dataLen=valid?(UINT32)length:0;r.requestedFormatData=data;
        UINT result=c->ClientFormatDataResponse(c,&r);free(data);
        if(valid&&result==CHANNEL_RC_OK){
            pthread_mutex_lock(&be->clip_mu);rdp_file_offer *offer=file_find_id_locked(be,id);
            if(offer){
                for(uint32_t i=0;i<hb__rd_file_offer_count(offer->files);i++){uint64_t size=0;if(hb__rd_file_offer_size(offer->files,i,&size)&&size==0)offer->touched[i]=true;}
                file_progress_locked(be,offer,false);
            }
            pthread_mutex_unlock(&be->clip_mu);
        }
        if(permitted&&!valid)clip_send_format_list(be,TRUE);return result;
    }
    if (!hb__rd_clip_send(be->rd) || atomic_load(&be->rd->view_only) || rq->requestedFormatId != CF_UNICODETEXT) {
        r.common.msgFlags = CB_RESPONSE_FAIL;
        return c->ClientFormatDataResponse(c, &r);
    }
    pthread_mutex_lock(&be->clip_mu);
    if(be->file_offer){pthread_mutex_unlock(&be->clip_mu);r.common.msgFlags=CB_RESPONSE_FAIL;return c->ClientFormatDataResponse(c,&r);}
    const char *txt = be->clip_text ? be->clip_text : "";
    size_t wlen = 0;
    WCHAR *w = ConvertUtf8ToWCharAlloc(txt, &wlen);
    pthread_mutex_unlock(&be->clip_mu);
    if (!w) {
        r.common.msgFlags = CB_RESPONSE_FAIL;
        return c->ClientFormatDataResponse(c, &r);
    }
    r.common.msgFlags = CB_RESPONSE_OK;
    r.common.dataLen = (UINT32)((wlen + 1) * sizeof(WCHAR));
    r.requestedFormatData = (const BYTE *)w;
    UINT rc = c->ClientFormatDataResponse(c, &r);
    free(w);
    return rc;
}

static UINT clip_server_data_response(CliprdrClientContext *c,
                                      const CLIPRDR_FORMAT_DATA_RESPONSE *r)
{
    rd_rdp *be = c->custom;
    return hb__rd_clip_receiver_data(be->receiver,r);
}
static UINT clip_server_file_response(CliprdrClientContext *c,const CLIPRDR_FILE_CONTENTS_RESPONSE *response)
{rd_rdp *be=c->custom;return hb__rd_clip_receiver_contents(be->receiver,response);}

/* Interfaces are unavailable in PreConnect. Subscribe before LoadChannels and
 * bind them when FreeRDP publishes their actual connection lifecycle events. */
#if defined(__APPLE__) && defined(WITH_VIDEOTOOLBOX)
static UINT rdp_surface_command(RdpgfxClientContext *gfx, const RDPGFX_SURFACE_COMMAND *command)
{
    rdpGdi *gdi = gfx->custom; /* owned by gdi_graphics_pipeline_init */
    hb_rd *rd = gdi ? ctx_rd(gdi->context) : NULL;
    if (!rd || !bep(rd)->surface_command) return ERROR_INTERNAL_ERROR;
    bool avc = command->codecId == RDPGFX_CODECID_AVC420;
    gdiGfxSurface *surface = avc && gfx->GetSurfaceData
        ? gfx->GetSurfaceData(gfx, command->surfaceId) : NULL;
    UINT64 before = surface ? freerdp_videotoolbox_frames(surface->h264) : 0;
    UINT result = bep(rd)->surface_command(gfx, command);
    surface = avc && gfx->GetSurfaceData ? gfx->GetSurfaceData(gfx, command->surfaceId) : NULL;
    UINT64 after = surface ? freerdp_videotoolbox_frames(surface->h264) : 0;
    if (after > before) {
        atomic_store(&rd->h264_hardware,
            h264_context_get_option(surface->h264, H264_CONTEXT_OPTION_HW_ACCEL) != 0);
        atomic_fetch_add(&rd->h264_frames, after-before);
    }
    return result;
}
#endif

/* Retain the newest layout until Display Control capabilities arrive. The
 * initial channel and its caps may arrive after the first UI resize request. */
/* display_mu serializes channel callbacks and the rd input worker. */
static void send_pending_display(rd_rdp *be)
{
    if (!be->disp || !be->display_ready || !be->display_pending || !be->disp->SendMonitorLayout) return;
    uint64_t area=(uint64_t)be->pending_display.Width*be->pending_display.Height;
    if (area>be->display_max_area) return; /* keep GPU scaling on unsupported sizes */
    if (be->disp->SendMonitorLayout(be->disp,1,&be->pending_display)==CHANNEL_RC_OK) be->display_pending=false;
}
static UINT display_capabilities(DispClientContext *context,UINT32 monitors,UINT32 area_a,UINT32 area_b)
{
    rd_rdp *be=context->custom;
    if (!be) return CHANNEL_RC_OK;
    pthread_mutex_lock(&be->display_mu);
    be->display_ready=monitors>0 && area_a>0 && area_b>0;
    be->display_max_area=(uint64_t)area_a*area_b;
    send_pending_display(be);
    pthread_mutex_unlock(&be->display_mu);
    return CHANNEL_RC_OK;
}

static void rdp_channel_connected(void *context, const ChannelConnectedEventArgs *event)
{
    rdpContext *c = context;
    hb_rd *rd = ctx_rd(c);
    if (!rd || !event->pInterface)
        return;
    rd_rdp *be = bep(rd);
    if (strcmp(event->name, RAIL_SVC_CHANNEL_NAME) == 0) {
        hb__rd_rail_bind(be->rail,event->pInterface);
    } else if (strcmp(event->name, CLIPRDR_SVC_CHANNEL_NAME) == 0) {
        be->clip = event->pInterface;
        if(!be->receiver)be->receiver=hb__rd_clip_receiver_new(rd);
        hb__rd_clip_receiver_bind(be->receiver,be->clip);
        be->clip->custom = be;
        be->clip->MonitorReady = clip_monitor_ready;
        be->clip->ServerCapabilities = clip_server_capabilities;
        be->clip->ServerLockClipboardData = clip_server_file_lock;
        be->clip->ServerUnlockClipboardData = clip_server_file_unlock;
        be->clip->ServerFileContentsRequest = clip_server_file_contents;
        be->clip->ServerFileContentsResponse = clip_server_file_response;
        be->clip->ServerFormatList = clip_server_format_list;
        be->clip->ServerFormatDataRequest = clip_server_data_request;
        /* ClientFormatDataResponse is FreeRDP's outbound sender. Replacing it
         * with our receive callback leaves remote paste requests unanswered. */
        be->clip->ServerFormatDataResponse = clip_server_data_response;
    } else if (strcmp(event->name, DISP_DVC_CHANNEL_NAME) == 0) {
        pthread_mutex_lock(&be->display_mu);
        be->disp = event->pInterface; be->display_ready=false;
        be->disp->custom=be; be->disp->DisplayControlCaps=display_capabilities;
        pthread_mutex_unlock(&be->display_mu);
    } else if (strcmp(event->name, RDPGFX_DVC_CHANNEL_NAME) == 0) {
        if (!gdi_graphics_pipeline_init(c->gdi, event->pInterface)) {
            setChannelError(c, ERROR_INTERNAL_ERROR, "RDP graphics pipeline initialization failed");
            return;
        }
        be->gfx = event->pInterface;
        if(be->rail)hb__rd_rail_graphics(be->gfx);
#if defined(__APPLE__) && defined(WITH_VIDEOTOOLBOX)
        be->surface_command = be->gfx->SurfaceCommand;
        be->gfx->SurfaceCommand = rdp_surface_command;
#endif
        /* GFX surfaces are 32-bit, independently of legacy bitmap depth. */
        hb__rd_color_depth(rd, 32);
    }
}

static void rdp_channel_disconnected(void *context, const ChannelDisconnectedEventArgs *event)
{
    rdpContext *c = context;
    hb_rd *rd = ctx_rd(c);
    if (!rd)
        return;
    rd_rdp *be = bep(rd);
    if (strcmp(event->name, RAIL_SVC_CHANNEL_NAME) == 0) {
        hb__rd_rail_bind(be->rail,NULL);
    } else if (strcmp(event->name, CLIPRDR_SVC_CHANNEL_NAME) == 0) {
        hb__rd_clip_receiver_bind(be->receiver,NULL);
        if (be->clip)
            be->clip->custom = NULL;
        be->clip = NULL;
        pthread_mutex_lock(&be->clip_mu);file_reset_locked(be);be->file_peer_flags=0;be->file_caps_received=false;pthread_mutex_unlock(&be->clip_mu);
    } else if (strcmp(event->name, DISP_DVC_CHANNEL_NAME) == 0) {
        pthread_mutex_lock(&be->display_mu);
        if (be->disp) be->disp->custom=NULL;
        be->disp = NULL; be->display_ready=false;
        pthread_mutex_unlock(&be->display_mu);
    } else if (strcmp(event->name, RDPGFX_DVC_CHANNEL_NAME) == 0 &&
               be->gfx == event->pInterface) {
        gdi_graphics_pipeline_uninit(c->gdi, be->gfx);
        be->gfx = NULL;
        be->surface_command = NULL;
    }
}

/* 显示更新 → FRAME */

static BOOL rdp_begin_paint(rdpContext *context)
{
    rdpGdi *gdi=context->gdi;
    if(gdi&&gdi->primary&&gdi->primary->hdc->hwnd){
        gdi->primary->hdc->hwnd->invalid->null=TRUE;
        gdi->primary->hdc->hwnd->ninvalid=0;
    }
    return TRUE;
}

static BOOL rdp_end_paint(rdpContext *context)
{
    hb_rd *rd = ctx_rd(context);
    rdpGdi *gdi = context->gdi;
    if (!gdi || !gdi->primary)
        return TRUE;
    HGDI_RGN inv = gdi->primary->hdc->hwnd->invalid;
    if (!inv || inv->null)
        return TRUE;
    int x = inv->x, y = inv->y, w = inv->w, h = inv->h;
    if (w > 0 && h > 0) {
        int gw = gdi->width, gh = gdi->height;
        if (x < 0) x = 0;
        if (y < 0) y = 0;
        if (x + w > gw) w = gw - x;
        if (y + h > gh) h = gh - y;
        if (w > 0 && h > 0)
            hb__rd_fb_update(rd, gdi->primary_buffer, gdi->stride,
                             gw, gh, x, y, w, h);
    }
    /* 清 invalid 区域 */
    /* GDI appends to cinvalid[ninvalid++]. A negative sentinel would make
     * the next invalidation index before that array. Reset the union too,
     * so an empty/repeated EndPaint cannot publish stale damage. */
    inv->null=TRUE;
    gdi->primary->hdc->hwnd->ninvalid = 0;
    return TRUE;
}

static BOOL rdp_desktop_resize(rdpContext *context)
{
    hb_rd *rd = ctx_rd(context);
    rdpGdi *gdi = context->gdi;
    if (!gdi)
        return TRUE;
    int width = (int)freerdp_settings_get_uint32(context->settings, FreeRDP_DesktopWidth);
    int height = (int)freerdp_settings_get_uint32(context->settings, FreeRDP_DesktopHeight);
    if (width <= 0 || height <= 0 || !gdi_resize(gdi, width, height))
        return FALSE;
    hb__rd_resize(rd, width, height);
    return TRUE;
}

#ifdef __APPLE__
/* Bind static channel entries directly on macOS. Windows needs the RDPDR
   handshake to start RDPSND even when the device list is empty. */
static BOOL hb_rdp_load_channels(freerdp *instance)
{
    rdpContext *context = instance->context;
    rdpSettings *s = context->settings;
    extern BOOL cliprdr_VirtualChannelEntryEx(PCHANNEL_ENTRY_POINTS_EX, PVOID);
    extern BOOL drdynvc_VirtualChannelEntryEx(PCHANNEL_ENTRY_POINTS_EX, PVOID);
    extern BOOL hb_rdpsnd_entry(PCHANNEL_ENTRY_POINTS_EX, PVOID);
    extern BOOL rdpdr_VirtualChannelEntryEx(PCHANNEL_ENTRY_POINTS_EX, PVOID);
    if (freerdp_channels_client_load_ex(context->channels,s,rdpdr_VirtualChannelEntryEx,s) != CHANNEL_RC_OK) return FALSE;
    extern BOOL rail_VirtualChannelEntryEx(PCHANNEL_ENTRY_POINTS_EX,PVOID);
    if(freerdp_settings_get_bool(s,FreeRDP_RemoteApplicationMode)&&
       freerdp_channels_client_load_ex(context->channels,s,rail_VirtualChannelEntryEx,s)!=CHANNEL_RC_OK)return FALSE;
    if (freerdp_channels_client_load_ex(context->channels,s,hb_rdpsnd_entry,s) != CHANNEL_RC_OK) return FALSE;
    return freerdp_channels_client_load_ex(context->channels, s,
                                           cliprdr_VirtualChannelEntryEx,
                                           s) == CHANNEL_RC_OK &&
           freerdp_channels_client_load_ex(context->channels, s,
                                           drdynvc_VirtualChannelEntryEx,
                                           s) == CHANNEL_RC_OK;
}
#else
static BOOL hb_rdp_load_channels(freerdp *instance)
{
#ifdef HAVE_PULSE
    /* load_addins implicitly adds a second rdpsnd for device redirection.
     * Resolve the required channels explicitly, as on Darwin. */
    rdpContext *ctx = instance->context;
    rdpSettings *settings = ctx->settings;
    extern BOOL hb_rdpsnd_entry(PCHANNEL_ENTRY_POINTS_EX, PVOID);
    const char *names[] = {"rdpdr", "cliprdr", "drdynvc", "rail"};
    size_t count = freerdp_settings_get_bool(settings,FreeRDP_RemoteApplicationMode) ? 4 : 3;
    for (size_t i=0; i<count; i++) {
        union { PVIRTUALCHANNELENTRY base; PVIRTUALCHANNELENTRYEX ex; } entry;
        entry.base = freerdp_channels_load_static_addin_entry(names[i],NULL,NULL,
            FREERDP_ADDIN_CHANNEL_STATIC | FREERDP_ADDIN_CHANNEL_ENTRYEX);
        if (!entry.ex || freerdp_channels_client_load_ex(ctx->channels,settings,entry.ex,settings) != CHANNEL_RC_OK)
            return FALSE;
    }
    return hb_platform_probe(HB_PLATFORM_AUDIO) != HB_OK ||
        freerdp_channels_client_load_ex(ctx->channels,settings,hb_rdpsnd_entry,settings) == CHANNEL_RC_OK;
#else

    return freerdp_client_load_addins(instance->context->channels,
                                      instance->context->settings) != 0;
#endif
}
#endif

static BOOL rdp_pre_connect(freerdp *instance)
{
    rdpContext *context = instance->context;
    hb_rd *rd = ctx_rd(context);
    rdpSettings *s = context->settings;

    freerdp_settings_set_uint32(s, FreeRDP_KeyboardLayout, 0x0409);
    freerdp_settings_set_uint32(s, FreeRDP_PerformanceFlags,
                              PERF_DISABLE_WALLPAPER | PERF_DISABLE_FULLWINDOWDRAG |
                                  PERF_DISABLE_MENUANIMATIONS | PERF_DISABLE_THEMING);
    switch (rd->o.quality) {
    case HB_RD_Q_FAST:
        freerdp_settings_set_uint32(s, FreeRDP_ColorDepth, 16);
        freerdp_settings_set_bool(s, FreeRDP_AllowFontSmoothing, FALSE);
        freerdp_settings_set_bool(s, FreeRDP_AllowDesktopComposition, FALSE);
        break;
    case HB_RD_Q_HIGH:
        freerdp_settings_set_uint32(s, FreeRDP_ColorDepth, 32);
        freerdp_settings_set_bool(s, FreeRDP_AllowFontSmoothing, TRUE);
        freerdp_settings_set_bool(s, FreeRDP_AllowDesktopComposition, TRUE);
        freerdp_settings_set_uint32(s, FreeRDP_PerformanceFlags, 0);
        break;
    case HB_RD_Q_BALANCED:
    default:
        freerdp_settings_set_uint32(s, FreeRDP_ColorDepth, 32);
        freerdp_settings_set_bool(s, FreeRDP_AllowFontSmoothing, TRUE);
        break;
    }
    if (rd->o.color_depth) freerdp_settings_set_uint32(s, FreeRDP_ColorDepth, rd->o.color_depth);
    freerdp_settings_set_bool(s, FreeRDP_FastPathOutput, TRUE);
    freerdp_settings_set_bool(s, FreeRDP_FastPathInput, TRUE);
    freerdp_settings_set_bool(s, FreeRDP_FrameMarkerCommandEnabled, TRUE);

    /* Advertising GFX does not select it. Keep the requested legacy bitmap
     * depth until the server negotiates another format or opens GFX. */
    if (bep(rd)->force_32 || !rd->o.color_depth)
        freerdp_settings_set_uint32(s, FreeRDP_ColorDepth, 32);
    PubSub_SubscribeChannelConnected(context->pubSub, rdp_channel_connected);
    PubSub_SubscribeChannelDisconnected(context->pubSub, rdp_channel_disconnected);
    hb__rd_stage(rd, HB_RD_STAGE_TRANSPORT, HB_TR("RDP 协商 / 认证…"));
    return TRUE;
}

static BOOL rdp_post_connect(freerdp *instance)
{
    rdpContext *context = instance->context;
    hb_rd *rd = ctx_rd(context);
    rd_rdp *be = bep(rd);
    if (!gdi_init(instance, PIXEL_FORMAT_BGRX32))
        return FALSE;
    /* xrdp sends Cache Color Table even when its order capabilities omit
     * MemBlt. FreeRDP gates this palette order on MemBlt support. */
    if (freerdp_settings_get_uint32(context->settings, FreeRDP_ColorDepth) == 8) {
        BYTE *orders = freerdp_settings_get_pointer_writable(context->settings, FreeRDP_OrderSupport);
        if (orders && context->update->primary->MemBlt)
            orders[NEG_MEMBLT_INDEX] = TRUE;
    }
    context->update->BeginPaint = rdp_begin_paint;
    context->update->EndPaint = rdp_end_paint;
    context->update->DesktopResize = rdp_desktop_resize;
    be->connected = true;
    hb__rd_rail_connected(be->rail,GetTickCount64());
    hb__rd_color_depth(rd, be->gfx ? 32 :
        (int)freerdp_settings_get_uint32(context->settings, FreeRDP_ColorDepth));
    snprintf(be->sec_desc, sizeof be->sec_desc, "NLA · TLS");
    hb__rd_connected(rd, context->gdi->width, context->gdi->height,
                     rd->o.tls_hostname ? rd->o.tls_hostname : rd->o.host,
                     be->sec_desc);
    hb__rd_wipe_password(rd);
    /* 认证后清掉 settings 里的口令副本 */
    freerdp_settings_set_string(context->settings, FreeRDP_Password, NULL);
    return TRUE;
}

static void rdp_post_disconnect(freerdp *instance)
{
    rdpContext *context = instance->context;
    rd_rdp *be = bep(ctx_rd(context));
    hb__rd_rail_bind(be->rail,NULL);
    PubSub_UnsubscribeChannelConnected(context->pubSub, rdp_channel_connected);
    PubSub_UnsubscribeChannelDisconnected(context->pubSub, rdp_channel_disconnected);
    gdi_free(instance);
    hb__rd_clip_receiver_bind(be->receiver,NULL);
    be->clip = NULL;
    pthread_mutex_lock(&be->display_mu);
    be->disp = NULL; be->display_ready=false;
    pthread_mutex_unlock(&be->display_mu);
    be->gfx = NULL;
}

/* entry points */

static BOOL hb_rdp_global_init(void) { return TRUE; }
static void hb_rdp_global_uninit(void) {}

static BOOL hb_rdp_client_new(freerdp *instance, rdpContext *context)
{
    (void)context;
    instance->LoadChannels = hb_rdp_load_channels;
    instance->PreConnect = rdp_pre_connect;
    instance->PostConnect = rdp_post_connect;
    instance->PostDisconnect = rdp_post_disconnect;
    instance->AuthenticateEx = rdp_authenticate;
    instance->VerifyX509Certificate = rdp_verify_x509;
    instance->VerifyCertificateEx = rdp_verify_cert_ex;
    instance->VerifyChangedCertificateEx = rdp_verify_changed_ex;
    return TRUE;
}

static void hb_rdp_client_free(freerdp *instance, rdpContext *context)
{
    (void)instance;
    (void)context;
}

static int hb_rdp_client_start(rdpContext *context)
{
    return freerdp_connect(context->instance) ? 0 : -1;
}

static int hb_rdp_client_stop(rdpContext *context)
{
    freerdp_disconnect(context->instance);
    return 0;
}

/* ---------- 输入发送 ---------- */

/* X11 (evdev) keycode → RDP scancode。FreeRDP 3.11+ 弃用了自带的映射函数，
 * 推荐客户端自带表。索引 = keycode - 8；KBDEXT(0x100) 标记扩展键。 */
static DWORD x11kc_to_rdp_scancode(uint32_t kc)
{
#define S(c) MAKE_RDP_SCANCODE(c, FALSE)
#define SE(c) MAKE_RDP_SCANCODE(c, TRUE)
    static const DWORD tab[] = {
        /* 8 */ 0,
        S(0x01), /* 9 Esc */
        S(0x02), S(0x03), S(0x04), S(0x05), S(0x06), S(0x07), S(0x08),
        S(0x09), S(0x0A), S(0x0B), S(0x0C), S(0x0D), /* 10-21: 1..= */
        S(0x0E), /* 22 BackSpace */
        S(0x0F), /* 23 Tab */
        S(0x10), S(0x11), S(0x12), S(0x13), S(0x14), S(0x15), S(0x16),
        S(0x17), S(0x18), S(0x19), /* 24-33: q..p */
        S(0x1A), S(0x1B),          /* 34-35: [ ] */
        S(0x1C),                   /* 36 Return */
        S(0x1D),                   /* 37 Control_L */
        S(0x1E), S(0x1F), S(0x20), S(0x21), S(0x22), S(0x23), S(0x24),
        S(0x25), S(0x26), S(0x27), S(0x28), /* 38-48: a..' */
        S(0x29),                   /* 49 ` */
        S(0x2A),                   /* 50 Shift_L */
        S(0x2B),                   /* 51 \ */
        S(0x2C), S(0x2D), S(0x2E), S(0x2F), S(0x30), S(0x31), S(0x32),
        S(0x33), S(0x34), S(0x35), /* 52-61: z../ */
        S(0x36),                   /* 62 Shift_R */
        S(0x37),                   /* 63 KP_* */
        S(0x38),                   /* 64 Alt_L */
        S(0x39),                   /* 65 space */
        S(0x3A),                   /* 66 CapsLock */
        S(0x3B), S(0x3C), S(0x3D), S(0x3E), S(0x3F), S(0x40), S(0x41),
        S(0x42), S(0x43), S(0x44), /* 67-76: F1-F10 */
        S(0x45),                   /* 77 NumLock */
        S(0x46),                   /* 78 ScrollLock */
        S(0x47), S(0x48), S(0x49), /* 79-81 KP_7/8/9 */
        S(0x4A),                   /* 82 KP_- */
        S(0x4B), S(0x4C), S(0x4D), /* 83-85 KP_4/5/6 */
        S(0x4E),                   /* 86 KP_+ */
        S(0x4F), S(0x50), S(0x51), /* 87-89 KP_1/2/3 */
        S(0x52),                   /* 90 KP_0 */
        S(0x53),                   /* 91 KP_. */
        0,                         /* 92 */
        0,                         /* 93 */
        S(0x56),                   /* 94 <>| (non-US) */
        S(0x57), S(0x58),          /* 95-96: F11/F12 */
        0, 0, 0, 0, 0,             /* 97-101 */
        SE(0x37),                  /* 102? PrintScreen → 见 107 */
        0,                         /* 103 */
        SE(0x1C),                  /* 104 KP_Enter */
        SE(0x1D),                  /* 105 Control_R */
        SE(0x35),                  /* 106 KP_/ */
        SE(0x37),                  /* 107 PrintScreen */
        SE(0x38),                  /* 108 Alt_R / ISO_Level3 */
        0,                         /* 109 */
        SE(0x47),                  /* 110 Home */
        SE(0x48),                  /* 111 Up */
        SE(0x49),                  /* 112 PageUp */
        SE(0x4B),                  /* 113 Left */
        SE(0x4D),                  /* 114 Right */
        SE(0x4F),                  /* 115 End */
        SE(0x50),                  /* 116 Down */
        SE(0x51),                  /* 117 PageDown */
        SE(0x52),                  /* 118 Insert */
        SE(0x53),                  /* 119 Delete */
        0, 0, 0, 0, 0, 0, 0,       /* 120-126 */
        0,                         /* 127 Pause（特殊序列，略） */
        0, 0, 0, 0,                /* 128-131 */
        S(0x7D),                   /* 132 Yen */
        SE(0x5B),                  /* 133 Super_L */
        SE(0x5C),                  /* 134 Super_R */
        SE(0x5D),                  /* 135 Menu */
    };
#undef S
#undef SE
    if (kc < 8 || kc - 8 >= sizeof tab / sizeof tab[0])
        return 0;
    return tab[kc - 8];
}

static void rdp_send_input(hb_rd *rd, rd_rdp *be, const rd_in *in)
{
    if(in->t==RD_IN_RAIL_EXEC){hb__rd_rail_launch_input(be->rail,in);free(in->text);return;}
    if(in->t==RD_IN_RAIL){hb__rd_rail_input(be->rail,in);free(in->text);return;}
    (void)rd;
    rdpContext *context = (rdpContext *)be->ctx;
    if (!context || !context->input) {
        if(in->t==RD_IN_FILE_RECEIVE||in->t==RD_IN_FILE_RECEIVE_CANCEL||in->t==RD_IN_RECEIVE_POLICY)
            hb__rd_clip_receiver_input(be->receiver,in);
        free(in->text);
        return;
    }
    rdpInput *input = context->input;
    switch (in->t) {
    case RD_IN_RAIL:case RD_IN_RAIL_EXEC:break; /* handled before the desktop input guard */
    case RD_IN_POINTER: {
        /* 位置变化 → MOVE；按钮变化 → 逐位 down/up；滚轮 → WHEEL 脉冲 */
        freerdp_input_send_mouse_event(input, PTR_FLAGS_MOVE, in->x, in->y);
        static const UINT16 btnf[3] = { PTR_FLAGS_BUTTON1, PTR_FLAGS_BUTTON3,
                                        PTR_FLAGS_BUTTON2 };
        for (int i = 0; i < 3; i++) {
            unsigned bit = 1u << i;
            if ((in->buttons & bit) && !(be->prev_buttons & bit))
                freerdp_input_send_mouse_event(input, PTR_FLAGS_DOWN | btnf[i],
                                               in->x, in->y);
            else if (!(in->buttons & bit) && (be->prev_buttons & bit))
                freerdp_input_send_mouse_event(input, btnf[i], in->x, in->y);
        }
        unsigned chg = in->buttons & ~be->prev_buttons;
        if (chg & 0x08)
            freerdp_input_send_mouse_event(input, PTR_FLAGS_WHEEL | 0x78, in->x, in->y);
        if (chg & 0x10)
            freerdp_input_send_mouse_event(input,
                                           PTR_FLAGS_WHEEL | PTR_FLAGS_WHEEL_NEGATIVE | 0x78,
                                           in->x, in->y);
        if (chg & 0x20)
            freerdp_input_send_mouse_event(input, PTR_FLAGS_HWHEEL | 0x78, in->x, in->y);
        if (chg & 0x40)
            freerdp_input_send_mouse_event(input,
                                           PTR_FLAGS_HWHEEL | PTR_FLAGS_WHEEL_NEGATIVE | 0x78,
                                           in->x, in->y);
        be->prev_buttons = in->buttons & 0x7;
        break;
    }
    case RD_IN_KEY: {
        if (in->x11kc) {
            DWORD sc = x11kc_to_rdp_scancode(in->x11kc);
            if (sc)
                freerdp_input_send_keyboard_event_ex(input, in->down, FALSE, sc);
        } else if (in->keysym >= 0x20 && in->keysym <= 0xFFFF) {
            freerdp_input_send_unicode_keyboard_event(
                input, in->down ? KBD_FLAGS_DOWN : KBD_FLAGS_RELEASE,
                (UINT16)in->keysym);
        }
        break;
    }
    case RD_IN_CLIPBOARD: {
        if (!hb__rd_clip_send(rd)) { free(in->text); break; }
        pthread_mutex_lock(&be->clip_mu);
        free(be->clip_text);
        be->clip_text = strdup(in->text);
        file_release(be->file_offer);be->file_offer=NULL;
        pthread_mutex_unlock(&be->clip_mu);
        hb__rd_clip_receiver_local_copy(be->receiver);
        clip_send_format_list(be, TRUE);
        free(in->text);
        break;
    }
    case RD_IN_FILES:
        file_offer_input(be,in);clip_send_format_list(be,TRUE);free(in->text);break;
    case RD_IN_FILES_CANCEL: {
        bool changed=false;pthread_mutex_lock(&be->clip_mu);
        if(in->x==1){
            uint64_t ids[RDP_FILE_LOCKS+1];size_t count=0;
            if(be->file_offer&&be->file_offer->id<=in->id)ids[count++]=be->file_offer->id;
            for(size_t i=0;i<RDP_FILE_LOCKS;i++)if(be->file_locks[i].offer&&be->file_locks[i].offer->id<=in->id)ids[count++]=be->file_locks[i].offer->id;
            for(size_t i=0;i<count;i++)if(file_revoke_locked(be,ids[i])){changed=true;file_event(be,ids[i],HB_RD_FILE_CANCELLED,0,0,NULL);}
        } else if(file_revoke_locked(be,in->id)){changed=true;file_event(be,in->id,HB_RD_FILE_CANCELLED,0,0,NULL);}
        pthread_mutex_unlock(&be->clip_mu);
        if(changed)clip_send_format_list(be,TRUE);break;
    }
    case RD_IN_FILE_RECEIVE:
    case RD_IN_FILE_RECEIVE_CANCEL:
    case RD_IN_RECEIVE_POLICY:
        hb__rd_clip_receiver_input(be->receiver,in);free(in->text);break;
    case RD_IN_SIZE: {
        DISPLAY_CONTROL_MONITOR_LAYOUT lay = { 0 };
        lay.Flags = DISPLAY_CONTROL_MONITOR_PRIMARY;
        lay.Width = (UINT32)in->w;
        lay.Height = (UINT32)in->h;
        lay.Orientation = ORIENTATION_LANDSCAPE;
        lay.DesktopScaleFactor = desktop_scale(in->desktop_scale);
        lay.DeviceScaleFactor = device_scale(in->device_scale);
        lay.PhysicalWidth = physical_mm(in->w,lay.DesktopScaleFactor);
        lay.PhysicalHeight = physical_mm(in->h,lay.DesktopScaleFactor);
        pthread_mutex_lock(&be->display_mu);
        be->pending_display=lay; be->display_pending=true; send_pending_display(be);
        pthread_mutex_unlock(&be->display_mu);
        break;
    }
    case RD_IN_QUALITY:
        break; /* RDP 画质改动下次连接生效 */
    }
}

/* ---------- 错误映射 ---------- */

static void rdp_init_log(void)
{
    /* 预期路径（证书询问、Kerberos 探测、登录失败）也会产生 ERROR 日志；
     * 技术细节已通过 ERROR 事件的 text2 上报，这里彻底静音。 */
#ifdef __linux__
    freerdp_register_addin_provider(freerdp_channels_load_static_addin_entry, 0);
#endif
    WLog_SetLogLevel(WLog_GetRoot(), WLOG_OFF);
}

static hb_rd_err classify_rdp_error(UINT32 code, bool connected)
{
    const char *name = freerdp_get_last_error_name(code);
    if (code == FREERDP_ERROR_SUCCESS ||
        (connected && code == FREERDP_ERROR_CONNECT_TRANSPORT_FAILED))
        return HB_RD_ERR_DISCONNECTED;
    if (!name) return HB_RD_ERR_PROTOCOL;
    /* 按错误名归类 */
    if (strstr(name, "AUTHENTICATION") || strstr(name, "LOGON") ||
        strstr(name, "ACCESS_DENIED") || strstr(name, "ACCOUNT") ||
        strstr(name, "PASSWORD"))
        return HB_RD_ERR_AUTH;
    if (strstr(name, "CERT") || strstr(name, "TLS") || strstr(name, "SECURITY"))
        return HB_RD_ERR_TLS;
    if (strstr(name, "DNS") || strstr(name, "NAME") || strstr(name, "REFUSED"))
        return HB_RD_ERR_REFUSED;
    if (strstr(name, "TIMEOUT") || strstr(name, "TIMED_OUT"))
        return HB_RD_ERR_TIMEOUT;
    if (strstr(name, "CONNECT"))
        return HB_RD_ERR_REFUSED;
    if (strstr(name, "TRANSPORT"))
        return HB_RD_ERR_DISCONNECTED;
    return HB_RD_ERR_PROTOCOL;
}

static hb_rd_err map_last_error(hb_rd *rd, char *det, size_t dlen)
{
    rd_rdp *be = bep(rd);
    UINT32 code = freerdp_get_last_error((rdpContext *)be->ctx);
    const char *name = freerdp_get_last_error_name(code);
    const char *str = freerdp_get_last_error_string(code);
    snprintf(det, dlen, "%s (%s)", str ? str : "?", name ? name : "?");
    return classify_rdp_error(code, be->connected);
}

/* ---------- worker ---------- */

void hb__rd_rdp_abort(hb_rd *rd)
{
    rd_rdp *be = bep(rd);
    if (!be)
        return;
    pthread_mutex_lock(&be->mu);
    if (be->ctx)
        freerdp_abort_connect_context((rdpContext *)be->ctx);
    pthread_mutex_unlock(&be->mu);
}

/* Retry only a trusted server's failed graphics/transport negotiation, once.
 * Authentication, TLS, certificate rejection and cancellation never retry. */
static bool rdp_can_retry_depth(hb_rd *rd)
{
    rd_rdp *be = bep(rd);
    if (be->force_32 || be->connected || hb__rd_closing(rd) ||
        !*be->accepted_fp || !rd->password ||
        (rd->o.color_depth != 8 && rd->o.color_depth != 16 && rd->o.color_depth != 24))
        return false;
    switch (freerdp_get_last_error(be->ctx)) {
    case FREERDP_ERROR_SUCCESS:
    case FREERDP_ERROR_CONNECT_FAILED:
    case FREERDP_ERROR_CONNECT_UNDEFINED:
    case FREERDP_ERROR_CONNECT_TRANSPORT_FAILED:
    case FREERDP_ERROR_MCS_CONNECT_INITIAL_ERROR:
    case MAKE_FREERDP_ERROR(ERRINFO, ERRINFO_GRAPHICS_MODE_NOT_SUPPORTED):
    case MAKE_FREERDP_ERROR(ERRINFO, ERRINFO_GRAPHICS_SUBSYSTEM_FAILED):
    case MAKE_FREERDP_ERROR(ERRINFO, ERRINFO_BAD_CAPABILITIES):
        return true;
    default:
        return false;
    }
}

static bool rdp_run_attempt(hb_rd *rd, bool force_32)
{
    rd_rdp *be = bep(rd);
    be->unattended_auth_used=false;
    be->force_32 = force_32;
    be->connected = false;
    bool retry = false;

    RDP_CLIENT_ENTRY_POINTS ep = { 0 };
    ep.Size = sizeof ep;
    ep.Version = RDP_CLIENT_INTERFACE_VERSION;
    ep.GlobalInit = hb_rdp_global_init;
    ep.GlobalUninit = hb_rdp_global_uninit;
    /* client-common 要求 ContextSize 不小于私有 rdpClientContext(~3KB) */
    ep.ContextSize = 4096;
    ep.ClientNew = hb_rdp_client_new;
    ep.ClientFree = hb_rdp_client_free;
    ep.ClientStart = hb_rdp_client_start;
    ep.ClientStop = hb_rdp_client_stop;

    rdpContext *context = freerdp_client_context_new(&ep);
    if (!context) {
        hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("无法创建 FreeRDP 上下文"), NULL);
        return false;
    }
    rdp_map_put(context, rd);
    pthread_mutex_lock(&be->mu);
    be->ctx = context;
    pthread_mutex_unlock(&be->mu);
    be->instance = context->instance;

    rdpSettings *s = context->settings;
    freerdp_settings_set_string(s, FreeRDP_ServerHostname, rd->o.host);
    freerdp_settings_set_uint32(s, FreeRDP_ServerPort, (UINT32)rd->o.port);
    freerdp_settings_set_string(s, FreeRDP_Username,
                                rd->o.user ? rd->o.user : "");
    if (rd->password)
        freerdp_settings_set_string(s, FreeRDP_Password, rd->password);
    freerdp_settings_set_string(s, FreeRDP_Domain,
                                rd->o.domain ? rd->o.domain : "");
    apply_initial_display(s,&rd->o);
    freerdp_settings_set_uint32(s, FreeRDP_ColorDepth, 32);
    freerdp_settings_set_bool(s, FreeRDP_NlaSecurity, TRUE);
    freerdp_settings_set_bool(s, FreeRDP_TlsSecurity, TRUE);
    freerdp_settings_set_bool(s, FreeRDP_RdpSecurity, FALSE);
    freerdp_settings_set_bool(s, FreeRDP_RedirectClipboard, TRUE);
    freerdp_settings_set_bool(s, FreeRDP_SupportDisplayControl, TRUE);
    /* Keep GFX available at every requested depth: GNOME Remote Desktop rejects
     * clients without it. Legacy bitmap depth is negotiated independently;
     * servers requiring 32bpp can select it or use the bounded fallback.
     * AVC is advertised only with a working decoder, independently of GFX. */
    freerdp_settings_set_bool(s, FreeRDP_SupportGraphicsPipeline, TRUE);
    freerdp_settings_set_bool(s, FreeRDP_GfxProgressive, TRUE);
    BOOL avc = FALSE;
#if defined(__APPLE__) && defined(WITH_VIDEOTOOLBOX)
    avc = freerdp_videotoolbox_available();
#endif
    freerdp_settings_set_bool(s, FreeRDP_GfxH264, avc);
    /* Native AVC420 is validated separately from AVC444's two-stream packing. */
    freerdp_settings_set_bool(s, FreeRDP_GfxAVC444, FALSE);
    freerdp_settings_set_bool(s, FreeRDP_GfxAVC444v2, FALSE);
    freerdp_settings_set_bool(s, FreeRDP_SupportDynamicChannels, TRUE);
    freerdp_settings_set_bool(s, FreeRDP_AutoReconnectionEnabled, FALSE);
    {
        int64_t tmo_ms = (int64_t)(rd->o.connect_timeout_s > 0 ? rd->o.connect_timeout_s : 15) * 1000;
        if (tmo_ms > 0xFFFFFFFFLL) tmo_ms = 0xFFFFFFFFLL;
        freerdp_settings_set_uint32(s, FreeRDP_TcpConnectTimeout, (UINT32)tmo_ms);
    }
#if defined(__APPLE__) || defined(HAVE_PULSE)
    freerdp_settings_set_bool(s, FreeRDP_AudioPlayback, hb_platform_probe(HB_PLATFORM_AUDIO) == HB_OK);
#else
    freerdp_settings_set_bool(s, FreeRDP_AudioPlayback, !hb_platform_registered() && rd->o.audio);
#endif
    freerdp_settings_set_uint32(s, FreeRDP_AuthenticationLevel, 2);
    if (rd->o.freerdp_config_dir)
        freerdp_settings_set_string(s, FreeRDP_ConfigPath,
                                    rd->o.freerdp_config_dir);
    if (rd->o.tls_hostname)
        freerdp_settings_set_string(s, FreeRDP_CertificateName,
                                    rd->o.tls_hostname);
    freerdp_client_add_static_channel(s, 1, (const char *[]){ "cliprdr" });
    if(rd->o.remote_app)freerdp_client_add_static_channel(s,1,(const char *[]){RAIL_SVC_CHANNEL_NAME});
#ifdef __APPLE__
    freerdp_client_add_static_channel(s, 1, (const char *[]){ "rdpsnd" });
    freerdp_client_add_static_channel(s, 1, (const char *[]){ "rdpdr" });
#endif
    freerdp_client_add_dynamic_channel(s, 1, (const char *[]){ "disp" });
    freerdp_client_add_dynamic_channel(s, 1, (const char *[]){ "rdpgfx" });
#ifdef __APPLE__
    freerdp_client_add_dynamic_channel(s, 1, (const char *[]){ "HarborHelper" });
    freerdp_client_add_dynamic_channel(s, 1, (const char *[]){ "HarborAgent" });
#endif

    /* WinPR 3.32 on macOS copies the initial fd into both pipe slots but
     * detaches only the read slot on CloseHandle. Attach after creation so
     * the write slot stays invalid and hb_rd_free alone owns cmd_r. */
    HANDLE wake = CreateFileDescriptorEventA(NULL, FALSE, FALSE, -1, WINPR_FD_READ);
    if (!wake || SetEventFileDescriptor(wake, rd->cmd_r, WINPR_FD_READ) < 0) {
        hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("无法创建 FreeRDP 上下文"),
                     "command event setup failed");
        goto out;
    }
    if (hb__rd_closing(rd))
        goto out;
    if(!apply_remote_application(s,&rd->o)){
        hb__rd_error(rd,HB_RD_ERR_PROTOCOL,HB_TR("无法创建 FreeRDP 上下文"),"RemoteApp configuration failed");goto out;
    }
    if(rd->o.remote_app){
        be->rail=hb__rd_rail_new(rd,context);
        if(!be->rail){hb__rd_error(rd,HB_RD_ERR_PROTOCOL,HB_TR("无法创建 FreeRDP 上下文"),"RAIL initialization failed");goto out;}
    }
    if (!hb__rd_conn_guard_start(rd)) {
        hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("无法创建 FreeRDP 上下文"), "watchdog unavailable");
        goto out;
    }
    int r = freerdp_client_start(context);
    hb__rd_conn_guard_stop(rd);
    if (r != 0 || !be->connected) {
        bool timed_out = hb__rd_conn_timed_out(rd);
        if (!timed_out && rdp_can_retry_depth(rd)) {
            retry = true;
            goto out;
        }
        char det[512] = { 0 };
        hb_rd_err err;
        if (timed_out)
            err = HB_RD_ERR_TIMEOUT, snprintf(det, sizeof det, "handshake timeout");
        else if (*be->fp && rd->closing)
            err = HB_RD_ERR_CERT_REJECTED,
            snprintf(det, sizeof det, "certificate rejected");
        else if (rd->closing)
            err = HB_RD_ERR_CANCELLED, snprintf(det, sizeof det, "closed");
        else
            err = map_last_error(rd, det, sizeof det);
        const char *cn =
            err == HB_RD_ERR_AUTH           ? HB_TR("认证失败：用户名或密码错误")
            : err == HB_RD_ERR_TLS          ? HB_TR("TLS/加密协商失败")
            : err == HB_RD_ERR_TIMEOUT      ? HB_TR("连接超时")
            : err == HB_RD_ERR_CERT_REJECTED ? HB_TR("证书被拒绝")
            : err == HB_RD_ERR_CANCELLED    ? HB_TR("已取消")
            : err == HB_RD_ERR_REFUSED      ? HB_TR("无法连接到服务器")
                                            : HB_TR("RDP 协议错误");
        hb__rd_error(rd, err, cn, det);
        goto out;
    }

    /* 事件循环 */
    while (!hb__rd_closing(rd)) {
        hb__rd_clip_receiver_tick(be->receiver);
        hb__rd_rail_tick(be->rail,GetTickCount64());
        HANDLE handles[32];
        DWORD n = freerdp_get_event_handles(context, handles, 31);
        if (n == (DWORD)-1) {
            if (!hb__rd_closing(rd))
                hb__rd_error(rd, HB_RD_ERR_DISCONNECTED, HB_TR("连接中断"),
                             "freerdp_get_event_handles failed");
            goto out;
        }
        handles[n] = wake;
        DWORD w = WaitForMultipleObjects(n + 1, handles, FALSE,
                                         hb__rd_in_pending(rd) ? 0 : 500);
        if (w == WAIT_FAILED)
            break;
        if (!freerdp_check_event_handles(context)) {
            if (freerdp_get_last_error(context) == FREERDP_ERROR_SUCCESS ||
                hb__rd_closing(rd))
                break;
            char det[512] = { 0 };
            hb_rd_err e2 = map_last_error(rd, det, sizeof det);
            hb__rd_error(rd, e2,
                         e2 == HB_RD_ERR_AUTH ? HB_TR("认证失败：用户名或密码错误")
                                              : HB_TR("连接中断"),
                         det);
            goto out;
        }
        UINT64 received = 0;
        if (freerdp_get_stats(context->rdp, &received, NULL, NULL, NULL))
            atomic_store(&rd->rdp_received, received);
        /* 输入 */
        rd_in in[64];
        size_t cnt = hb__rd_in_drain(rd, in, 64);
        for (size_t i = 0; i < cnt; i++)
            rdp_send_input(rd, be, &in[i]);
        hb__rd_in_drain_fd(rd);
    }

    if (be->connected && !hb__rd_closing(rd))
        hb__rd_error(rd, HB_RD_ERR_DISCONNECTED, HB_TR("连接中断"), "session ended");
out:
    freerdp_client_stop(context);
    hb_rd_agent_revoke(rd);
    hb__rd_rail_free(be->rail);be->rail=NULL;
    if (wake)
        CloseHandle(wake);
    pthread_mutex_lock(&be->mu);
    be->ctx = NULL;
    pthread_mutex_unlock(&be->mu);
    rdp_map_del(context);
    freerdp_client_context_free(context);
    return retry;
}

void hb__rd_rdp_run(hb_rd *rd)
{
    rd_rdp *be = calloc(1, sizeof *be);
    if (!be) {
        hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("无法创建 FreeRDP 上下文"), NULL);
        return;
    }
    be->rd = rd;
    pthread_mutex_init(&be->mu, NULL);
    pthread_mutex_init(&be->clip_mu, NULL);
    pthread_mutex_init(&be->display_mu, NULL);
    rd->be = be;

    static pthread_once_t log_once = PTHREAD_ONCE_INIT;
    pthread_once(&log_once, rdp_init_log);
    hb__rd_stage(rd, HB_RD_STAGE_TRANSPORT, HB_TR("正在连接…"));
    if (rdp_run_attempt(rd, false) && !hb__rd_closing(rd)) {
        hb__rd_stage(rd, HB_RD_STAGE_TRANSPORT,
                     HB_TR("低色深协商失败，正在尝试 32-bit…"));
        rdp_run_attempt(rd, true);
    }
}

void hb__rd_rdp_destroy(hb_rd *rd)
{
    rd_rdp *be = bep(rd);
    if (!be)
        return;
    file_reset_locked(be);
    hb__rd_clip_receiver_free(be->receiver);
    pthread_mutex_destroy(&be->mu);
    pthread_mutex_destroy(&be->clip_mu);
    pthread_mutex_destroy(&be->display_mu);
    free(be->clip_text);
    free(be);
    rd->be = NULL;
}
