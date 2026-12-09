# Standalone open-source host; no full Harbor Core, database or SSH dependency.
# Linux static release: make STATIC=1 CC=musl-gcc
CC ?= cc
CFLAGS ?= -O2 -DNDEBUG
CPPFLAGS += -D_GNU_SOURCE -I../core/include -I../core/third_party/cjson
LDLIBS += -lz -lutil -lpthread
ifeq ($(STATIC),1)
LDFLAGS += -static
endif
SOURCES = session_host.c ../core/src/pty.c ../core/src/persistent.c ../core/third_party/cjson/cJSON.c
harbor-session: $(SOURCES) ../core/include/harbor/persistent.h ../core/include/harbor/pty.h
	$(CC) $(CPPFLAGS) $(CFLAGS) $(SOURCES) $(LDFLAGS) $(LDLIBS) -o $@
check: harbor-session
	python3 tests/test_host.py ./harbor-session
clean:
	rm -f harbor-session
.PHONY: check clean
