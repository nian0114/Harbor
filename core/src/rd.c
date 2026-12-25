/* rd.c — FR-07 远程桌面公共管线：事件队列、帧缓冲、输入队列、答复通道、worker 管理 */

#include "rd_priv.h"
#include "harbor/common.h"
#ifdef __APPLE__
#include "agent_identity.h"
#include <Security/Security.h>

SecIdentityRef hb_agent_create_identity(uint8_t fingerprint[32])
{
    EVP_PKEY *key=NULL;
    X509 *cert=NULL;
    if (!fingerprint || !hb_agent_identity(&key,&cert,fingerprint)) return NULL;
    unsigned char *der=NULL,*priv=NULL;
    int n=i2d_X509(cert,&der),m=i2d_PrivateKey(key,&priv);
    X509_free(cert);
    EVP_PKEY_free(key);
    CFDataRef bytes=n>0 ? CFDataCreate(NULL,der,n) : NULL;
    CFDataRef secret=m>0 ? CFDataCreateWithBytesNoCopy(NULL,priv,m,kCFAllocatorNull) : NULL;
    const void *names[]={kSecAttrKeyType,kSecAttrKeyClass};
    const void *values[]={kSecAttrKeyTypeRSA,kSecAttrKeyClassPrivate};
    CFDictionaryRef attrs=CFDictionaryCreate(NULL,names,values,2,NULL,NULL);
    SecCertificateRef leaf=bytes ? SecCertificateCreateWithData(NULL,bytes) : NULL;
    SecKeyRef signing=secret && attrs ? SecKeyCreateWithData(secret,attrs,NULL) : NULL;
    SecIdentityRef identity=leaf && signing ? SecIdentityCreate(NULL,leaf,signing) : NULL;
    if (signing) CFRelease(signing);
    if (leaf) CFRelease(leaf);
    if (attrs) CFRelease(attrs);
    if (secret) CFRelease(secret);
    if (bytes) CFRelease(bytes);
    OPENSSL_clear_free(priv,m>0?(size_t)m:0);
    OPENSSL_free(der);
    return identity;
}
#endif

#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <time.h>
#include <sodium.h>
#include "cJSON.h"

/* ---------- 小工具 ---------- */

static int mkpipe_nonblock(int fds[2])
{
    if (pipe(fds) != 0)
        return -1;
    for (int i = 0; i < 2; i++) {
        int fl = fcntl(fds[i], F_GETFL);
        fcntl(fds[i], F_SETFL, fl | O_NONBLOCK);
    }
    return 0;
}

static char *xstrdup(const char *s)
{
    return s ? strdup(s) : NULL;
}

/* ---------- options 深拷贝 ---------- */
static bool remote_app_text(const char *text,size_t limit)
{
    if(!text)return true;
    size_t size=strnlen(text,limit+1);if(size>limit)return false;
    for(size_t i=0;i<size;i++)if((unsigned char)text[i]<32||(unsigned char)text[i]==127)return false;
    return true;
}

bool hb__rd_opts_copy(hb_rd *rd, const hb_rd_opts *o)
{
    memset(&rd->o, 0, sizeof rd->o);
    if(!remote_app_text(o->remote_app,4096)||!remote_app_text(o->remote_app_arguments,8192)||!remote_app_text(o->remote_app_directory,4096))return false;
    if(o->remote_app ? (!*o->remote_app||o->proto!=HB_RD_RDP||o->view_only) : (o->remote_app_arguments||o->remote_app_directory||o->remote_app_local_move||o->remote_app_avc420))return false;
    rd->o.proto = o->proto;
    rd->o.port = o->port;
    rd->o.quality = o->quality;
    rd->o.view_only = o->view_only;
    rd->o.width = o->width;
    rd->o.height = o->height;
    rd->o.desktop_scale_factor = o->desktop_scale_factor;
    rd->o.device_scale_factor = o->device_scale_factor;
    rd->o.color_depth = o->color_depth;
    rd->o.audio = o->audio;
    rd->o.clipboard = o->clipboard;
    rd->o.noninteractive = o->noninteractive;
    rd->o.remote_app_local_move = o->remote_app_local_move;
    rd->o.remote_app_avc420 = o->remote_app_avc420;
    atomic_init(&rd->view_only,o->view_only);
    atomic_init(&rd->helper_catalog,0);
    atomic_init(&rd->clipboard_policy,o->clipboard);
    atomic_init(&rd->audio_enabled,o->audio);
    atomic_init(&rd->audio_bytes,0);
    atomic_init(&rd->rdp_received,0);
    atomic_init(&rd->h264_frames,0);
    atomic_init(&rd->h264_hardware,false);
    atomic_init(&rd->file_offer_sequence,0);
    atomic_init(&rd->receive_epoch,0);
    atomic_init(&rd->rail_window_sequence,0);
    atomic_init(&rd->rail_control_epoch,0);
    atomic_init(&rd->rail_launch_sequence,0);
    atomic_init(&rd->rail_launch_ready,false);
    atomic_init(&rd->rail_launch_pending,o->remote_app!=NULL);
    rd->o.connect_timeout_s = o->connect_timeout_s > 0 ? o->connect_timeout_s : 15;
    rd->o.host = xstrdup(o->host);
    rd->o.user = xstrdup(o->user);
    rd->o.domain = xstrdup(o->domain);
    rd->o.cert_fp = xstrdup(o->cert_fp);
    rd->o.tls_hostname = xstrdup(o->tls_hostname);
    rd->o.freerdp_config_dir = xstrdup(o->freerdp_config_dir);
    rd->o.remote_app=xstrdup(o->remote_app);rd->o.remote_app_arguments=xstrdup(o->remote_app_arguments);rd->o.remote_app_directory=xstrdup(o->remote_app_directory);
    if((o->remote_app&&!rd->o.remote_app)||(o->remote_app_arguments&&!rd->o.remote_app_arguments)||(o->remote_app_directory&&!rd->o.remote_app_directory))return false;
    if (o->password)
        rd->password = hb_secret_strdup(o->password);
    return true;
}

void hb__rd_opts_free(hb_rd *rd)
{
    free((char *)rd->o.host);
    free((char *)rd->o.user);
    free((char *)rd->o.domain);
    free((char *)rd->o.cert_fp);
    free((char *)rd->o.tls_hostname);
    free((char *)rd->o.freerdp_config_dir);
    free((char *)rd->o.remote_app);free((char *)rd->o.remote_app_arguments);free((char *)rd->o.remote_app_directory);
    hb__rd_wipe_password(rd);
}

void hb__rd_wipe_password(hb_rd *rd)
{
    if (rd->password) {
        sodium_free(rd->password);
        rd->password = NULL;
    }
    rd->o.password = NULL;
}

/* ---------- 事件队列 ---------- */

static void ev_notify(hb_rd *rd)
{
    uint8_t b = 'e';
    ssize_t r = write(rd->ev_w, &b, 1);
    (void)r;
}

static rd_ev_node *pending_rail_image(hb_rd *rd,const hb_rd_event *ev,size_t *bytes)
{
    rd_ev_node *latest=NULL;
    for(rd_ev_node *pending=rd->ev_head;pending;pending=pending->next){
        const hb_rd_event *previous=&pending->ev;
        if(previous->type!=HB_RD_EV_RAIL)continue;
        if(bytes&&previous->code==HB_RD_RAIL_WINDOW_FRAME)*bytes+=(size_t)previous->w*previous->h*4;
        if(previous->code==HB_RD_RAIL_CLEARED||
           (previous->code==HB_RD_RAIL_WINDOW_DELETED&&previous->id==ev->id))latest=NULL;
        else if(previous->code==ev->code&&previous->id==ev->id&&previous->done==ev->done&&
                (ev->code==HB_RD_RAIL_WINDOW_FRAME||previous->x==ev->x))latest=pending;
    }
    return latest;
}

static void merge_rail_damage(hb_rd_event *dst,const hb_rd_event *src)
{
    dst->total+=src->total;
    if(!src->hx||!dst->hx||src->w!=dst->w||src->h!=dst->h)
        dst->x=dst->y=dst->hx=dst->hy=0;
    else {
        if(src->x<dst->x)dst->x=src->x;
        if(src->y<dst->y)dst->y=src->y;
        if(src->hx>dst->hx)dst->hx=src->hx;
        if(src->hy>dst->hy)dst->hy=src->hy;
    }
}

bool hb__rd_patch_rail_frame(hb_rd *rd,const hb_rd_event *frame,const uint8_t *pixels,size_t stride)
{
    if(frame->type!=HB_RD_EV_RAIL||frame->code!=HB_RD_RAIL_WINDOW_FRAME||!pixels||
       frame->x<0||frame->y<0||frame->hx<=frame->x||frame->hy<=frame->y||
       frame->hx>frame->w||frame->hy>frame->h||stride<(size_t)frame->w*4)return false;
    const size_t row=(size_t)(frame->hx-frame->x)*4;
    // Bound the copy under ev_mu. Large snapshots are built outside the lock.
    if(row*(frame->hy-frame->y)>256u*1024)return false;
    pthread_mutex_lock(&rd->ev_mu);
    rd_ev_node *pending=pending_rail_image(rd,frame,NULL);
    bool patch=pending&&pending->ev.px&&pending->ev.w==frame->w&&pending->ev.h==frame->h;
    if(patch){
        for(size_t y=frame->y;y<(size_t)frame->hy;y++)
            memcpy(pending->ev.px+(y*frame->w+frame->x)*4,pixels+y*stride+frame->x*4,row);
        merge_rail_damage(&pending->ev,frame);
    }
    pthread_mutex_unlock(&rd->ev_mu);
    return patch;
}

/* 在 ev_mu 下调用：把 ev 挂队尾。ev 内 malloc 字段由队列接管。 */
static bool ev_push_locked(hb_rd *rd, hb_rd_event *ev)
{
    if(ev->type==HB_RD_EV_RAIL&&(ev->code==HB_RD_RAIL_WINDOW_ICON||ev->code==HB_RD_RAIL_WINDOW_FRAME)){
        size_t bytes=0;
        rd_ev_node *latest=pending_rail_image(rd,ev,&bytes);
        if(ev->code==HB_RD_RAIL_WINDOW_FRAME){
            if(latest)bytes-=(size_t)latest->ev.w*latest->ev.h*4;
            if(bytes+(size_t)ev->w*ev->h*4>128u*1024*1024){hb_rd_event_clear(ev);return false;}
            if(latest&&ev->px)merge_rail_damage(ev,&latest->ev);
        }
        if(latest){hb_rd_event_clear(&latest->ev);latest->ev=*ev;return true;}
    }
    if(ev->type==HB_RD_EV_RAIL&&ev->code==HB_RD_RAIL_WINDOW){
        rd_ev_node *latest=NULL;
        for(rd_ev_node *pending=rd->ev_head;pending;pending=pending->next){
            if(pending->ev.type!=HB_RD_EV_RAIL)continue;
            if(pending->ev.code==HB_RD_RAIL_CLEARED||
               ((pending->ev.code==HB_RD_RAIL_WINDOW_DELETED||pending->ev.code==HB_RD_RAIL_LOCAL_MOVE)&&pending->ev.id==ev->id))latest=NULL;
            else if(pending->ev.code==HB_RD_RAIL_WINDOW&&pending->ev.id==ev->id)latest=pending;
        }
        if(latest){hb_rd_event_clear(&latest->ev);latest->ev=*ev;return true;}
    }
    if((ev->type==HB_RD_EV_FILE_CLIPBOARD&&ev->code==HB_RD_FILE_PROGRESS)||
       (ev->type==HB_RD_EV_FILE_RECEIVE&&ev->code==HB_RD_RECEIVE_PROGRESS)){
        for(rd_ev_node *pending=rd->ev_head;pending;pending=pending->next){
            if(pending->ev.type==ev->type&&pending->ev.code==ev->code&&pending->ev.id==ev->id){
                pending->ev.done=ev->done;pending->ev.total=ev->total;hb_rd_event_clear(ev);return true;
            }
        }
    }
    rd_ev_node *n = calloc(1, sizeof *n);
    if (!n) {
        hb_rd_event_clear(ev);
        return false;
    }
    n->ev = *ev;
    if (ev->type == HB_RD_EV_FRAME) {
        if (rd->ev_frame) {
            /* 合并损坏并集 */
            hb_rd_event *f = &rd->ev_frame->ev;
            int x2 = f->x + f->w, y2 = f->y + f->h;
            int nx2 = ev->x + ev->w, ny2 = ev->y + ev->h;
            f->x = f->x < ev->x ? f->x : ev->x;
            f->y = f->y < ev->y ? f->y : ev->y;
            f->w = (x2 > nx2 ? x2 : nx2) - f->x;
            f->h = (y2 > ny2 ? y2 : ny2) - f->y;
            free(n);
            return true;
        }
        rd->ev_frame = n;
    }
    if (rd->ev_tail)
        rd->ev_tail->next = n;
    else
        rd->ev_head = n;
    rd->ev_tail = n;
    return true;
}

bool hb__rd_push_owned(hb_rd *rd, hb_rd_event *ev)
{
    pthread_mutex_lock(&rd->ev_mu);
    bool accepted=ev_push_locked(rd, ev);
    pthread_mutex_unlock(&rd->ev_mu);
    ev_notify(rd);
    return accepted;
}

void hb__rd_push(hb_rd *rd, const hb_rd_event *ev)
{
    hb_rd_event c = *ev;
    c.px = NULL;
    c.text = c.text ? strdup(c.text) : NULL;
    c.text2 = c.text2 ? strdup(c.text2) : NULL;
    hb__rd_push_owned(rd, &c);
}

void hb__rd_stage(hb_rd *rd, hb_rd_stage stage, const char *text)
{
    hb_rd_event ev = { .type = HB_RD_EV_STAGE, .code = stage, .text = (char *)text };
    hb__rd_push(rd, &ev);
}

void hb__rd_error(hb_rd *rd, hb_rd_err code, const char *cn, const char *detail)
{
    hb_rd_event ev = { .type = HB_RD_EV_ERROR,
                       .code = code,
                       .text = (char *)cn,
                       .text2 = (char *)detail };
    hb__rd_push(rd, &ev);
}

void hb__rd_connected(hb_rd *rd, int w, int h, const char *name, const char *sec)
{
    atomic_store(&rd->connected_once, true);
    hb_rd_event ev = { .type = HB_RD_EV_CONNECTED,
                       .w = w,
                       .h = h,
                       .text = (char *)name,
                       .text2 = (char *)sec };
    hb__rd_push(rd, &ev);
}

void hb__rd_color_depth(hb_rd *rd, int actual)
{
    hb_rd_event ev = { .type = HB_RD_EV_COLOR_DEPTH,
                       .code = actual, .x = rd->o.color_depth };
    hb__rd_push(rd, &ev);
}

void hb__rd_resize(hb_rd *rd, int w, int h)
{
    hb_rd_event ev = { .type = HB_RD_EV_RESIZE, .w = w, .h = h };
    hb__rd_push(rd, &ev);
}

void hb__rd_frame(hb_rd *rd, int x, int y, int w, int h)
{
    hb_rd_event ev = { .type = HB_RD_EV_FRAME, .x = x, .y = y, .w = w, .h = h };
    hb__rd_push_owned(rd, &ev);
}

void hb__rd_clipboard(hb_rd *rd, const char *utf8)
{
    if (!hb__rd_clip_receive(rd)) return;
    hb_rd_event ev = { .type = HB_RD_EV_CLIPBOARD, .text = (char *)utf8 };
    hb__rd_push(rd, &ev);
}

void hb__rd_cursor(hb_rd *rd, int w, int h, int hx, int hy, const uint8_t *bgra)
{
    hb_rd_event ev = { .type = HB_RD_EV_CURSOR, .w = w, .h = h, .hx = hx, .hy = hy };
    ev.px = malloc((size_t)w * h * 4);
    if (!ev.px)
        return;
    memcpy(ev.px, bgra, (size_t)w * h * 4);
    hb__rd_push_owned(rd, &ev);
}

void hb__rd_exit(hb_rd *rd)
{
    pthread_mutex_lock(&rd->rp_mu);
    rd->pairing_ended=true;
    hb_pair_clear(&rd->pairing,NULL);
    pthread_mutex_unlock(&rd->rp_mu);
    hb_rd_event ev = { .type = HB_RD_EV_EXIT };
    pthread_mutex_lock(&rd->ev_mu);
    rd->exited = true;
    ev_push_locked(rd, &ev);
    pthread_mutex_unlock(&rd->ev_mu);
    ev_notify(rd);
}

int hb_rd_event_fd(hb_rd *rd)
{
    return rd->ev_r;
}

bool hb_rd_next_event(hb_rd *rd, hb_rd_event *ev)
{
    pthread_mutex_lock(&rd->ev_mu);
    rd_ev_node *n = rd->ev_head;
    if (!n) {
        /* 队列空：持锁抽干通知管道。ev_notify 每事件写一字节且不读，
         * 不抽干的话 fd 永久可读，UI 的 fd 源会一直空转。持锁是因为
         * 生产者是入队(锁内)→写字节(锁外)：排干期间它拿不到锁，它写进
         * 管道的任何字节必然对应我们解锁后入队的事件 —— 不会丢唤醒。 */
        uint8_t buf[256];
        while (read(rd->ev_r, buf, sizeof buf) > 0)
            ;
        pthread_mutex_unlock(&rd->ev_mu);
        return false;
    }
    rd->ev_head = n->next;
    if (rd->ev_tail == n)
        rd->ev_tail = NULL;
    if (rd->ev_frame == n)
        rd->ev_frame = NULL;
    *ev = n->ev;
    free(n);
    pthread_mutex_unlock(&rd->ev_mu);
    /* 队列可能空了：管道字节无妨，UI 反正 next_event 到 false 为止 */
    return true;
}

void hb_rd_event_clear(hb_rd_event *ev)
{
    if (!ev)
        return;
    free(ev->text);
    free(ev->text2);
    free(ev->px);
    memset(ev, 0, sizeof *ev);
}

/* ---------- 帧缓冲 ---------- */

bool hb__rd_fb_update(hb_rd *rd, const uint8_t *src, int src_stride,
                      int w, int h, int x, int y, int dw, int dh)
{
    pthread_mutex_lock(&rd->fb_mu);
    if (w != rd->fb_w || h != rd->fb_h) {
        int stride = w * 4;
        uint8_t *nb = realloc(rd->fb, (size_t)stride * h);
        if (!nb) {
            pthread_mutex_unlock(&rd->fb_mu);
            return false;
        }
        /* A server may send only a dirty rectangle after allocating/resizing.
         * Pixels outside it must start black, never expose reused heap bytes. */
        memset(nb, 0, (size_t)stride * h);
        rd->fb = nb;
        rd->fb_w = w;
        rd->fb_h = h;
        rd->fb_stride = stride;
    }
    for (int row = 0; row < dh; row++) {
        const uint8_t *s = src + (size_t)(y + row) * src_stride + (size_t)x * 4;
        uint8_t *d = rd->fb + (size_t)(y + row) * rd->fb_stride + (size_t)x * 4;
        memcpy(d, s, (size_t)dw * 4);
    }
    rd->fb_ready = true;
    pthread_mutex_unlock(&rd->fb_mu);
    hb__rd_frame(rd, x, y, dw, dh);
    return true;
}

bool hb_rd_fb_lock(hb_rd *rd, const uint8_t **px, int *w, int *h, int *stride)
{
    pthread_mutex_lock(&rd->fb_mu);
    if (!rd->fb_ready || !rd->fb) {
        pthread_mutex_unlock(&rd->fb_mu);
        return false;
    }
    if (px)
        *px = rd->fb;
    if (w)
        *w = rd->fb_w;
    if (h)
        *h = rd->fb_h;
    if (stride)
        *stride = rd->fb_stride;
    return true;
}

void hb_rd_fb_unlock(hb_rd *rd)
{
    pthread_mutex_unlock(&rd->fb_mu);
}

/* ---------- 输入队列 ---------- */

#define RD_IN_CAP 4096 /* 指针事件上限（软上限：按钮转移/键/剪贴板仍可超限） */

static bool in_enqueue(hb_rd *rd, const rd_in *in)
{
    pthread_mutex_lock(&rd->in_mu);
    /* Recheck under the setter's lock: an input caller may have passed its
     * fast gate immediately before another thread enabled read-only mode. */
    if (atomic_load(&rd->view_only) &&
        (in->t == RD_IN_POINTER || in->t == RD_IN_KEY || in->t == RD_IN_CLIPBOARD || in->t == RD_IN_FILES || in->t == RD_IN_RAIL || in->t == RD_IN_RAIL_EXEC)) {
        free(in->text);
        pthread_mutex_unlock(&rd->in_mu);
        return false;
    }
    if(in->t==RD_IN_FILES&&!hb__rd_clip_send(rd)){
        free(in->text);pthread_mutex_unlock(&rd->in_mu);return false;
    }
    /* 指针移动合并：队尾同为 POINTER 且 buttons 相同 → 只更新坐标。
     * 按钮变化绝不合并（每次按钮转移都必须到达对端）。 */
    if (in->t == RD_IN_POINTER && rd->in_len > 0) {
        rd_in *tail = &rd->in_q[rd->in_len - 1];
        if (tail->t == RD_IN_POINTER && tail->buttons == in->buttons) {
            tail->x = in->x;
            tail->y = in->y;
            pthread_mutex_unlock(&rd->in_mu);
            return true;
        }
    }
    /* 满：纯移动（buttons 与上一条入队 POINTER 相同）丢弃；
     * 按钮转移、键、剪贴板仍放行——它们稀少且不可丢。 */
    if (rd->in_len >= RD_IN_CAP && in->t == RD_IN_POINTER &&
        in->buttons == rd->in_last_ptr_buttons) {
        pthread_mutex_unlock(&rd->in_mu);
        return false;
    }
    if (rd->in_len == rd->in_cap) {
        size_t nc = rd->in_cap ? rd->in_cap * 2 : 64;
        rd_in *nq = realloc(rd->in_q, nc * sizeof *nq);
        if (!nq) {
            free(in->text);
            pthread_mutex_unlock(&rd->in_mu);
            return false;
        }
        rd->in_q = nq;
        rd->in_cap = nc;
    }
    if (in->t == RD_IN_POINTER)
        rd->in_last_ptr_buttons = in->buttons;
    rd->in_q[rd->in_len++] = *in;
    pthread_mutex_unlock(&rd->in_mu);
    hb__rd_wake(rd);
    return true;
}

void hb__rd_wake(hb_rd *rd)
{
    uint8_t b = 'c';
    ssize_t r = write(rd->cmd_w, &b, 1);
    (void)r;
}
bool hb_rd_rail_can_launch(hb_rd *rd)
{
    return rd&&rd->o.proto==HB_RD_RDP&&rd->o.remote_app&&!hb__rd_closing(rd)&&
        !atomic_load(&rd->view_only)&&atomic_load(&rd->rail_launch_ready)&&!atomic_load(&rd->rail_launch_pending);
}
uint64_t hb_rd_rail_launch(hb_rd *rd,const char *program,const char *arguments,const char *directory)
{
    if(!rd)return 0;uint64_t policy=atomic_load(&rd->rail_control_epoch);
    if(!hb_rd_rail_can_launch(rd)||!program||!*program||!remote_app_text(program,4096)||
       !remote_app_text(arguments,8192)||!remote_app_text(directory,4096))return 0;
    cJSON *json=cJSON_CreateObject();if(!json)return 0;
    bool ok=cJSON_AddStringToObject(json,"program",program)&&cJSON_AddStringToObject(json,"arguments",arguments?arguments:"")&&
        cJSON_AddStringToObject(json,"directory",directory?directory:"");
    char *payload=ok?cJSON_PrintUnformatted(json):NULL;cJSON_Delete(json);if(!payload)return 0;
    bool pending=false;
    if(!atomic_compare_exchange_strong(&rd->rail_launch_pending,&pending,true)){free(payload);return 0;}
    uint64_t id=atomic_fetch_add(&rd->rail_launch_sequence,1)+1;
    if(!id){free(payload);atomic_store(&rd->rail_launch_pending,false);return 0;}
    rd_in input={.t=RD_IN_RAIL_EXEC,.id=id,.epoch=policy,.text=payload};
    if(in_enqueue(rd,&input))return id;
    atomic_store(&rd->rail_launch_pending,false);return 0;
}
bool hb_rd_rail_window(hb_rd *rd,uint32_t window,uint64_t generation,hb_rd_rail_action action,
                      int x,int y,int width,int height,bool active)
{
    if(!rd||rd->o.proto!=HB_RD_RDP||!rd->o.remote_app||!window||!generation||hb__rd_closing(rd)||
       action<HB_RD_RAIL_ACTIVATE||action>HB_RD_RAIL_RESTORE)return false;
    if(action==HB_RD_RAIL_MOVE&&(width<1||height<1||x<INT16_MIN||x>INT16_MAX||y<INT16_MIN||y>INT16_MAX||
       (int64_t)x+width>INT16_MAX||(int64_t)y+height>INT16_MAX))return false;
    rd_in input={.t=RD_IN_RAIL,.id=window,.related=generation,.keysym=(uint32_t)action,.x=x,.y=y,.w=width,.h=height,.down=active};
    return in_enqueue(rd,&input);
}
bool hb_rd_rail_move_finish(hb_rd *rd,uint32_t window,uint64_t generation,uint64_t interaction,
                           int x,int y,int width,int height,int pointer_x,int pointer_y)
{
    if(!rd||rd->o.proto!=HB_RD_RDP||!rd->o.remote_app||!window||!generation||!interaction||hb__rd_closing(rd)||
       width<1||height<1||x<INT16_MIN||x>INT16_MAX||y<INT16_MIN||y>INT16_MAX||
       (int64_t)x+width>INT16_MAX||(int64_t)y+height>INT16_MAX||pointer_x<0||pointer_x>UINT16_MAX||pointer_y<0||pointer_y>UINT16_MAX)return false;
    rd_in input={.t=RD_IN_RAIL,.id=window,.related=generation,.epoch=interaction,.keysym=HB_RD_RAIL_MOVE,
        .x=x,.y=y,.w=width,.h=height,.pointer_x=pointer_x,.pointer_y=pointer_y};
    return in_enqueue(rd,&input);
}

int hb__rd_in_wait_fd(hb_rd *rd)
{
    return rd->cmd_r;
}

void hb__rd_in_drain_fd(hb_rd *rd)
{
    uint8_t buf[256];
    while (read(rd->cmd_r, buf, sizeof buf) > 0)
        ;
}

size_t hb__rd_in_pending(hb_rd *rd)
{
    pthread_mutex_lock(&rd->in_mu);
    size_t n = rd->in_len;
    pthread_mutex_unlock(&rd->in_mu);
    return n;
}

size_t hb__rd_in_drain(hb_rd *rd, rd_in *out, size_t cap)
{
    pthread_mutex_lock(&rd->in_mu);
    size_t n = rd->in_len < cap ? rd->in_len : cap;
    memcpy(out, rd->in_q, n * sizeof *out);
    if (n < rd->in_len)
        memmove(rd->in_q, rd->in_q + n, (rd->in_len - n) * sizeof *rd->in_q);
    rd->in_len -= n;
    pthread_mutex_unlock(&rd->in_mu);
    return n;
}

void hb_rd_pointer(hb_rd *rd, int x, int y, unsigned buttons)
{
    if (atomic_load(&rd->view_only))
        return;
    rd_in in = { .t = RD_IN_POINTER, .x = x, .y = y, .buttons = buttons };
    in_enqueue(rd, &in);
}

void hb_rd_key(hb_rd *rd, uint32_t keysym, uint32_t x11_keycode, bool down)
{
    if (atomic_load(&rd->view_only))
        return;
    rd_in in = { .t = RD_IN_KEY, .keysym = keysym, .x11kc = x11_keycode, .down = down };
    in_enqueue(rd, &in);
}

void hb_rd_clipboard(hb_rd *rd, const char *utf8)
{
    if (atomic_load(&rd->view_only) || !utf8 || !hb__rd_clip_send(rd))
        return;
    rd_in in = { .t = RD_IN_CLIPBOARD, .text = strdup(utf8) };
    in_enqueue(rd, &in);
}

uint64_t hb_rd_clipboard_files(hb_rd *rd,const char *const *paths,size_t count)
{
    if(!rd||rd->o.proto!=HB_RD_RDP||!paths||!count||count>64||atomic_load(&rd->view_only)||!hb__rd_clip_send(rd)||hb__rd_closing(rd))return 0;
    pthread_mutex_lock(&rd->ev_mu);bool ended=rd->exited;pthread_mutex_unlock(&rd->ev_mu);if(ended)return 0;
    cJSON *array=cJSON_CreateArray();if(!array)return 0;
    for(size_t i=0;i<count;i++){
        if(!paths[i]||paths[i][0]!='/'||strlen(paths[i])>16384){cJSON_Delete(array);return 0;}
        cJSON *value=cJSON_CreateString(paths[i]);
        if(!value||!cJSON_AddItemToArray(array,value)){cJSON_Delete(value);cJSON_Delete(array);return 0;}
    }
    char *json=cJSON_PrintUnformatted(array);cJSON_Delete(array);if(!json)return 0;
    if(strlen(json)>2*1024*1024){free(json);return 0;}
    uint64_t id=atomic_fetch_add(&rd->file_offer_sequence,1)+1;if(!id){free(json);return 0;}
    rd_in input={.t=RD_IN_FILES,.text=json,.id=id};return in_enqueue(rd,&input)?id:0;
}
void hb_rd_clipboard_files_cancel(hb_rd *rd,uint64_t id)
{
    if(!rd||rd->o.proto!=HB_RD_RDP||!id)return;
    rd_in input={.t=RD_IN_FILES_CANCEL,.id=id};in_enqueue(rd,&input);
}
uint64_t hb_rd_receive_file(hb_rd *rd,uint64_t selection,uint32_t index,const char *destination)
{
    if(!rd||rd->o.proto!=HB_RD_RDP||!selection||index>=64||!destination||destination[0]!='/'||
       strlen(destination)>16384||!hb__rd_clip_receive(rd)||hb__rd_closing(rd))return 0;
    pthread_mutex_lock(&rd->ev_mu);bool ended=rd->exited;pthread_mutex_unlock(&rd->ev_mu);if(ended)return 0;
    char *path=strdup(destination);if(!path)return 0;
    uint64_t id=atomic_fetch_add(&rd->file_offer_sequence,1)+1;if(!id){free(path);return 0;}
    rd_in input={.t=RD_IN_FILE_RECEIVE,.id=id,.related=selection,.x=(int)index,.text=path,.epoch=atomic_load(&rd->receive_epoch)};
    return in_enqueue(rd,&input)?id:0;
}
void hb_rd_receive_file_cancel(hb_rd *rd,uint64_t operation)
{
    if(!rd||rd->o.proto!=HB_RD_RDP||!operation)return;
    rd_in input={.t=RD_IN_FILE_RECEIVE_CANCEL,.id=operation};in_enqueue(rd,&input);
}

void hb_rd_request_size(hb_rd *rd, int w, int h)
{
    if (!rd) return;
    int desktop=rd->o.desktop_scale_factor,device=rd->o.device_scale_factor;
    if (desktop<100 || desktop>500) desktop=100;
    if (device!=100 && device!=140 && device!=180) device=100;
    if (rd->o.proto==HB_RD_VNC) desktop=device=100;
    hb_rd_request_scaled_size(rd,w,h,desktop,device);
}

void hb_rd_request_scaled_size(hb_rd *rd,int w,int h,int desktop,int device)
{
    if (!rd || w<200 || h<200 || w>5120 || h>2880 || desktop<100 || desktop>500 ||
        (device!=100 && device!=140 && device!=180) ||
        (rd->o.proto==HB_RD_VNC && (desktop!=100 || device!=100))) return;
    rd_in in = { .t=RD_IN_SIZE,.w=w,.h=h,.desktop_scale=desktop,.device_scale=device };
    in_enqueue(rd,&in);
}

void hb_rd_set_quality(hb_rd *rd, hb_rd_quality q)
{
    rd->o.quality = q;
    rd_in in = { .t = RD_IN_QUALITY, .x = q };
    in_enqueue(rd, &in);
}

bool hb__rd_clip_send(hb_rd *rd) {
    int p = atomic_load(&rd->clipboard_policy);
    return !atomic_load(&rd->view_only) && (p == HB_RD_CLIP_BOTH || p == HB_RD_CLIP_SEND);
}
static void cancel_file_offers(hb_rd *rd)
{
    if(rd->o.proto!=HB_RD_RDP)return;
    uint64_t latest=atomic_load(&rd->file_offer_sequence);if(!latest)return;
    rd_in input={.t=RD_IN_FILES_CANCEL,.id=latest,.x=1};in_enqueue(rd,&input);
}
uint64_t hb_rd_allow_helper_catalog(hb_rd *rd, bool allow) {
    if (!rd || rd->o.proto != HB_RD_RDP) return 0;
    uint64_t old=atomic_load(&rd->helper_catalog), next;
    do {
        next=(old|UINT64_C(1))+1;
        if (allow && !atomic_load(&rd->view_only)) next++;
    } while (!atomic_compare_exchange_weak(&rd->helper_catalog,&old,next));
    return (next&1) ? next : 0;
}

bool hb_rd_agent_offer(hb_rd *rd,const hb_agent_pair *endpoint)
{
    if (!rd || !endpoint || rd->o.proto!=HB_RD_RDP) return false;
    hb_agent_pair offer={.version=1,.action=HB_PAIR_OFFER};
    memcpy(offer.ip,endpoint->ip,4);
    memcpy(offer.port,endpoint->port,2);
    memcpy(offer.mac,endpoint->mac,32);
    randombytes_buf(offer.nonce,sizeof offer.nonce);
    if (!hb_pair_endpoint(&offer)) return false;
    pthread_mutex_lock(&rd->rp_mu);
    bool ok=!rd->closing && !rd->pairing_ended && !atomic_load(&rd->view_only) &&
            !rd->pairing.value.action;
    if (ok) rd->pairing.value=offer;
    pthread_mutex_unlock(&rd->rp_mu);
    return ok;
}

bool hb_rd_agent_status(hb_rd *rd,hb_agent_pair *snapshot)
{
    if (!rd || !snapshot) return false;
    pthread_mutex_lock(&rd->rp_mu);
    *snapshot=rd->pairing.value;
    pthread_mutex_unlock(&rd->rp_mu);
    return snapshot->action!=0;
}

bool hb_rd_agent_approve(hb_rd *rd,const hb_agent_pair *snapshot)
{
    if (!rd) return false;
    pthread_mutex_lock(&rd->rp_mu);
    bool ok=!rd->closing && !atomic_load(&rd->view_only) && hb_pair_approve(&rd->pairing,snapshot);
    pthread_mutex_unlock(&rd->rp_mu);
    return ok;
}

void hb_rd_agent_revoke(hb_rd *rd)
{
    if (!rd) return;
    pthread_mutex_lock(&rd->rp_mu);
    hb_pair_clear(&rd->pairing,NULL);
    pthread_mutex_unlock(&rd->rp_mu);
}

void hb_rd_set_view_only(hb_rd *rd, bool view_only) {
    pthread_mutex_lock(&rd->in_mu);
    atomic_store(&rd->view_only,view_only);
    if (view_only) hb_rd_allow_helper_catalog(rd,false);
    if(view_only)atomic_fetch_add(&rd->rail_control_epoch,1);
    pthread_mutex_unlock(&rd->in_mu);
    if(view_only) {
        hb_rd_agent_revoke(rd);
        cancel_file_offers(rd);
    }
}
bool hb__rd_clip_receive(hb_rd *rd) {
    int p = atomic_load(&rd->clipboard_policy);
    return p == HB_RD_CLIP_BOTH || p == HB_RD_CLIP_RECEIVE;
}
void hb_rd_set_clipboard_policy(hb_rd *rd, hb_rd_clipboard_policy policy) {
    int next=policy >= HB_RD_CLIP_BOTH && policy <= HB_RD_CLIP_NONE ? policy : HB_RD_CLIP_NONE;
    int old=atomic_exchange(&rd->clipboard_policy,next);
    if((old==HB_RD_CLIP_BOTH||old==HB_RD_CLIP_RECEIVE)&&(next==HB_RD_CLIP_SEND||next==HB_RD_CLIP_NONE)){
        atomic_fetch_add(&rd->receive_epoch,1);
        if(rd->o.proto==HB_RD_RDP){rd_in input={.t=RD_IN_RECEIVE_POLICY};in_enqueue(rd,&input);}
    }
    if(!hb__rd_clip_send(rd))cancel_file_offers(rd);
}
void hb_rd_set_audio(hb_rd *rd, bool enabled) {
    atomic_store(&rd->audio_enabled,enabled);
#if defined(__APPLE__) || defined(HAVE_PULSE)
    pthread_mutex_lock(&rd->in_mu); hb__rd_audio_volume(rd); pthread_mutex_unlock(&rd->in_mu);
#endif
}
uint64_t hb_rd_audio_bytes(hb_rd *rd) { return atomic_load(&rd->audio_bytes); }
uint64_t hb_rd_rdp_received(hb_rd *rd) { return atomic_load(&rd->rdp_received); }
uint64_t hb_rd_h264_frames(hb_rd *rd) { return atomic_load(&rd->h264_frames); }
bool hb_rd_h264_hardware(hb_rd *rd) { return atomic_load(&rd->h264_hardware); }

/* ---------- CERT / PROMPT 答复 ---------- */

void hb_rd_cert_reply(hb_rd *rd, bool accept)
{
    pthread_mutex_lock(&rd->rp_mu);
    rd->cert_accept = accept ? 1 : 0;
    pthread_cond_signal(&rd->rp_cv);
    pthread_mutex_unlock(&rd->rp_mu);
}

void hb_rd_prompt_reply(hb_rd *rd, const char *user, const char *password, const char *domain)
{
    pthread_mutex_lock(&rd->rp_mu);
    free(rd->rp_user);
    free(rd->rp_domain);
    if (rd->rp_password) {
        sodium_free(rd->rp_password);
        rd->rp_password = NULL;
    }
    rd->rp_user = xstrdup(user);
    rd->rp_domain = xstrdup(domain);
    if (password) {
        rd->rp_password = hb_secret_strdup(password);
        rd->rp_cancel = false;
    } else
        rd->rp_cancel = true;
    rd->rp_done = true;
    pthread_cond_signal(&rd->rp_cv);
    pthread_mutex_unlock(&rd->rp_mu);
}

void hb__rd_arm_cert(hb_rd *rd)
{
    pthread_mutex_lock(&rd->rp_mu);
    rd->cert_accept = -1;
    pthread_mutex_unlock(&rd->rp_mu);
}

bool hb__rd_wait_cert(hb_rd *rd)
{
    pthread_mutex_lock(&rd->rp_mu);
    while (rd->cert_accept < 0 && !rd->closing)
        pthread_cond_wait(&rd->rp_cv, &rd->rp_mu);
    int a = rd->cert_accept;
    pthread_mutex_unlock(&rd->rp_mu);
    return a == 1;
}

void hb__rd_arm_prompt(hb_rd *rd)
{
    pthread_mutex_lock(&rd->rp_mu);
    rd->rp_done = false;
    rd->rp_cancel = false;
    free(rd->rp_user);
    rd->rp_user = NULL;
    free(rd->rp_domain);
    rd->rp_domain = NULL;
    if (rd->rp_password) {
        sodium_free(rd->rp_password);
        rd->rp_password = NULL;
    }
    pthread_mutex_unlock(&rd->rp_mu);
}

bool hb__rd_wait_prompt(hb_rd *rd, char **user, char **password, char **domain)
{
    pthread_mutex_lock(&rd->rp_mu);
    while (!rd->rp_done && !rd->closing)
        pthread_cond_wait(&rd->rp_cv, &rd->rp_mu);
    if (rd->rp_cancel || rd->closing) {
        pthread_mutex_unlock(&rd->rp_mu);
        return false;
    }
    *user = rd->rp_user;
    rd->rp_user = NULL;
    *domain = rd->rp_domain;
    rd->rp_domain = NULL;
    *password = rd->rp_password;
    rd->rp_password = NULL;
    rd->rp_done = false;
    pthread_mutex_unlock(&rd->rp_mu);
    return true;
}

bool hb__rd_closing(hb_rd *rd)
{
    return rd->closing;
}

/* ---------- 连接/握手截止时间看门狗 ---------- */

static void *conn_guard_thread(void *arg)
{
    hb_rd *rd = arg;
    pthread_mutex_lock(&rd->conn_mu);
    for (;;) {
        if (rd->conn_stop)
            break;
        if (rd->conn_paused > 0) {
            pthread_cond_wait(&rd->conn_cv, &rd->conn_mu);
            continue;
        }
        int64_t ms = rd->conn_deadline - hb_now_ms();
        if (ms <= 0) {
            if (rd->closing || atomic_load(&rd->connected_once))
                break;
            atomic_store(&rd->conn_timed_out, true);
            /* 只打断阻塞握手，不置 closing：后端据此映射 TIMEOUT。 */
            hb__rd_be_close(rd);
            break;
        }
        struct timespec ts = { .tv_sec = ms / 1000, .tv_nsec = (ms % 1000) * 1000000L };
#ifdef __APPLE__
        pthread_cond_timedwait_relative_np(&rd->conn_cv, &rd->conn_mu, &ts);
#else
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        ts.tv_nsec += now.tv_nsec;
        ts.tv_sec += now.tv_sec + ts.tv_nsec / 1000000000L;
        ts.tv_nsec %= 1000000000L;
        pthread_cond_timedwait(&rd->conn_cv, &rd->conn_mu, &ts);
#endif
    }
    pthread_mutex_unlock(&rd->conn_mu);
    return NULL;
}

bool hb__rd_conn_guard_start(hb_rd *rd)
{
    pthread_mutex_lock(&rd->conn_mu);
    rd->conn_stop = false;
    rd->conn_paused = 0;
    atomic_store(&rd->conn_timed_out, false);
    atomic_store(&rd->connected_once, false);
    bool started = pthread_create(&rd->conn_th, NULL, conn_guard_thread, rd) == 0;
    rd->conn_th_started = started;
    pthread_mutex_unlock(&rd->conn_mu);
    return started;
}

void hb__rd_conn_guard_stop(hb_rd *rd)
{
    if (!rd)
        return;
    pthread_mutex_lock(&rd->conn_mu);
    if (!rd->conn_th_started) {
        pthread_mutex_unlock(&rd->conn_mu);
        return;
    }
    rd->conn_stop = true;
    pthread_cond_broadcast(&rd->conn_cv);
    pthread_mutex_unlock(&rd->conn_mu);
    pthread_join(rd->conn_th, NULL);
    pthread_mutex_lock(&rd->conn_mu);
    rd->conn_th_started = false;
    rd->conn_stop = false;
    rd->conn_paused = 0;
    pthread_mutex_unlock(&rd->conn_mu);
}

void hb__rd_conn_guard_pause(hb_rd *rd)
{
    if (!rd)
        return;
    pthread_mutex_lock(&rd->conn_mu);
    if (rd->conn_paused++ == 0)
        rd->conn_pause_start = hb_now_ms();
    pthread_cond_broadcast(&rd->conn_cv);
    pthread_mutex_unlock(&rd->conn_mu);
}

void hb__rd_conn_guard_resume(hb_rd *rd)
{
    if (!rd)
        return;
    pthread_mutex_lock(&rd->conn_mu);
    if (rd->conn_paused > 0 && --rd->conn_paused == 0)
        rd->conn_deadline += hb_now_ms() - rd->conn_pause_start;
    pthread_cond_broadcast(&rd->conn_cv);
    pthread_mutex_unlock(&rd->conn_mu);
}

bool hb__rd_conn_timed_out(hb_rd *rd)
{
    return rd && atomic_load(&rd->conn_timed_out);
}

/* ---------- 生命周期 ---------- */

void hb_rd_close(hb_rd *rd)
{
    if (!rd)
        return;
    rd->closing = true;
    /* 唤醒可能在 CERT/PROMPT 等待中的 worker */
    pthread_mutex_lock(&rd->rp_mu);
    hb_pair_clear(&rd->pairing,NULL);
    pthread_cond_broadcast(&rd->rp_cv);
    pthread_mutex_unlock(&rd->rp_mu);
    hb__rd_wake(rd);
    /* 后端打断阻塞的系统调用（关 socket / abort） */
    hb__rd_be_close(rd);
}

void hb__rd_be_close(hb_rd *rd)
{
    if (rd->o.proto == HB_RD_VNC)
        hb__rd_vnc_abort(rd);
    else
        hb__rd_rdp_abort(rd);
}

static void *rd_thread(void *arg)
{
    hb_rd *rd = arg;
    rd->conn_deadline = hb_now_ms() + (int64_t)rd->o.connect_timeout_s * 1000;
    if (rd->o.proto == HB_RD_VNC)
        hb__rd_vnc_run(rd);
    else
        hb__rd_rdp_run(rd);
    hb__rd_wipe_password(rd);
    hb__rd_exit(rd);
    return NULL;
}

hb_rd *hb_rd_new(const hb_rd_opts *o)
{
    if (!o || !o->host || o->port <= 0 || o->port > 65535)
        return NULL;
    if (o->proto != HB_RD_VNC && o->proto != HB_RD_RDP)
        return NULL;

    hb_rd *rd = calloc(1, sizeof *rd);
    if (!rd)
        return NULL;
    hb_core_init();
    if (!hb__rd_opts_copy(rd, o)) {
        hb__rd_opts_free(rd);free(rd);return NULL;
    }
    if (o->password)
        rd->o.password = rd->password; /* 公开副本指向 sodium 内存 */

    pthread_mutex_init(&rd->ev_mu, NULL);
    pthread_mutex_init(&rd->fb_mu, NULL);
    pthread_mutex_init(&rd->in_mu, NULL);
    pthread_mutex_init(&rd->rp_mu, NULL);
    pthread_cond_init(&rd->rp_cv, NULL);
    pthread_mutex_init(&rd->conn_mu, NULL);
    pthread_condattr_t attr;
    pthread_condattr_init(&attr);
#ifndef __APPLE__
    pthread_condattr_setclock(&attr, CLOCK_MONOTONIC);
#endif
    pthread_cond_init(&rd->conn_cv, &attr);
    pthread_condattr_destroy(&attr);
    atomic_init(&rd->closing, false);
    atomic_init(&rd->be, NULL);
    atomic_init(&rd->conn_timed_out, false);
    atomic_init(&rd->connected_once, false);
    rd->ev_r = rd->ev_w = rd->cmd_r = rd->cmd_w = -1;
    int p[2];
    if (mkpipe_nonblock(p) != 0)
        goto fail;
    rd->ev_r = p[0];
    rd->ev_w = p[1];
    if (mkpipe_nonblock(p) != 0)
        goto fail;
    rd->cmd_r = p[0];
    rd->cmd_w = p[1];

    if (pthread_create(&rd->th, NULL, rd_thread, rd) == 0)
        rd->th_started = true;
    else {
        hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("无法启动连接线程"), strerror(errno));
        rd->exited = true;
    }
    return rd;

fail:
    hb_rd_free(rd);
    return NULL;
}

void hb_rd_free(hb_rd *rd)
{
    if (!rd)
        return;
    hb_rd_close(rd);
    if (rd->th_started) {
        /* 有界等待：多数情况下立即汇合；后端自身负责打断阻塞 I/O */
        pthread_join(rd->th, NULL);
        rd->th_started = false;
    }
    /* 清空事件队列 */
    pthread_mutex_lock(&rd->ev_mu);
    rd_ev_node *n = rd->ev_head;
    while (n) {
        rd_ev_node *nx = n->next;
        hb_rd_event_clear(&n->ev);
        free(n);
        n = nx;
    }
    rd->ev_head = rd->ev_tail = rd->ev_frame = NULL;
    pthread_mutex_unlock(&rd->ev_mu);

    /* 剩余输入队列 */
    pthread_mutex_lock(&rd->in_mu);
    for (size_t i = 0; i < rd->in_len; i++)
        free(rd->in_q[i].text);
    free(rd->in_q);
    pthread_mutex_unlock(&rd->in_mu);

    pthread_mutex_lock(&rd->rp_mu);
    free(rd->rp_user);
    free(rd->rp_domain);
    if (rd->rp_password)
        sodium_free(rd->rp_password);
    pthread_mutex_unlock(&rd->rp_mu);

    if (rd->ev_r >= 0) close(rd->ev_r);
    if (rd->ev_w >= 0) close(rd->ev_w);
    if (rd->cmd_r >= 0) close(rd->cmd_r);
    if (rd->cmd_w >= 0) close(rd->cmd_w);
    free(rd->fb);
    hb__rd_opts_free(rd);
    if (rd->be) {
        if (rd->o.proto == HB_RD_VNC)
            hb__rd_vnc_destroy(rd);
        else
            hb__rd_rdp_destroy(rd);
    }
    pthread_mutex_destroy(&rd->ev_mu);
    pthread_mutex_destroy(&rd->fb_mu);
    pthread_mutex_destroy(&rd->in_mu);
    pthread_mutex_destroy(&rd->rp_mu);
    pthread_cond_destroy(&rd->rp_cv);
    pthread_mutex_destroy(&rd->conn_mu);
    pthread_cond_destroy(&rd->conn_cv);
    free(rd);
}
