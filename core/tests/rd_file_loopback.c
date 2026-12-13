/* Exercise both production clipboard implementations without a desktop. */
#include "rd_file_receive.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Test framing: FileGroupDescriptorW followed by FileContents in index order. */
static bool export_offer(hb_rd_file_offer *offer, const uint8_t *descriptor, size_t length)
{
    if (fwrite(descriptor, 1, length, stdout) != length) return false;
    for (uint32_t i = 0; i < hb__rd_file_offer_count(offer); i++) {
        uint64_t size;
        if (!hb__rd_file_offer_size(offer, i, &size)) return false;
        for (uint64_t offset = 0; offset < size;) {
            size_t request = size-offset > HB_RD_FILE_CHUNK_LIMIT ? HB_RD_FILE_CHUNK_LIMIT : (size_t)(size-offset);
            uint8_t *chunk = NULL;
            bool ok = hb__rd_file_offer_read(offer, i, offset, request, &chunk, &length) &&
                      length == request && fwrite(chunk, 1, length, stdout) == length;
            free(chunk);
            if (!ok) return false;
            offset += length;
        }
    }
    return fflush(stdout) == 0;
}

int main(int argc, char **argv)
{
    bool exporting = argc == 3 && !strcmp(argv[2], "export");
    if (!exporting && argc != 4) return 2;
    const char *source = argv[1], *destination = argv[2];
    bool cancel = !exporting && !strcmp(argv[3], "cancel");
    bool cancel_before_publish = !exporting && !strcmp(argv[3], "cancel-before-publish");
    if (!exporting && !cancel && !cancel_before_publish && strcmp(argv[3], "transfer")) return 2;
    int result = 1;
    hb_rd_file_offer *offer = hb__rd_file_offer_new(&source, 1);
    hb_rd_remote_files *files = NULL;
    hb_rd_tree_sink *sink = NULL;
    uint8_t *descriptor = NULL;
    size_t length = 0;
    if (!offer || !hb__rd_file_offer_descriptor(offer, &descriptor, &length)) goto done;
    if (exporting) {
        result = export_offer(offer, descriptor, length) ? 0 : 1;
        goto done;
    }
    files = hb__rd_remote_files_parse_tree(descriptor, length, true);
    if (!files || hb__rd_remote_files_count(files) != hb__rd_file_offer_count(offer)) goto done;
    sink = hb__rd_tree_sink_new(destination, files, 0);
    if (!sink) goto done;
    if (cancel_before_publish) {
        result = access(destination, F_OK) ? 0 : 1;
        goto done;
    }
    for (;;) {
        uint32_t index;
        uint64_t offset, size;
        int state = hb__rd_tree_sink_next(sink, &index, &offset, &size);
        if (state < 0) goto done;
        if (!state) {
            if (!cancel) result = 0;
            break;
        }
        if (!access(destination, F_OK) || offset >= size) goto done;
        size_t request = size-offset > HB_RD_FILE_CHUNK_LIMIT ? HB_RD_FILE_CHUNK_LIMIT : (size_t)(size-offset);
        uint8_t *chunk = NULL;
        bool ok = hb__rd_file_offer_read(offer, index, offset, request, &chunk, &length) &&
                  length == request && hb__rd_tree_sink_write(sink, chunk, length);
        free(chunk);
        if (!ok || !access(destination, F_OK)) goto done;
        if (cancel && offset + length < size) {
            result = 0;
            break;
        }
    }
done:
    hb__rd_tree_sink_free(sink);
    hb__rd_remote_files_free(files);
    hb__rd_file_offer_free(offer);
    free(descriptor);
    return result;
}
