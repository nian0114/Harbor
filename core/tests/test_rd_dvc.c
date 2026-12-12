#include <harbor/dvc.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr,"line %d: %s\n",__LINE__,#x); abort(); } } while (0)

static bool received(void *user, unsigned kind, const uint8_t *data, size_t size)
{
    unsigned *count = (unsigned *)user;
    if (kind >= HB_DVC_ALIASES) CHECK(size == 3 && !memcmp(data,"abc",3));
    else CHECK(!size);
    ++*count;
    return true;
}

int main(int argc, char **argv)
{
    CHECK(argc == 2);
    FILE *vectors = fopen(argv[1],"r");
    CHECK(vectors);
    for (unsigned channel = 1; channel <= 2; channel++) {
        uint8_t frames[4][15];
        unsigned kinds[] = {1,2,channel == 1 ? 16u : 32u,3};
        for (int i = 0; i < 4; ++i) {
            CHECK(hb_dvc_header(frames[i],channel,kinds[i],i == 2 ? 3 : 0));
            memcpy(frames[i]+12,"abc",3);
            for (int j = 0; j < (i == 2 ? 15 : 12); ++j) {
                unsigned value;
                CHECK(fscanf(vectors,"%2x",&value) == 1 && value == frames[i][j]);
            }
        }
        uint8_t bytes[27];
        memcpy(bytes,frames[0],12);
        memcpy(bytes+12,frames[2],15);
        hb_dvc_reader *r = (hb_dvc_reader *)calloc(1,sizeof(*r));
        CHECK(r);
        unsigned count = 0;
        for (unsigned split = 0; split <= sizeof(bytes); ++split) {
            memset(r,0,sizeof(*r));
            count = 0;
            CHECK(hb_dvc_feed(r,channel,true,bytes,split,received,&count));
            CHECK(hb_dvc_feed(r,channel,true,bytes+split,sizeof(bytes)-split,received,&count));
            CHECK(count == 2 && !r->used);
            CHECK(!hb_dvc_feed(r,channel,true,frames[0],12,received,&count));
        }
        memset(r,0,sizeof(*r));
        CHECK(!hb_dvc_feed(r,channel,true,frames[2],15,received,&count));
        CHECK(!hb_dvc_feed(r,channel,true,frames[0],12,received,&count));
        memset(r,0,sizeof(*r));
        CHECK(hb_dvc_feed(r,channel,false,frames[1],12,received,&count));
        CHECK(hb_dvc_feed(r,channel,false,frames[3],12,received,&count));
        frames[2][10] = 1;
        CHECK(!hb_dvc_feed(r,channel,false,frames[2],12,received,&count));
        CHECK(!hb_dvc_valid(channel,kinds[2] == 16 ? 32 : 16,3));
        CHECK(hb_dvc_valid(channel,kinds[2],65536));
        CHECK(!hb_dvc_valid(channel,kinds[2],65537));
        memset(r,0,sizeof(*r));
        CHECK(!hb_dvc_feed(r,3-channel,true,frames[0],12,received,&count));
        free(r);
    }
    fclose(vectors);
    return 0;
}
