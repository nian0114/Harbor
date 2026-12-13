#pragma once
#include <cstdint>
#include <optional>
#include <array>

namespace harbor {
struct WindowIdentity {
    uintptr_t handle;
    uint32_t session, pid, thread;
    uint64_t created;
    bool operator==(const WindowIdentity&) const = default;
    std::array<uint8_t,40> header(uint64_t generation) const {
        std::array<uint8_t,40> bytes{'H','A','W','1'};
        auto put=[&](int offset,uint64_t value,int length) {
            for (int i=0;i<length;i++) bytes[offset+i]=uint8_t(value>>(8*i));
        };
        put(4,session,4);
        put(8,handle,8);
        put(16,pid,4);
        put(20,thread,4);
        put(24,created,8);
        put(32,generation,8);
        return bytes;
    }
};

class WindowConsent {
    std::optional<WindowIdentity> current;
    uint64_t generation = 0;
public:
    void stop() {
        current.reset();
        ++generation;
    }
    uint64_t confirm(WindowIdentity listed, WindowIdentity observed, uint32_t session) {
        stop();
        if (!listed.handle || !listed.pid || !listed.thread || !listed.created ||
            listed.session != session || listed != observed) return 0;
        current = listed;
        return generation;
    }
    bool valid(uint64_t token, WindowIdentity observed) const {
        return token && generation == token && current && *current == observed;
    }
};
}
