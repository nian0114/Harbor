#include <freerdp/freerdp.h>
#include <freerdp/client/channels.h>
#include <harbor/dvc.h>
#include <stdio.h>
#include "rd_pair.h"
static hb_pair_state pair;
static hb_agent_pair received;
static bool fail_write;
static bool hb_dvc_pair(rdpContext *ctx,const void *owner,const hb_agent_pair *request,hb_agent_pair *response)
{
    (void)ctx;
    if (request) return hb_pair_exchange(&pair,owner,request,response);
    hb_pair_clear(&pair,owner);
    return false;
}
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"failed line %d: %s\n",__LINE__,#x); abort(); } } while(0)
static uint64_t allowed;
static uint64_t hb_dvc_grant(rdpContext *ctx) { (void)ctx; return allowed; }
static unsigned delivered, writes, channel;
static const char *catalog="HarborRemoteApps/1 WyJhYmMiXQ==";
static bool hb_dvc_catalog(rdpContext *ctx,uint64_t grant,const uint8_t *data,size_t n)
{
    (void)ctx;
    if (!allowed || allowed!=grant || n!=strlen(catalog) || memcmp(data,catalog,n)) return false;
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
    if (n==12+sizeof received) {
        CHECK(hb_dvc_header(header,channel,HB_DVC_PAIR,sizeof received));
        CHECK(!memcmp(header,data,12));
        memcpy(&received,data+12,sizeof received);
        writes++;
        return fail_write ? 1 : 0;
    }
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
static IWTSVirtualChannelCallback *open_agent(IWTSVirtualChannel *wire)
{
    IWTSVirtualChannelCallback *cb=NULL;
    BOOL accepted=TRUE;
    CHECK(!acceptor->OnNewChannelConnection(acceptor,wire,NULL,&accepted,&cb));
    uint8_t header[12];
    writes=0;
    CHECK(cb && accepted && hb_dvc_header(header,channel,HB_DVC_HELLO,0));
    feed(cb,header,12);
    CHECK(writes==1);
    return cb;
}

static void send_pair(IWTSVirtualChannelCallback *cb,hb_agent_pair request,unsigned expected)
{
    unsigned before=writes;
    uint8_t header[12];
    CHECK(hb_dvc_header(header,channel,HB_DVC_PAIR,sizeof request));
    feed(cb,header,12);
    feed(cb,(uint8_t *)&request,sizeof request);
    CHECK(writes==before+(expected!=0));
    CHECK(!expected || received.action==expected);
}

static void test_pair(IWTSVirtualChannel *wire)
{
    CHECK(sizeof received==88);
    hb_agent_pair query={.version=1,.action=HB_PAIR_QUERY,.agent={7}};
    hb_agent_pair offer={.version=1,.action=HB_PAIR_OFFER,.mac={5},.ip={10,1,1,1},.port={1},.nonce={3}};
    IWTSVirtualChannelCallback *old=open_agent(wire);
    send_pair(old,query,0);
    CHECK(!old->OnClose(old));
    for (unsigned i=0;i<5;i++) {
        pair.value=offer;
        pair.value.nonce[1]=i;
        IWTSVirtualChannelCallback *cb=open_agent(wire);
        send_pair(cb,query,HB_PAIR_OFFER);
        hb_agent_pair ignored={0};
        CHECK(!hb_pair_exchange(&pair,&ignored,&query,&ignored));
        hb_pair_clear(&pair,&ignored);
        CHECK(pair.owner==cb);
        hb_agent_pair request=received;
        CHECK(!hb_pair_approve(&pair,&request));
        request.action=HB_PAIR_CONFIRM;
        if (i==0) request.nonce[0]++;
        if (i==1) request.agent[0]++;
        fail_write=i==2;
        send_pair(cb,request,i<2?0:HB_PAIR_WAIT);
        fail_write=false;
        if (i>=3) {
            hb_agent_pair stale=received;
            stale.mac[1]++;
            CHECK(!hb_pair_approve(&pair,&stale));
            request.action=HB_PAIR_POLL;
            send_pair(cb,request,HB_PAIR_WAIT);
            CHECK(hb_pair_approve(&pair,&received));
            send_pair(cb,request,HB_PAIR_GRANTED);
            if (i==3) {
                hb_pair_clear(&pair,NULL);
                send_pair(cb,request,0);
            } else {
                request.action=HB_PAIR_STOP;
                send_pair(cb,request,HB_PAIR_STOP);
            }
        }
        CHECK(!pair.owner && !pair.value.action);
        CHECK(!cb->OnClose(cb));
    }
    pair.value=offer;
    old=open_agent(wire);
    send_pair(old,query,HB_PAIR_OFFER);
    CHECK(!old->OnClose(old) && !pair.owner && !pair.value.action);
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
            for (unsigned attempt=0;attempt<5;attempt++) {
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
                if (attempt==3) allowed+=2; /* cancel and re-arm before the last fragment */
                if (attempt) {
                    meta[4]=attempt==1?247:248;
                    meta[5]=255;
                    CHECK(hb_dvc_header(header,1,17,17));
                    feed(cb,header,12);
                    feed(cb,meta,8);
                    feed(cb,(uint8_t *)body,9);
                    CHECK(delivered==(attempt==2 || attempt==4) && writes==1+delivered);
                }
                CHECK(cb->OnClose(cb)==0);
            }
            catalog=original;
        }
        if (channel==HB_DVC_AGENT) test_pair(&wire);
        CHECK(plugin->Terminated(plugin)==0 && !acceptor);
    }
    return 0;
}
