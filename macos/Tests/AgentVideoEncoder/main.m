// Standalone test fixture. Not linked into Harbor.
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include "../../../core/include/harbor/frame_marker.h"
#include <mach/mach_time.h>
#include <sys/socket.h>

enum { Width=1920, Height=1080 };
typedef struct {
    FILE *output;
    uint64_t start, emitted, bytes, force;
    int failed;
    int loss, jitter, corrupt;
    unsigned dropped, requested;
    BOOL feedback;
    int width, height, first;
    BOOL adaptive, resized;
    BOOL stationary;
    BOOL scroll, motion;
    int limit, tier, bitrate, reports, reductions;
    uint64_t duration;
} Sink;
typedef struct { uint64_t id, capture; BOOL forced; } Source;

static uint64_t nowNS(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static void put64(uint8_t *p, uint64_t v) {
    for (int i=0;i<8;i++) p[i]=(uint8_t)(v>>(8*i));
}

// Convert AVCC lengths to Annex B. Each IDR carries fresh SPS and PPS.
static NSData *accessUnit(CMSampleBufferRef sample, BOOL *idr) {
    CMBlockBufferRef block=CMSampleBufferGetDataBuffer(sample);
    if (!block) return nil;
    size_t length=CMBlockBufferGetDataLength(block);
    if (!length || length>16*1024*1024) return nil;
    NSMutableData *data=[NSMutableData dataWithLength:length];
    if (CMBlockBufferCopyDataBytes(block,0,length,data.mutableBytes)) return nil;
    uint8_t *p=data.mutableBytes;
    const uint8_t start[]={0,0,0,1};
    CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
    size_t count=0;
    int prefix=0;
    if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,0,NULL,NULL,&count,&prefix)
        || prefix!=4 || count<2) return nil;
    for (size_t pos=0;pos<length;) {
        if (length-pos<5) return nil;
        uint32_t size;
        memcpy(&size,p+pos,sizeof size);
        const size_t n=CFSwapInt32BigToHost(size);
        if (!n || n>length-pos-4) return nil;
        if ((p[pos+4]&31)==5) *idr=YES;
        memcpy(p+pos,start,4);
        pos+=4+n;
    }
    if (!*idr) return data;
    NSMutableData *result=[NSMutableData data];
    for (size_t i=0;i<count;i++) {
        const uint8_t *param=NULL;
        size_t size=0;
        if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,i,&param,&size,NULL,NULL)) return nil;
        [result appendBytes:start length:4];
        [result appendBytes:param length:size];
    }
    [result appendData:data];
    return result;
}

static void outputFrame(void *opaque,void *ref,OSStatus status,VTEncodeInfoFlags flags,CMSampleBufferRef sample) {
    @autoreleasepool {
        Sink *sink=opaque;
        Source src=*(Source *)ref;
        free(ref);
        BOOL idr=NO;
        NSData *payload=(!status && sample && !(flags & kVTEncodeInfo_FrameDropped))
            ? accessUnit(sample,&idr) : nil;
        if (!payload || src.id!=sink->emitted+1 || (src.forced && !idr)) {
            sink->failed=1;
            return;
        }
        if ((src.id*37+21)%100 < (unsigned)sink->loss) {
            sink->emitted++;
            sink->dropped++;
            return;
        }
        if (src.id==(unsigned)sink->corrupt) payload=[NSData dataWithBytes:"bad" length:3];
        if (sink->jitter && src.id%19==0)
            [NSThread sleepForTimeInterval:sink->jitter/1000.0];
        uint8_t header[48]={'H','A','V','2',48,0,idr,0,1,2,
            sink->width,sink->width>>8,sink->height,sink->height>>8};
        if (sink->resized && src.id==(unsigned)sink->first+1) header[6]|=2;
        put64(header+16,src.id);
        if (sink->stationary && src.id==2) {
            header[6]|=4;
            put64(header+16,1);
        }
        put64(header+24,src.capture);
        put64(header+32,nowNS()-sink->start);
        put64(header+40,payload.length);
        if (idr && sink->adaptive) header[44]=sink->tier;
        if (idr && sink->adaptive && sink->motion)
            fprintf(stderr,"{\"keyFrame\":%llu,\"keyBytes\":%zu}\n",src.id,payload.length);
        if (fwrite(header,1,sizeof(header),sink->output)!=sizeof(header) ||
            fwrite(payload.bytes,1,payload.length,sink->output)!=payload.length) sink->failed=1;
        if (sink->stationary && fflush(sink->output)) sink->failed=1;
        sink->bytes+=sizeof(header)+payload.length;
        sink->emitted++;
    }
}

static void textRows(uint8_t *y,size_t stride,uint32_t id) {
    static uint8_t rows[1024][640];
    static const uint16_t glyphs[]={
        075557,026227,071747,071717,055711,074717,074757,071111,
        075757,075717,025755,065656,074447,065556,074647,074644};
    if (!rows[0][0]) {
        for (int r=0;r<1024;r++) {
            for (int x=0;x<640;x++) {
                int line=r/16,col=x/10;
                int digit=((line*17+col*23)^(line*col))&15;
                BOOL ink=x%10<6 && r%16<10 && ((glyphs[digit]>>(14-(r%16)/2*3-(x%10)/2))&1);
                rows[r][x]=ink?(col<8?144:220):46;
            }
        }
    }
    for (int r=0;r<320;r++) memcpy(y+(128+r)*stride+64,rows[(r+(id-1)*3)%1024],640);
}

static BOOL paint(CVPixelBufferRef pixel,uint32_t id,const Sink *sink) {
    if (!CVPixelBufferGetIOSurface(pixel) || CVPixelBufferGetPlaneCount(pixel)!=2 ||
        CVPixelBufferLockBaseAddress(pixel,0)) return NO;
    const size_t ys=CVPixelBufferGetBytesPerRowOfPlane(pixel,0);
    const size_t cs=CVPixelBufferGetBytesPerRowOfPlane(pixel,1);
    uint8_t *y=CVPixelBufferGetBaseAddressOfPlane(pixel,0);
    uint8_t *cbcr=CVPixelBufferGetBaseAddressOfPlane(pixel,1);
    size_t height=CVPixelBufferGetHeight(pixel);
    memset(y,32,height*ys);
    memset(cbcr,128,height/2*cs);
    if (sink->motion) {
        uint8_t tile[4096];
        for (unsigned x=0;x<4096;x++) tile[x]=16+((x*0x153749u)>>16)%220;
        for (size_t r=0;r<height;r++) {
            size_t offset=(r*11+(id-1)*(r/32+3))%2048;
            memcpy(y+r*ys,tile+offset,CVPixelBufferGetWidth(pixel));
        }
    } else if (sink->scroll || sink->stationary) {
        textRows(y,ys,id);
    }
    uint8_t marker[HB_MARKER_HEIGHT][HB_MARKER_WIDTH*4];
    hb_marker_write(&marker[0][0],sizeof marker,sizeof marker[0],id);
    for (int row=0;row<HB_MARKER_HEIGHT;row++)
        for (int x=0;x<HB_MARKER_WIDTH;x++) y[(64+row)*ys+64+x]=marker[row][x*4];
    if (sink->scroll || sink->motion || sink->stationary) {
        CVPixelBufferUnlockBaseAddress(pixel,0);
        return YES;
    }
    int left=(id*8)%(CVPixelBufferGetWidth(pixel)-128);
    for (int row=480;row<608;row++) memset(y+row*ys+left,150,128);
    for (int row=240;row<304;row++)
        for (int x=left;x<left+128;x+=2) {
            cbcr[row*cs+x]=122;
            cbcr[row*cs+x+1]=66;
        }
    CVPixelBufferUnlockBaseAddress(pixel,0);
    return YES;
}

static int segment(Sink *sink,int fps,int first,int end,int mbps,BOOL small) {
    sink->resized=first && sink->width!=(small?1280:Width);
    sink->first=first;
    sink->width=small?1280:Width;
    sink->height=small?720:Height;
    VTCompressionSessionRef vt=NULL;
    NSMutableDictionary *spec=[@{(__bridge NSString *)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder:@YES} mutableCopy];
    if (sink->adaptive && sink->motion && getenv("HARBOR_TEST_LOW_LATENCY"))
        spec[(__bridge NSString *)kVTVideoEncoderSpecification_EnableLowLatencyRateControl]=@YES;
    NSDictionary *attrs=@{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                          (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    OSStatus err=VTCompressionSessionCreate(NULL,sink->width,sink->height,kCMVideoCodecType_H264,
        (__bridge CFDictionaryRef)spec,(__bridge CFDictionaryRef)attrs,NULL,outputFrame,sink,&vt);
    if (err) {fprintf(stderr,"VTCompressionSessionCreate %d\n",(int)err);return 1;}
    CFStringRef level=fps==120?kVTProfileLevel_H264_High_5_1:
                      fps==60?kVTProfileLevel_H264_High_4_2:kVTProfileLevel_H264_High_4_1;
    NSDictionary *props=@{
        (__bridge NSString *)kVTCompressionPropertyKey_RealTime:@YES,
        (__bridge NSString *)kVTCompressionPropertyKey_AllowFrameReordering:@NO,
        (__bridge NSString *)kVTCompressionPropertyKey_ProfileLevel:(__bridge NSString *)level,
        (__bridge NSString *)kVTCompressionPropertyKey_ExpectedFrameRate:@(fps),
        (__bridge NSString *)kVTCompressionPropertyKey_AverageBitRate:@(mbps*1000000),
        (__bridge NSString *)kVTCompressionPropertyKey_MaxKeyFrameInterval:@(fps*10),
        (__bridge NSString *)kVTCompressionPropertyKey_ColorPrimaries:(__bridge NSString *)kCVImageBufferColorPrimaries_ITU_R_709_2,
        (__bridge NSString *)kVTCompressionPropertyKey_TransferFunction:(__bridge NSString *)kCVImageBufferTransferFunction_ITU_R_709_2,
        (__bridge NSString *)kVTCompressionPropertyKey_YCbCrMatrix:(__bridge NSString *)kCVImageBufferYCbCrMatrix_ITU_R_709_2};
    err=VTSessionSetProperties(vt,(__bridge CFDictionaryRef)props);
    if (!err) err=VTCompressionSessionPrepareToEncodeFrames(vt);
    uint8_t hello[16]={'H','A','V','2',16,0,1,2,128,7,56,4,(uint8_t)fps};
    if (!first && !err && fwrite(hello,1,16,sink->output)!=16) err=-1;
    NSDictionary *force=@{(__bridge NSString *)kVTEncodeFrameOptionKey_ForceKeyFrame:@YES};
    if (!first) sink->start=nowNS();
    uint64_t base=first && sink->adaptive?nowNS():sink->start;
    uint64_t sampled=base;
    int submitted=first, slow=0, pressure=0, quiet=0;
    int pace=sink->limit?MIN(fps,sink->limit):fps;
    for (int i=first;!err && i<end;i++) {
        @autoreleasepool {
            uint64_t deadline=base+(uint64_t)(sink->adaptive?i-first:i)*1000000000/pace;
            BOOL refresh=sink->stationary && i==1;
            if (refresh) {
                err=VTCompressionSessionCompleteFrames(vt,kCMTimeInvalid);
                if (!err) err=VTSessionSetProperty(vt,kVTCompressionPropertyKey_MaxAllowedFrameQP,
                                                    (__bridge CFNumberRef)@12);
                if (err) break;
                deadline=nowNS()+500000000;
            }
            uint64_t now=nowNS();
            if (sink->adaptive && MAX(deadline,now)>=sink->start+sink->duration) break;
            if (deadline>now) [NSThread sleepForTimeInterval:(deadline-now)/1e9];
            now=nowNS();
            if (sink->adaptive && !sink->stationary && now-sampled>=500000000) {
                CFTypeRef pending=NULL;
                err=VTSessionCopyProperty(vt,kVTCompressionPropertyKey_NumberOfPendingFrames,NULL,&pending);
                if (err || !pending) {err=-6;break;}
                int depth=[CFBridgingRelease(pending) intValue];
                double rate=(i-submitted)*1e9/(now-sampled);
                slow=(rate<fps*0.95 || depth>4)?slow+1:0;
                if (depth>4 || slow) pressure|=4;
                quiet=pressure?0:quiet+1;
                int next=pressure?MAX(fps/6,sink->bitrate*3/4):
                    MIN(mbps,sink->bitrate+(quiet>=3?2:0));
                if (next!=sink->bitrate) {
                    err=VTSessionSetProperty(vt,kVTCompressionPropertyKey_AverageBitRate,
                        (__bridge CFNumberRef)@(next*1000000));
                    if (err) break;
                    if (next<sink->bitrate) sink->reductions++;
                    sink->bitrate=next;
                    fprintf(stderr,"{\"pressure\":%d,\"targetMbps\":%d}\n",pressure,next);
                }
                sampled=now;
                submitted=i;
                pressure=0;
                if (slow>=2 && fps>30) {
                    fprintf(stderr,"{\"tier\":%d,\"measured\":%.2f,\"pending\":%d,\"reason\":\"%s\"}\n",
                            fps/2,rate,depth,depth>4?"queue":"rate");
                    break;
                }
            }
            CVPixelBufferRef pixel=NULL;
            CVPixelBufferPoolRef pool=VTCompressionSessionGetPixelBufferPool(vt);
            if (!pool || CVPixelBufferPoolCreatePixelBuffer(NULL,pool,&pixel)) {err=-2;break;}
            Source *src=malloc(sizeof *src);
            if (!src || !paint(pixel,refresh?1:i+1,sink)) {free(src);CVPixelBufferRelease(pixel);err=-3;break;}
            BOOL requested=NO;
            if (sink->feedback) {
                uint8_t commands[64];
                ssize_t count=recv(fileno(sink->output),commands,sizeof commands,MSG_DONTWAIT);
                if (!count || (count<0 && errno!=EAGAIN && errno!=EINTR)) err=-4;
                for (ssize_t j=0;j<count;j++) {
                    if (commands[j]==1) requested=YES;
                    else if (sink->adaptive && (commands[j]&0xfc)==0x10) {
                        pressure|=commands[j]&3;
                        sink->reports++;
                    } else err=-5;
                }
                if (err) {free(src);CVPixelBufferRelease(pixel);break;}
                if (requested) sink->requested++;
            }
            *src=(Source){i+1,nowNS()-sink->start,refresh || requested || i==first || (uint64_t)i+1==sink->force};
            CFDictionaryRef options=src->forced?(__bridge CFDictionaryRef)force:NULL;
            CMTime pts=(sink->adaptive || refresh)?CMTimeMake(src->capture,1000000000):CMTimeMake(i,fps);
            err=VTCompressionSessionEncodeFrame(vt,pixel,pts,CMTimeMake(1,fps),options,src,NULL);
            CVPixelBufferRelease(pixel);
            if (err) free(src);
        }
    }
    OSStatus finish=VTCompressionSessionCompleteFrames(vt,kCMTimeInvalid);
    VTCompressionSessionInvalidate(vt);
    CFRelease(vt);
    if (sink->adaptive && slow>=2 && fps>30) sink->tier=fps/2;
    return err || finish || sink->failed || (!sink->adaptive && sink->emitted!=(uint64_t)end);
}

static int encode(Sink *sink,int fps,int seconds,int mbps) {
    int total=fps*seconds;
    int result;
    if (sink->stationary) {
        sink->tier=fps;
        sink->duration=(uint64_t)seconds*1000000000;
        result=segment(sink,fps,0,2,mbps,NO);
        if (!result && sink->emitted!=2) result=1;
        uint64_t now=nowNS();
        if (!result && now<sink->start+sink->duration)
            [NSThread sleepForTimeInterval:(sink->start+sink->duration-now)/1e9];
    } else if (sink->adaptive) {
        sink->duration=(uint64_t)seconds*1000000000;
        sink->tier=fps;
        sink->bitrate=mbps;
        do {
            fps=sink->tier;
            sink->bitrate=MIN(sink->bitrate,fps==120?100:fps);
            result=segment(sink,fps,(int)sink->emitted,total,sink->bitrate,NO);
        } while (!result && fps!=sink->tier);
        fprintf(stderr,"{\"finalFPS\":%d,\"reports\":%d,\"reductions\":%d}\n",
                sink->tier,sink->reports,sink->reductions);
    } else if ([NSProcessInfo.processInfo.environment[@"HARBOR_VIDEO_RESIZE"] isEqual:@"1"]) {
        result=segment(sink,fps,0,total/3,mbps,NO) ||
               segment(sink,fps,total/3,2*total/3,mbps,YES) ||
               segment(sink,fps,2*total/3,total,mbps,NO);
    } else result=segment(sink,fps,0,total,mbps,NO);
    if (sink->feedback) fprintf(stderr,"{\"dropped\":%u,\"forced\":%u}\n",sink->dropped,sink->requested);
    fprintf(stderr,"{\"frames\":%llu,\"bytes\":%llu,\"elapsed\":%.6f,\"error\":%d,\"startNS\":%llu}\n",
        sink->emitted,sink->bytes+16,(nowNS()-sink->start)/1e9,result,sink->start);
    return result;
}

int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc!=6) {
            fprintf(stderr,"usage: encode OUTPUT.hav2 FPS SECONDS MBPS FORCE_IDR_FRAME\n");
            return 2;
        }
        int fps=atoi(argv[2]), seconds=atoi(argv[3]), mbps=atoi(argv[4]), force=atoi(argv[5]);
        if ((fps!=30 && fps!=60 && fps!=120) || seconds<1 || seconds>3601 ||
            mbps<fps/6 || mbps>(fps==120?100:fps) || force<0 || force>fps*seconds) return 2;
        FILE *out=!strcmp(argv[1],"-")?stdout:fopen(argv[1],"wbx");
        if (!out) {perror("output");return 2;}
        Sink sink={.output=out,.force=force};
        NSDictionary *env=NSProcessInfo.processInfo.environment;
        sink.stationary=[env[@"HARBOR_VIDEO_SCENE"] isEqual:@"static"];
        sink.scroll=[env[@"HARBOR_VIDEO_SCENE"] isEqual:@"scroll"];
        sink.motion=[env[@"HARBOR_VIDEO_SCENE"] isEqual:@"motion"];
        if ([env[@"HARBOR_VIDEO_FEEDBACK"] isEqual:@"1"]) {
            sink.feedback=YES;
            sink.adaptive=[env[@"HARBOR_VIDEO_ADAPT"] isEqual:@"1"];
            sink.limit=[env[@"HARBOR_VIDEO_LIMIT"] intValue];
            if (sink.limit<0 || sink.limit>120) return 2;
            sink.loss=[env[@"HARBOR_VIDEO_LOSS"] intValue];
            sink.jitter=[env[@"HARBOR_VIDEO_JITTER"] intValue];
            sink.corrupt=[env[@"HARBOR_VIDEO_CORRUPT"] intValue];
            if (out!=stdout || sink.loss<0 || sink.loss>5 || sink.jitter<0 || sink.jitter>100) return 2;
            setvbuf(out,NULL,_IONBF,0);
        }
        int result=encode(&sink,fps,seconds,mbps);
        return fclose(out)?1:result;
    }
}
