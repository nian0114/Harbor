#pragma once
#include "../agent_link.hpp"
#include "../pairing.hpp"
#include "../../../core/src/agent_identity.h"
#include <atomic>
#include "../picture_queue.hpp"
#include <memory>
#include <mutex>
#include <thread>

namespace harbor {
class PairSession {
    std::atomic_bool cancelled{false}, accepted{false}, finished{false};
    std::atomic_bool linked{false};
    std::atomic<uint16_t> encoding{0};
    std::atomic_bool keyRequested{false};
    std::atomic_uint pressure{0};
    std::mutex mutex;
    hb_agent_pair displayed{};
    std::array<uint8_t,16> capability{};
    PictureQueue frames;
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
                {
                    std::lock_guard lock(mutex);
                    link.setCapability(capability);
                }
                auto next=GetTickCount64()+250;
                while (!cancelled && GetTickCount64()<next) {
                    {
                        std::lock_guard lock(mutex);
                        auto now=GetTickCount64();
                        if (frames.expired(now)) { cancelled=true; break; }
                        if (frames.requestKey(now)) keyRequested=true;
                        if (link.writable() && !frames.empty()) {
                            if (!link.submit(frames.pop())) { cancelled=true; break; }
                        }
                    }
                    link.setEncoding(encoding.load());
                    if (!link.pump()) { cancelled=true; break; }
                    linked=link.ready();
                    if (link.takeKeyRequest()) keyRequested=true;
                    if (auto report=link.takeFeedback()) pressure.fetch_or(report);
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
    void captureTick(uint16_t value) {
        std::lock_guard lock(mutex);
        frames.captureTick(GetTickCount64());
        encoding=value;
    }
    void setCapability(const std::array<uint8_t,16>& value) {
        std::lock_guard lock(mutex);
        capability=value;
    }
    bool takeKeyRequest() { return keyRequested.exchange(false); }
    unsigned takeFeedback() { return pressure.exchange(0); }
    bool connected() const { return linked && !cancelled && !finished; }
    bool sendPicture(const std::array<uint8_t,40>& header,std::span<const uint8_t> bytes,uint16_t width,uint16_t height,
                     uint64_t capture,uint64_t encoded) {
        if (!connected()) return false;
        std::lock_guard lock(mutex);
        const auto dropped=frames.discarded();
        if (!frames.push(header,bytes,width,height,capture,encoded,GetTickCount64())) {
            cancel();
            return false;
        }
        if (dropped!=frames.discarded()) pressure.fetch_or(0x14);
        return true;
    }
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
