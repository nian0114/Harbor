#pragma once
#include <cstdint>
#include <optional>

namespace harbor {
struct WindowIdentity {
    uintptr_t handle;
    uint32_t session, pid, thread;
    uint64_t created;
    bool operator==(const WindowIdentity&) const = default;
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
