/* Exercise the production channel binding and both clipboard directions without
 * a server, user clipboard, credentials or a desktop connection. */
#include "../src/rd_rdp.c"
#include "test.h"
#include <fcntl.h>

static struct {
    int formats, responses;
    UINT16 flags;
    UINT32 length;
    char *text;
} sent;

static UINT capture_formats(CliprdrClientContext *clip, const CLIPRDR_FORMAT_LIST *list)
{
    (void)clip;
    sent.formats++;
    CHECK_EQ_INT(list->numFormats, 1);
    CHECK_EQ_INT(list->formats[0].formatId, CF_UNICODETEXT);
    return CHANNEL_RC_OK;
}

static UINT capture_response(CliprdrClientContext *clip, const CLIPRDR_FORMAT_DATA_RESPONSE *response)
{
    (void)clip;
    sent.responses++;
    sent.flags = response->common.msgFlags;
    sent.length = response->common.dataLen;
    CHECK_EQ_INT(response->common.msgType, CB_FORMAT_DATA_RESPONSE);
    free(sent.text);
    sent.text = response->requestedFormatData
        ? ConvertWCharToUtf8Alloc((const WCHAR *)response->requestedFormatData, NULL) : NULL;
    return CHANNEL_RC_OK;
}
static UINT acknowledge_list(CliprdrClientContext *clip,const CLIPRDR_FORMAT_LIST_RESPONSE *response)
{(void)clip;CHECK_EQ_INT(response->common.msgFlags,CB_RESPONSE_OK);return CHANNEL_RC_OK;}
static UINT request_data(CliprdrClientContext *clip,const CLIPRDR_FORMAT_DATA_REQUEST *request)
{(void)clip;CHECK_EQ_INT(request->requestedFormatId,CF_UNICODETEXT);return CHANNEL_RC_OK;}

int main(void)
{
    CHECK_EQ_INT(hb_core_init(), 0);
    hb_rd rd = {0};
    rd_rdp backend = { .rd = &rd };
    rdpInput input = {0};
    rdpContext context = { .input = &input };
    backend.ctx = &context; rd.be = &backend;
    pthread_mutex_init(&rd.ev_mu, NULL);
    pthread_mutex_init(&rd.in_mu, NULL);
    pthread_mutex_init(&backend.clip_mu, NULL);
    atomic_init(&rd.view_only, false);
    atomic_init(&rd.clipboard_policy, HB_RD_CLIP_BOTH);
    int events[2];
    CHECK_EQ_INT(pipe(events), 0);
    rd.ev_r = events[0]; rd.ev_w = events[1];
    fcntl(rd.ev_r, F_SETFL, O_NONBLOCK);
    fcntl(rd.ev_w, F_SETFL, O_NONBLOCK);
    rdp_map_put(&context, &rd);
    CliprdrClientContext clip = { .ClientFormatDataResponse = capture_response,
                                 .ClientFormatList = capture_formats,
                                 .ClientFormatListResponse=acknowledge_list,
                                 .ClientFormatDataRequest=request_data };
    ChannelConnectedEventArgs connected = { .name = CLIPRDR_SVC_CHANNEL_NAME, .pInterface = &clip };
    rdp_channel_connected(&context, &connected);
    CHECK(clip.ClientFormatDataResponse == capture_response);
    CHECK(clip.ServerFormatDataResponse != NULL);
    CHECK(clip.ServerFormatDataRequest != NULL);

    /* A remote paste requests local text. It must produce a wire response,
     * never loop back into a local clipboard event. Include UTF-16 surrogates. */
    const char *texts[] = { "local copy", "copy \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x98\x80\nsecond line", "" };
    for (size_t i = 0; i < sizeof texts / sizeof texts[0]; i++) {
        rd_in in = { .t = RD_IN_CLIPBOARD, .text = strdup(texts[i]) };
        rdp_send_input(&rd, &backend, &in);
        CHECK_EQ_INT(sent.formats, i + 1);
        CLIPRDR_FORMAT_DATA_REQUEST request = { .requestedFormatId = CF_UNICODETEXT };
        CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip, &request), CHANNEL_RC_OK);
        CHECK_EQ_INT(sent.responses, i + 1);
        CHECK_EQ_INT(sent.flags, CB_RESPONSE_OK);
        CHECK_EQ_STR(sent.text, texts[i]);
        size_t length = 0;
        WCHAR *wide = ConvertUtf8ToWCharAlloc(texts[i], &length);
        CHECK_EQ_INT(sent.length, (length + 1) * sizeof(WCHAR));
        free(wide);
        hb_rd_event event;
        bool got = hb_rd_next_event(&rd, &event);
        CHECK(!got);
        if (got) hb_rd_event_clear(&event);
    }

    /* A response from the server takes the receive callback, while the
     * original transport sender and clipboard direction settings stay intact. */
    const WCHAR remote[] = { 'r', 'e', 'm', 'o', 't', 'e', 0x4e2d, 0 };
    CLIPRDR_FORMAT_DATA_RESPONSE response = {0};
    response.common.msgFlags = CB_RESPONSE_OK;
    response.common.dataLen = sizeof remote - sizeof(WCHAR); /* no wire NUL */
    response.requestedFormatData = (const BYTE *)remote;
    for (int policy = HB_RD_CLIP_BOTH; policy <= HB_RD_CLIP_NONE; policy++) {
        hb_rd_set_clipboard_policy(&rd, policy);
        CLIPRDR_FORMAT unicode={.formatId=CF_UNICODETEXT};
        CLIPRDR_FORMAT_LIST selection={.numFormats=1,.formats=&unicode};
        CHECK_EQ_INT(clip.ServerFormatList(&clip,&selection),CHANNEL_RC_OK);
        if (clip.ServerFormatDataResponse)
            CHECK_EQ_INT(clip.ServerFormatDataResponse(&clip, &response), CHANNEL_RC_OK);
        hb_rd_event event;
        bool got = hb_rd_next_event(&rd, &event);
        CHECK(got == (policy == HB_RD_CLIP_BOTH || policy == HB_RD_CLIP_RECEIVE));
        if (got) {
            CHECK(event.type == HB_RD_EV_CLIPBOARD);
            CHECK_EQ_STR(event.text, "remote\xe4\xb8\xad");
            hb_rd_event_clear(&event);
        }
        int previous = sent.responses;
        CLIPRDR_FORMAT_DATA_REQUEST request = { .requestedFormatId = CF_UNICODETEXT };
        CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip, &request), CHANNEL_RC_OK);
        CHECK_EQ_INT(sent.responses, previous + 1);
        CHECK_EQ_INT(sent.flags, policy == HB_RD_CLIP_BOTH || policy == HB_RD_CLIP_SEND
            ? CB_RESPONSE_OK : CB_RESPONSE_FAIL);
    }
    hb_rd_set_clipboard_policy(&rd, HB_RD_CLIP_BOTH);
    CLIPRDR_FORMAT_DATA_REQUEST request = { .requestedFormatId = CF_TEXT };
    int previous = sent.responses;
    CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip, &request), CHANNEL_RC_OK);
    CHECK_EQ_INT(sent.responses, previous + 1);
    CHECK_EQ_INT(sent.flags, CB_RESPONSE_FAIL);
    hb_rd_set_view_only(&rd, true);
    request.requestedFormatId = CF_UNICODETEXT;
    CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip, &request), CHANNEL_RC_OK);
    CHECK_EQ_INT(sent.responses, previous + 2);
    CHECK_EQ_INT(sent.flags, CB_RESPONSE_FAIL);
    free(sent.text); free(backend.clip_text);hb__rd_clip_receiver_free(backend.receiver);free(rd.in_q);
    rdp_map_del(&context);
    close(rd.ev_r); close(rd.ev_w);
    pthread_mutex_destroy(&backend.clip_mu);
    pthread_mutex_destroy(&rd.in_mu);
    pthread_mutex_destroy(&rd.ev_mu);
    printf("rd_rdp_clipboard: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
