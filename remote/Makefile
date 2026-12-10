# Standalone open-source host; no full Harbor Core, database or SSH dependency.
# Linux static release: make STATIC=1 CC=musl-gcc
CC ?= cc
CFLAGS ?= -O2 -DNDEBUG
CPPFLAGS += -D_GNU_SOURCE -D_FILE_OFFSET_BITS=64 -I../core/include -I../core/third_party/cjson
LDLIBS += -lutil -lpthread
# Source distributions can carry the pinned zlib sources for static builds.
ifneq ($(ZLIB_SOURCE),)
CPPFLAGS += -I$(ZLIB_SOURCE)
ZLIB_FILES = adler32.c compress.c crc32.c deflate.c infback.c inffast.c inflate.c inftrees.c trees.c uncompr.c zutil.c
EXTRA_SOURCES = $(addprefix $(ZLIB_SOURCE)/,$(ZLIB_FILES))
else
LDLIBS += -lz
endif
ifeq ($(STATIC),1)
LDFLAGS += -static
endif
SOURCES = session_host.c ../core/src/pty.c ../core/src/persistent.c ../core/third_party/cjson/cJSON.c
harbor-session: $(SOURCES) ../core/include/harbor/persistent.h ../core/include/harbor/pty.h
	$(CC) $(CPPFLAGS) $(CFLAGS) $(SOURCES) $(EXTRA_SOURCES) $(LDFLAGS) $(LDLIBS) -o $@
check: harbor-session
	python3 tests/test_host.py ./harbor-session
	python3 tests/test_artifacts.py
clean:
	rm -f harbor-session
.PHONY: check clean
