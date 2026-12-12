#include <freerdp/freerdp.h>
#include <freerdp/client/channels.h>
#include <harbor/dvc.h>
#include <stdio.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"failed line %d: %s\n",__LINE__,#x); abort(); } } while(0)
static bool allowed;
static bool hb_dvc_allowed(rdpContext *ctx) { (void)ctx; return allowed; }
static unsigned delivered, writes, channel;
static const char *catalog="HarborRemoteApps/1 WyJhYmMiXQ==";
static bool hb_dvc_catalog(rdpContext *ctx,const uint8_t *data,size_t n)
{
    (void)ctx;
    if (!allowed || n!=strlen(catalog) || memcmp(data,catalog,n)) return false;
    delivered++;
    return true;
}
#define hb_harbor_dvc_entry fixture_entry
#include "rd_dvc.h"

static IWTSPlugin *plugin;
static IWTSListener listener;
static IWTSListenerCallback *acceptor;
static char *name;
static const ADDIN_ARGV *args(IDRDYNVC_ENTRY_POINTS *ep)
{
    (void)ep;
    static ADDIN_ARGV value;
    value.argv=&name;
    value.argc=1;
    return &value;
}
static IWTSPlugin *lookup(IDRDYNVC_ENTRY_POINTS *ep,const char *key)
{
    (void)ep; (void)key;
    return NULL;
}
static UINT register_plugin(IDRDYNVC_ENTRY_POINTS *ep,const char *key,IWTSPlugin *p)
{
    (void)ep;
    CHECK(!strcmp(name,key));
    plugin=p;
    return 0;
}
static rdpSettings *settings(IDRDYNVC_ENTRY_POINTS *ep) { (void)ep; return NULL; }
static rdpContext *context(IDRDYNVC_ENTRY_POINTS *ep) { (void)ep; return NULL; }
static UINT create(IWTSVirtualChannelManager *mgr,const char *key,ULONG flags,
                   IWTSListenerCallback *cb,IWTSListener **out)
{
    (void)mgr; (void)flags;
    CHECK(!strcmp(key,name));
    *out=&listener;
    acceptor=cb;
    return 0;
}
static UINT destroy(IWTSVirtualChannelManager *mgr,IWTSListener *l)
{
    (void)mgr; CHECK(l==&listener); acceptor=NULL; return 0;
}
static UINT reply(IWTSVirtualChannel *wire,ULONG n,const BYTE *data,void *reserved)
{
    (void)wire; (void)reserved;
    uint8_t header[12];
    CHECK(hb_dvc_header(header,channel,writes?HB_DVC_ACK:HB_DVC_ACCEPT,0));
    CHECK(n==12 && !memcmp(header,data,12));
    writes++;
    return 0;
}
static void feed(IWTSVirtualChannelCallback *cb,uint8_t *bytes,size_t size)
{
    for (size_t i=0;i<size;i++) {
        wStream *s=Stream_New(bytes+i,1);
        CHECK(s && cb->OnDataReceived(cb,s)==0);
        Stream_Free(s,FALSE);
    }
}
int main(void)
{
    IDRDYNVC_ENTRY_POINTS ep={ .RegisterPlugin=register_plugin,.GetPlugin=lookup,
        .GetPluginData=args,.GetRdpSettings=settings,.GetRdpContext=context };
    IWTSVirtualChannelManager manager={.CreateListener=create,.DestroyListener=destroy};
    IWTSVirtualChannel wire={.Write=reply};
    for (channel=1;channel<=2;channel++) {
        name=channel==1?"HarborHelper":"HarborAgent";
        CHECK(fixture_entry(&ep)==0);
        CHECK(plugin->Initialize(plugin,&manager)==0);
        for (int attempt=0;attempt<3;attempt++) {
            writes=delivered=0;
            allowed=attempt!=0;
            BOOL accepted=TRUE;
            IWTSVirtualChannelCallback *cb=NULL;
            CHECK(acceptor->OnNewChannelConnection(acceptor,&wire,NULL,&accepted,&cb)==0);
            CHECK(cb && accepted);
            uint8_t header[12];
            CHECK(hb_dvc_header(header,channel,HB_DVC_HELLO,0));
            feed(cb,header,12);
            CHECK(writes==1);
            for (int i=0;i<2;i++) {
                CHECK(hb_dvc_header(header,1,HB_DVC_ALIASES,strlen(catalog)));
                feed(cb,header,12);
                feed(cb,(uint8_t *)catalog,strlen(catalog));
            }
            CHECK(delivered==(unsigned)(allowed && channel==1));
            CHECK(writes==1+delivered);
            CHECK(cb->OnClose(cb)==0);
        }
        if (channel==1) {
            const char *original=catalog;
            for (unsigned attempt=0;attempt<3;attempt++) {
                writes=delivered=0;
                BOOL accepted=TRUE;
                IWTSVirtualChannelCallback *cb=NULL;
                CHECK(acceptor->OnNewChannelConnection(acceptor,&wire,NULL,&accepted,&cb)==0);
                uint8_t header[12], meta[8]={1,0,1};
                static char body[65538];
                memset(body,'x',65537);
                catalog=body;
                CHECK(hb_dvc_header(header,1,1,0));
                feed(cb,header,12);
                CHECK(hb_dvc_header(header,1,17,65536));
                feed(cb,header,12);
                feed(cb,meta,8);
                feed(cb,(uint8_t *)body,65528);
                CHECK(writes==1 && !delivered);
                if (attempt) {
                    meta[4]=attempt==1?247:248;
                    meta[5]=255;
                    CHECK(hb_dvc_header(header,1,17,17));
                    feed(cb,header,12);
                    feed(cb,meta,8);
                    feed(cb,(uint8_t *)body,9);
                    CHECK(delivered==(attempt==2) && writes==1+delivered);
                }
                CHECK(cb->OnClose(cb)==0);
            }
            catalog=original;
        }
        CHECK(plugin->Terminated(plugin)==0 && !acceptor);
    }
    return 0;
}
