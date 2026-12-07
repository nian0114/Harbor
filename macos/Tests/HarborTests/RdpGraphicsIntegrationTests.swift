import CHarbor
import Darwin
import Foundation
import XCTest

/// Opt-in acceptance against a GFX server (for example GNOME Remote Desktop).
/// Require an explicit certificate pin; never modify the user's trust store.
final class RdpGraphicsIntegrationTests: XCTestCase {
    func testPinnedGraphicsServerProducesFramesAndReconnectsAtEveryColorDepth() throws {
        let env = ProcessInfo.processInfo.environment
        let prefix = "HARBOR_TEST_RDP_GFX_"
        guard let host = env[prefix + "HOST"], let user = env[prefix + "USER"],
              let password = env[prefix + "PASSWORD"], let pin = env[prefix + "CERT"] else {
            throw XCTSkip("Set HARBOR_TEST_RDP_GFX_HOST/USER/PASSWORD/CERT for real GFX acceptance")
        }
        let port = Int32(env[prefix + "PORT"] ?? "3389") ?? 3389
        XCTAssertEqual(hb_core_init(), 0)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        // Exercise legacy presets and every explicit setting. Low depths must
        // retain GFX support for servers that require the graphics pipeline.
        let modes: [(quality: hb_rd_quality, depth: Int32)] = [
            (HB_RD_Q_BALANCED, 0), (HB_RD_Q_FAST, 0),
            (HB_RD_Q_BALANCED, 32), (HB_RD_Q_BALANCED, 24),
            (HB_RD_Q_BALANCED, 16), (HB_RD_Q_BALANCED, 8),
        ]
        for (quality, depth) in modes {
            var options = hb_rd_opts()
            options.proto = HB_RD_RDP; options.port = port; options.quality = quality
            options.color_depth = depth
            options.width = 1024; options.height = 768; options.view_only = true
            options.connect_timeout_s = 8
            let rd = host.withCString { h in user.withCString { u in password.withCString { p in
                pin.withCString { f in directory.path.withCString { config in
                    options.host = h; options.user = u; options.password = p
                    options.cert_fp = f; options.freerdp_config_dir = config
                    return hb_rd_new(&options)
                } }
            } } }
            let session = try XCTUnwrap(rd)
            defer { hb_rd_free(session) }
            var connected = false, decoded = false, exited = false
            var actualDepth = 0
            var reportedSize: (Int32, Int32)?
            var failure: String?
            let deadline = ProcessInfo.processInfo.systemUptime + 20
            while ProcessInfo.processInfo.systemUptime < deadline && !decoded && !exited && failure == nil {
                var descriptor = pollfd(fd: hb_rd_event_fd(session), events: Int16(POLLIN), revents: 0)
                _ = poll(&descriptor, 1, 100)
                var event = hb_rd_event()
                while hb_rd_next_event(session, &event) {
                    switch event.type {
                    case HB_RD_EV_CONNECTED: connected = true
                    case HB_RD_EV_COLOR_DEPTH: actualDepth = Int(event.code)
                    case HB_RD_EV_RESIZE: reportedSize = (event.w, event.h)
                    case HB_RD_EV_CERT:
                        hb_rd_cert_reply(session, false); failure = "Server did not match the explicit certificate pin"
                    case HB_RD_EV_PROMPT:
                        hb_rd_prompt_reply(session, nil, nil, nil); failure = "Unexpected credential prompt"
                    case HB_RD_EV_ERROR:
                        failure = event.text2.map { String(cString: $0) } ?? "RDP connection failed"
                    case HB_RD_EV_EXIT: exited = true
                    case HB_RD_EV_FRAME where event.w > 0 && event.h > 0:
                        var pixels: UnsafePointer<UInt8>?
                        var width: Int32 = 0, height: Int32 = 0, stride: Int32 = 0
                        if hb_rd_fb_lock(session, &pixels, &width, &height, &stride), let pixels {
                            var nonblack = 0
                            for y in 0..<Int(height) { for x in 0..<Int(width) {
                                let offset = y * Int(stride) + x * 4
                                if pixels[offset] != 0 || pixels[offset + 1] != 0 || pixels[offset + 2] != 0 { nonblack += 1 }
                            } }
                            // Resizing can invalidate a blank pixel; require a decoded desktop update.
                            decoded = nonblack > 1000
                            if decoded {
                                XCTAssertGreaterThan(width, 100); XCTAssertGreaterThan(height, 100)
                                if let reportedSize {
                                    XCTAssertEqual(width, reportedSize.0); XCTAssertEqual(height, reportedSize.1)
                                }
                                print("RDP GFX decoded desktop: \(width)x\(height); mode=\(quality.rawValue); depth=\(depth)")
                            }
                            hb_rd_fb_unlock(session)
                        }
                    default: break
                    }
                    hb_rd_event_clear(&event)
                }
            }
            hb_rd_close(session)
            let closeDeadline = ProcessInfo.processInfo.systemUptime + 5
            while !exited && ProcessInfo.processInfo.systemUptime < closeDeadline {
                var event = hb_rd_event()
                while hb_rd_next_event(session, &event) {
                    if event.type == HB_RD_EV_EXIT { exited = true }
                    hb_rd_event_clear(&event)
                }
                if !exited { usleep(10_000) }
            }
            XCTAssertNil(failure, failure ?? "")
            XCTAssertTrue(connected, "The pinned GFX server must authenticate")
            XCTAssertEqual(actualDepth, 32, "A GFX-only server must report its actual 32-bit format")
            XCTAssertTrue(decoded, "CONNECTED alone must not count as a working graphics pipeline")
            XCTAssertTrue(exited, "GFX channels must shut down before the next connection")
        }
    }
}
