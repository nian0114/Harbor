#ifndef HB_RD_DVC_H
#define HB_RD_DVC_H
#include <harbor/dvc.h>
#include <freerdp/client/channels.h>
#include <winpr/stream.h>

typedef struct {
    GENERIC_DYNVC_PLUGIN base;
    rdpContext *context;
} hb_dvc_plugin;

typedef struct {
    GENERIC_CHANNEL_CALLBACK base;
    hb_dvc_reader reader;
    bool delivered;
    uint64_t grant;
    uint8_t *catalog;
    size_t total, offset;
} hb_dvc_connection;

static UINT hb_dvc_init(GENERIC_DYNVC_PLUGIN *plugin,rdpContext *context,rdpSettings *settings)
{
    (void)settings;
    ((hb_dvc_plugin *)plugin)->context=context;
    return CHANNEL_RC_OK;
}

static bool hb_dvc_message(void *user,unsigned kind,const uint8_t *data,size_t size)
{
    hb_dvc_connection *connection=user;
    hb_dvc_plugin *plugin=(hb_dvc_plugin *)connection->base.plugin;
    unsigned channel=!strcmp(plugin->base.dynvc_name,"HarborHelper") ? HB_DVC_HELPER : HB_DVC_AGENT;
    unsigned reply=HB_DVC_ACCEPT;
    if (kind==HB_DVC_PAIR && channel==HB_DVC_AGENT) {
        hb_agent_pair request,response;
        if (size!=sizeof request) return false;
        memcpy(&request,data,size);
        if (!hb_dvc_pair(plugin->context,connection,&request,&response)) return false;
        uint8_t packet[HB_DVC_HEADER+sizeof response];
        if (!hb_dvc_header(packet,channel,kind,sizeof response)) return false;
        memcpy(packet+HB_DVC_HEADER,&response,sizeof response);
        IWTSVirtualChannel *wire=connection->base.channel;
        return wire->Write(wire,sizeof packet,packet,NULL)==CHANNEL_RC_OK;
    }
    if (kind==HB_DVC_HELLO && channel==HB_DVC_HELPER)
        connection->grant=hb_dvc_grant(plugin->context);
    if (kind!=HB_DVC_HELLO) {
        if (channel!=HB_DVC_HELPER || connection->delivered) return false;
        if (!connection->grant || connection->grant!=hb_dvc_grant(plugin->context)) return false;
        if (kind==HB_DVC_CATALOG) {
            uint32_t total=0, offset=0;
            for (unsigned i=0;i<4;i++) {
                total|=(uint32_t)data[i]<<(8*i);
                offset|=(uint32_t)data[4+i]<<(8*i);
            }
            size-=8;
            if (total>8*1024*1024 || offset!=connection->offset ||
                offset>=total || size>total-offset || (size<total-offset && size!=HB_DVC_MAX-8)) return false;
            if (!connection->catalog) {
                connection->catalog=malloc(total);
                if (!connection->catalog) return false;
                connection->total=total;
            }
            if (connection->total!=total) return false;
            memcpy(connection->catalog+offset,data+8,size);
            connection->offset+=size;
            if (connection->offset<total) return true;
            data=connection->catalog;
            size=total;
        } else if (kind!=HB_DVC_ALIASES || connection->catalog) return false;
        if (!hb_dvc_catalog(plugin->context,connection->grant,data,size)) return false;
        connection->delivered=true;
        reply=HB_DVC_ACK;
    }
    uint8_t header[HB_DVC_HEADER];
    IWTSVirtualChannel *wire=connection->base.channel;
    return hb_dvc_header(header,channel,reply,0) &&
        wire->Write(wire,sizeof(header),header,NULL)==CHANNEL_RC_OK;
}

static UINT hb_dvc_data(IWTSVirtualChannelCallback *callback,wStream *stream)
{
    hb_dvc_connection *connection=(hb_dvc_connection *)callback;
    hb_dvc_plugin *plugin=(hb_dvc_plugin *)connection->base.plugin;
    unsigned channel=!strcmp(plugin->base.dynvc_name,"HarborHelper") ? HB_DVC_HELPER : HB_DVC_AGENT;
    /* Invalid input disables this channel only. FreeRDP propagates callback
       errors to the RDP connection, which must remain usable without Helper. */
    if (!hb_dvc_feed(&connection->reader,channel,true,Stream_Pointer(stream),
                Stream_GetRemainingLength(stream),hb_dvc_message,connection) && channel==HB_DVC_AGENT)
        hb_dvc_pair(plugin->context,connection,NULL,NULL);
    return CHANNEL_RC_OK;
}

static UINT hb_dvc_close(IWTSVirtualChannelCallback *callback)
{
    hb_dvc_connection *connection=(hb_dvc_connection *)callback;
    hb_dvc_plugin *plugin=(hb_dvc_plugin *)connection->base.plugin;
    if (!strcmp(plugin->base.dynvc_name,"HarborAgent"))
        hb_dvc_pair(plugin->context,connection,NULL,NULL);
    free(connection->catalog);
    free(callback);
    return CHANNEL_RC_OK;
}

UINT VCAPITYPE hb_harbor_dvc_entry(IDRDYNVC_ENTRY_POINTS *entry)
{
    const ADDIN_ARGV *args=entry->GetPluginData(entry);
    if (!args || args->argc!=1 || !args->argv || !args->argv[0] ||
        (strcmp(args->argv[0],"HarborHelper") && strcmp(args->argv[0],"HarborAgent")))
        return ERROR_INVALID_PARAMETER;
    static const IWTSVirtualChannelCallback callbacks={
        .OnDataReceived=hb_dvc_data,.OnClose=hb_dvc_close
    };
    return freerdp_generic_DVCPluginEntry(entry,"harbor.dvc",args->argv[0],
        sizeof(hb_dvc_plugin),sizeof(hb_dvc_connection),&callbacks,hb_dvc_init,NULL);
}
#endif
