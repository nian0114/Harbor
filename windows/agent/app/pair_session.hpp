#pragma once
#include "../agent_link.hpp"
#include "../pairing.hpp"
#include "../../../core/src/agent_identity.h"
#include <atomic>
#include <memory>
#include <mutex>
#include <thread>

namespace harbor {
class PairSession {
    std::atomic_bool cancelled{false}, accepted{false}, finished{false};
    std::atomic_bool linked{false};
    std::mutex mutex;
    hb_agent_pair displayed{};
    std::thread worker;

    void run() {
        Fingerprint fingerprint{};
        EVP_PKEY *key=nullptr;
        X509 *cert=nullptr;
        if (!hb_agent_identity(&key,&cert,fingerprint.data())) return;
        std::unique_ptr<EVP_PKEY,decltype(&EVP_PKEY_free)> signing(key,EVP_PKEY_free);
        std::unique_ptr<X509,decltype(&X509_free)> leaf(cert,X509_free);
        Pairing<WtsAgentChannel> client;
        if (cancelled || !client.begin(fingerprint)) return;
        auto deadline=GetTickCount64()+120000;
        AgentLink link;
        bool started=false;
        while (!cancelled) {
            auto state=client.snapshot();
            if (state.action!=HB_PAIR_GRANTED && GetTickCount64()>=deadline) break;
            {
                std::lock_guard lock(mutex);
                displayed=state;
            }
            if (state.action==HB_PAIR_OFFER) {
                if (accepted && !client.confirm(state)) return;
                Sleep(50);
            } else if (state.action==HB_PAIR_GRANTED) {
                if (!started && !link.open(state,cert,key)) break;
                started=true;
                auto next=GetTickCount64()+250;
                while (!cancelled && GetTickCount64()<next) {
                    if (!link.pump()) { cancelled=true; break; }
                    linked=link.ready();
                }
                if (!cancelled && !client.poll()) return;
            } else {
                for (int i=0;i<5 && !cancelled;i++) Sleep(50);
                if (!cancelled && !client.poll()) return;
            }
        }
        client.stop();
    }
public:
    PairSession():worker([this] { run(); finished=true; }) {}
    ~PairSession() {
        cancel();
        worker.join();
    }
    void cancel() { cancelled=true; }
    bool done() const { return finished; }
    bool connected() const { return linked && !cancelled && !finished; }
    hb_agent_pair snapshot() {
        std::lock_guard lock(mutex);
        if (cancelled || finished) return {};
        return displayed;
    }
    void confirm(const hb_agent_pair& seen) {
        auto current=snapshot();
        if (current.action==HB_PAIR_OFFER && seen.action==HB_PAIR_OFFER &&
            hb_pair_matches(&seen,&current)) accepted=true;
    }
};
}
