"""Run the loopback-only QUIC interoperability check after build-agent-quic.sh."""
from pathlib import Path
import argparse
import json
import math
import os
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / ".cache/windows-agent/quic-mac-1.26.0/client"


def check(folder, pin, protocol, expected, client="client.der", fixture=None, split=False, stress=False):
    extra = [fixture] if fixture else []
    if split:
        extra.append("split")
    server = subprocess.Popen(["./listener",client,*extra], cwd=folder, stdout=subprocess.PIPE, text=True)
    try:
        port = int(server.stdout.readline())
        started = time.monotonic()
        env = os.environ.copy()
        env.pop("HARBOR_TEST_QUIC_LOSS", None)
        if stress:
            env["HARBOR_TEST_QUIC_LOSS"] = "1"
        result = subprocess.run([CLIENT, str(port), pin, protocol,*extra], cwd=folder, timeout=6,env=env)
        elapsed = (time.monotonic()-started)*1000
        if expected:
            result.check_returncode()
            if server.wait(timeout=3):
                raise RuntimeError(f"listener failed: {server.returncode}")
            print("split" if split else "ordered", f"{elapsed:.1f} ms",server.stdout.read().strip())
        elif result.returncode != 9:
            raise RuntimeError("unexpected result for rejected connection")
    finally:
        if server.poll() is None:
            server.terminate()
        server.wait(timeout=3)


def playback(folder, app, fixture, seconds):
    env = dict(os.environ, HARBOR_TEST_QUIC_PACED="1", HARBOR_VIDEO_JSON="1")
    env.pop("HARBOR_TEST_QUIC_LOSS",None)
    extra = [fixture,"split"]
    listener = subprocess.Popen(["./listener","client.der",*extra], cwd=folder,
                                stdout=subprocess.PIPE, bufsize=0, env=env)
    viewer = None
    try:
        port = int(listener.stdout.readline())
        viewer = subprocess.Popen([app.resolve()/"Contents/MacOS/Harbor","agent-video","--verify-pattern"],
                                  stdin=listener.stdout, stdout=subprocess.PIPE, env=env, text=True)
        listener.stdout.close()
        subprocess.run([CLIENT,str(port),"server.pem","harbor-test",*extra], cwd=folder,
                       env=env, check=True, timeout=seconds+9)
        output, _ = viewer.communicate(timeout=6)
        print(output,flush=True)
        if viewer.returncode or listener.wait(timeout=2):
            raise RuntimeError("QUIC playback failed")
        stats, video = [json.loads(line) for line in output.splitlines() if line.startswith("{")]
        return (stats["sourceVerified"] and stats["measured"] >= (seconds-1)*120-60 and stats["fps"] >= 119.5
                and stats["longIntervalRatio"] < 0.01 and stats["lossRatio"] < 0.01
                and video["received"] == seconds*120 and video["rejectedPictures"] == 0
                and video["width"] == 1920 and video["height"] == 1080
                and video["visible"] and video["builtin"] and video["maxHz"] >= 120 and not video["lowPower"])
    finally:
        for process in (listener,viewer):
            if process and process.poll() is None:
                process.kill()
                process.wait()


def recovery_stats(trace, start_ns, limit_end_ns, fps):
    phases = {"before": [], "limited": [], "after": []}
    end = limit_end_ns/1e9
    previous = steady = recovery = None
    for capture, encode, receive, decode, present in trace:
        delay = (present-start_ns/1e9-capture)*1000
        if not math.isfinite(delay) or delay < 0 or (previous is not None and present <= previous):
            raise ValueError("invalid loopback timing")
        phase = "before" if present < end-1 else "limited" if present < end else "after"
        phases[phase].append((delay, (encode-capture)*1000, (receive-start_ns/1e9-encode)*1000,
                              (decode-receive)*1000, (present-decode)*1000))
        if present >= end and recovery is None:
            if delay > 50:
                steady = None
            elif steady is None or present > previous+1.5/fps:
                steady = present
            elif present-steady >= 0.5:
                recovery = (steady-end)*1000
        previous = present
    labels = ("total", "encode", "transit", "decode", "display")
    return dict(recoveredAfterMS=recovery, p95MS={
        phase: {label: round(sorted(column)[math.ceil(len(values)*0.95)-1], 2)
                for label, column in zip(labels, zip(*values))}
        for phase, values in phases.items()})


def live_trial(folder,app,adaptive,motion,expiry,loss_reset,seconds,low_latency,cost_aware):
    env = dict(os.environ,HARBOR_VIDEO_JSON="1",HARBOR_VIDEO_FEEDBACK="1",HARBOR_VIDEO_SCENE="drag")
    env["HARBOR_TEST_QUIC_SECONDS"] = str(seconds)
    env.pop("HARBOR_TEST_LOW_LATENCY",None)
    env.pop("HARBOR_TEST_QUIC_COST",None)
    if cost_aware:
        env["HARBOR_TEST_QUIC_COST"] = "1"
    if low_latency:
        env["HARBOR_TEST_LOW_LATENCY"] = "1"
    frames = seconds*120
    for key in ("HARBOR_TEST_QUIC_LOSS","HARBOR_TEST_QUIC_PACED","HARBOR_VIDEO_ADAPT",
                "HARBOR_TEST_QUIC_EXPIRY","HARBOR_TEST_QUIC_MOTION","HARBOR_VIDEO_LIMIT",
                "HARBOR_VIDEO_LOSS","HARBOR_VIDEO_CORRUPT","HARBOR_VIDEO_JITTER"):
        env.pop(key,None)
    if loss_reset:
        env["HARBOR_TEST_QUIC_LOSS"] = "1"
    if adaptive:
        env["HARBOR_VIDEO_ADAPT"] = "1"
    if expiry:
        env["HARBOR_TEST_QUIC_EXPIRY"] = "1"
    if motion:
        env["HARBOR_VIDEO_SCENE"] = "motion"
        env["HARBOR_TEST_QUIC_MOTION"] = "1"
    processes = []
    def start(command, **opts):
        process = subprocess.Popen(command,cwd=folder,env=env,**opts)
        processes.append(process)
        return process
    try:
        rx,display = socket.socketpair()
        tx,source = socket.socketpair()
        with rx,display,tx,source:
            listener = start(["./listener","client.der","-","split"],stdin=rx,stdout=subprocess.PIPE)
            port = listener.stdout.readline().decode().strip()
            rx.close()
            viewer = start([app.resolve()/"Contents/MacOS/Harbor","agent-video","--verify-pattern"],
                           stdin=display,stdout=subprocess.PIPE,text=True)
            display.close()
            client = start([CLIENT,port,"server.pem","harbor-test","-","split"],stdin=tx,
                           stdout=subprocess.PIPE,text=True)
            tx.close()
            encoder = start(["./encode","-","120",str(seconds),"40","0"],stdout=source,
                            stderr=subprocess.PIPE,text=True)
            source.close()
            output,_ = viewer.communicate(timeout=seconds+13)
            print("\n".join(line for line in output.splitlines() if '"liveTrace"' not in line),flush=True)
            try:
                codes = [p.wait(timeout=3) for p in processes]
            except subprocess.TimeoutExpired as exc:
                raise RuntimeError(f"listener, viewer, client, encoder: {[p.poll() for p in processes]}") from exc
            if any(codes):
                print(client.stdout.read(),flush=True)
                print(encoder.stderr.read(),flush=True)
                raise RuntimeError(f"listener, viewer, client, encoder: {codes}")
            stats,video = [json.loads(line) for line in output.splitlines() if line.startswith("{")]
            log = encoder.stderr.read()
            print(log)
            if adaptive:
                transport = client.stdout.read()
                print(transport)
                print("supersededPictures",video["supersededPictures"])
                rows = [json.loads(line) for line in log.splitlines() if line.startswith("{")]
                end_ns = next(int(line.split("=")[1]) for line in transport.splitlines() if line.startswith("limitEndNS="))
                if not video["liveTrace"] or len(video["liveTrace"]) != stats["measured"]:
                    raise RuntimeError("incomplete loopback trace")
                print(json.dumps(recovery_stats(video["liveTrace"], rows[-1]["startNS"], end_ns, stats["targetFPS"])))
                feedback = next(r for r in rows if "reports" in r)
                if motion:
                    keys = [r["keyBytes"] for r in rows if "keyFrame" in r]
                    if not keys or min(keys) <= 0:
                        raise RuntimeError("missing motion keyframe sizes")
                    print(json.dumps(dict(lowLatency=low_latency,costAware=cost_aware,maxKeyBytes=max(keys))))
                if not (feedback["reports"] and (expiry or feedback["reductions"]) and video["visible"]
                        and not video["pendingRecoveries"] and len(video["recoveryMS"])==video["idrRequests"]
                        and stats["sourceVerified"] and video["rejectedPictures"]==0
                        and video["received"]==rows[-1]["frames"]):
                    raise RuntimeError("transport pressure did not reach the encoder")
                return
            reset = float(client.stdout.readline())
            transport = client.stdout.read().strip()
            print(transport)
            if loss_reset:
                counts = next((line for line in transport.splitlines() if line.startswith("packets=")), "")
                observed = dict(field.split("=",1) for field in counts.split())
                packets = int(observed.get("packets",0))
                dropped = int(observed.get("dropped",0))
                delayed = int(observed.get("delayed",0))
                if packets < 20 or dropped != packets//20 or delayed != packets//7-packets//140:
                    raise RuntimeError(f"unexpected loss or jitter injection: {counts}")
                print(json.dumps(dict(packetLossRatio=dropped/packets,delayedPackets=delayed)))
            if len(video["recoveryPresentations"]) != 1:
                raise RuntimeError("expected exactly one visible recovery")
            recovery = (video["recoveryPresentations"][0]-reset)*1000
            print(json.dumps(dict(resetToPresentMS=recovery)))
            if not (stats["sourceVerified"] and video["visible"] and video["idrRequests"]==1
                    and 0<recovery<250
                    and len(video["recoveryMS"])==1 and video["pendingRecoveries"]==0
                    and video["rejectedPictures"]==0 and video["received"]==frames
                    and frames-120<video["decodedPictures"]<=frames-2 and stats["lostFrames"]>=2):
                raise RuntimeError("reset did not recover cleanly")
    finally:
        for p in processes:
            if p.poll() is None:
                p.kill()
                p.wait()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app",type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--reset",action="store_true")
    mode.add_argument("--loss-reset",action="store_true",
                      help="reset one live picture stream with 5%% packet loss and jitter")
    mode.add_argument("--adaptive",action="store_true")
    mode.add_argument("--motion",action="store_true")
    mode.add_argument("--motion-expiry",action="store_true",
                      help="combine high motion with deadline-based picture recovery")
    mode.add_argument("--expiry",action="store_true")
    parser.add_argument("--seconds",type=int,choices=(6,60),default=6)
    parser.add_argument("--cost-aware",action="store_true",
                        help="consider recovery picture transfer time before resetting references")
    parser.add_argument("--low-latency",action="store_true",
                        help="request VideoToolbox low latency rate control for high motion")
    args = parser.parse_args()
    if args.cost_aware and not args.motion_expiry:
        parser.error("--cost-aware requires --motion-expiry")
    args.motion = args.motion or args.motion_expiry
    if args.low_latency and not args.motion:
        parser.error("--low-latency requires --motion or --motion-expiry")
    args.expiry = args.expiry or args.motion_expiry
    args.reset = args.reset or args.loss_reset
    args.adaptive = args.adaptive or args.motion or args.expiry
    if (args.reset or args.adaptive) and not args.app:
        parser.error("live trials require --app")
    with tempfile.TemporaryDirectory() as folder:
        def run(*args):
            subprocess.run(args, cwd=folder, check=True, stderr=subprocess.PIPE)

        run("swiftc", "-parse-as-library", ROOT / "macos/Tests/AgentQUIC/Listener.swift", "-o", "listener")
        for role in ("server", "client"):
            run("openssl", "req", "-new", "-x509", "-nodes", "-days", "1",
                "-newkey", "rsa:2048", "-keyout", role+".key", "-out", role+".pem",
                "-subj", "/CN=localhost")
            run("openssl", "x509", "-in", role+".pem", "-outform", "der", "-out", role+".der")
        run("openssl", "rsa", "-in", "server.key", "-outform", "der", "-out", "key.der")
        check(folder, "server.pem", "harbor-test", True)
        check(folder, "client.pem", "harbor-test", False)
        check(folder, "server.pem", "harbor-test", False, "server.der")
        check(folder, "server.pem", "invalid-test", False)
        for mode in ("accept", "reject", "stall"):
            with subprocess.Popen(["./listener","client.der"],cwd=folder,stdout=subprocess.PIPE,
                                  env=dict(os.environ,HARBOR_TEST_LINK=mode)) as server:
                try:
                    port = int(server.stdout.readline())
                    subprocess.run([CLIENT.with_name("agent-link"),str(port),mode],cwd=folder,check=True,timeout=8)
                    if server.wait(timeout=4):
                        raise RuntimeError(f"Agent link listener failed: {server.returncode}")
                    print("Agent nonce",mode,"passed")
                finally:
                    if server.poll() is None:
                        server.terminate()
        fixture = Path(folder)/"video.hav2"
        if args.reset or args.adaptive:
            run("clang","-O2","-fobjc-arc","-framework","VideoToolbox","-framework","CoreVideo",
                "-framework","CoreMedia","-framework","Foundation",ROOT/"macos/Tests/AgentVideoEncoder/main.m",
                "-o","encode")
            live_trial(folder,args.app,args.adaptive,args.motion,args.expiry,args.loss_reset,args.seconds,args.low_latency,args.cost_aware)
            return
        if args.app:
            run("python3", ROOT/"scripts/test-agent-encoder.py","--fps","120","--seconds",str(args.seconds),"--output",fixture)
            results = [playback(folder,args.app,fixture,args.seconds) for _ in range(3)]
            if not all(results):
                raise RuntimeError(f"QUIC playback checks: {results}")
            return
        run("python3", ROOT/"scripts/test-agent-encoder.py", "--fps","120","--seconds","2","--output",fixture)
        run("clang++","-std=c++20","-Wall","-Wextra","-Werror",ROOT/"windows/agent/tests/hav2.cpp","-o","hav2")
        subprocess.run(["./hav2",fixture],cwd=folder,check=True)
        for _ in range(3):
            check(folder, "server.pem", "harbor-test", True, fixture=fixture)
            check(folder, "server.pem", "harbor-test", True, fixture=fixture, split=True)
        for split in (False, True):
            check(folder, "server.pem", "harbor-test", True, fixture=fixture, split=split, stress=True)


if __name__ == "__main__":
    main()
