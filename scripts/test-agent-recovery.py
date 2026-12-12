"""Exercise HAV2 feedback over one bidirectional loopback connection."""
import argparse
import json
import math
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time


def run(tool, app, seconds, loss, limit=None, scene=None):
    samples = []
    corrupt = 0 if loss or limit is not None else 121
    env = dict(os.environ, HARBOR_VIDEO_JSON="1", HARBOR_VIDEO_FEEDBACK="1",
               HARBOR_VIDEO_CORRUPT=str(corrupt), HARBOR_VIDEO_LOSS=str(loss),
               HARBOR_VIDEO_JITTER="12" if limit is None else "0",
               HARBOR_VIDEO_ADAPT=str(int(limit is not None)), HARBOR_VIDEO_LIMIT=str(limit or 0))
    env["HARBOR_VIDEO_SCENE"] = scene or "drag"
    with socket.create_server(("127.0.0.1", 0)) as listener:
        sender = socket.create_connection(listener.getsockname())
        receiver, peer = listener.accept()
        if peer != sender.getsockname():
            raise RuntimeError("unexpected loopback peer")
    with sender, receiver:
        for sock in (sender, receiver):
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        viewer = subprocess.Popen([app/"Contents/MacOS/Harbor", "agent-video", "--verify-pattern"],
                                  stdin=receiver, stdout=subprocess.PIPE, text=True, env=env)
        receiver.close()
        try:
            with tempfile.TemporaryFile(mode="w+t") as log:
                encoder = subprocess.Popen([tool, "-", "120", str(seconds), "40", "0"], stdout=sender,
                                           stderr=log, env=env)
                start = time.monotonic()
                try:
                    while encoder.poll() is None:
                        try:
                            encoder.wait(timeout=1)
                        except subprocess.TimeoutExpired:
                            elapsed = time.monotonic()-start
                            if elapsed > seconds*2+10:
                                raise TimeoutError("encoder timeout")
                            if not scene:
                                continue
                            rows = subprocess.check_output(
                                ["ps", "-p", f"{encoder.pid},{viewer.pid}", "-o", "pid=,rss=,%cpu="],
                                text=True)
                            for row in rows.splitlines():
                                pid, rss, cpu = row.split()
                                samples.append(dict(seconds=round(elapsed, 2), rssKiB=int(rss),
                                                    cpu=float(cpu), role="encoder" if int(pid)==encoder.pid else "viewer"))
                finally:
                    if encoder.poll() is None:
                        encoder.kill()
                        encoder.wait()
                log.seek(0)
                diagnostics = log.read()
            # Closing with unread feedback can reset the socket and discard
            # the final access unit. Deliver FIN before releasing the reader.
            sender.shutdown(socket.SHUT_WR)
            output, _ = viewer.communicate(timeout=8)
            if encoder.returncode or viewer.returncode:
                raise RuntimeError(diagnostics + output)
        finally:
            if viewer.poll() is None:
                viewer.kill()
                viewer.wait()
    report = {"lossPercent": loss}
    tiers = []
    for line in (diagnostics + output).splitlines():
        if line.startswith("{"):
            fields = json.loads(line)
            if "tier" in fields:
                tiers.append(fields["tier"])
            report.update(fields)
    if scene:
        static = scene == "static"
        checks = dict(screen=report["builtin"] and report["visible"] and not report["lowPower"]
                      and report["maxHz"] >= 120, dimensions=(report["width"],report["height"]) == (1920,1080),
                      decoded=report["sourceVerified"] and not report["rejectedPictures"] and
                      not report["idrRequests"] and report["received"]+report["refreshes"] == report["frames"],
                      duration=seconds >= 60 and report["elapsed"] >= seconds-.1,
                      resources=all(any(s["role"] == role for s in samples) for role in ("encoder","viewer")))
        if static:
            checks.update(idle=report["frames"] == 2 and report["refreshes"] == report["shown"] == 1)
        else:
            checks.update(fps=report["fps"] >= 119.5 and report["seconds"] >= seconds-1.5,
                          cadence=report["longIntervalRatio"] < .01 and report.get("lossRatio",1) < .01,
                          source=report["frames"]/report["elapsed"] >= 119.5 and not tiers)
        report.update(scene=scene, samples=samples, unmet=[k for k,v in checks.items() if not v],
                      wireMbps=report["bytes"]*8/report["elapsed"]/1e6)
        return report
    if limit is not None:
        print(json.dumps(report), flush=True)
        if (tiers != {0: [], 60: [60], 30: [60, 30]}[limit] or
                report["finalFPS"] != (limit or 120) or report["targetFPS"] != report["finalFPS"] or
                report["reports"] < 2 or
                report["received"] != report["frames"] or not report["sourceVerified"] or
                report["rejectedPictures"] or report["idrRequests"] or
                (limit and not report["reductions"]) or abs(report["fps"]-(limit or 120)) > 3):
            raise RuntimeError("unexpected adaptation")
        return
    times = sorted(report["recoveryMS"])
    print(json.dumps(report), flush=True)
    if (not times or min(times) < 0 or report["pendingRecoveries"] or
            report["rejectedPictures"] != int(bool(corrupt)) or
            report["idrRequests"] != report["forced"] or report["forced"] != len(times) or
            report["received"] != seconds*120 or report["dropped"] != seconds*120*loss//100 or
            not report["sourceVerified"] or not report["visible"]):
        raise RuntimeError("incomplete recovery")
    print(f"loss={loss}% recoveries={len(times)} p95={times[math.ceil(.95*len(times))-1]:.2f} "
          f"max={max(times):.2f} ms", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--seconds", type=int, default=5)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--adaptive", action="store_true")
    scenes = ("drag","scroll","motion","static")
    mode.add_argument("--scene", choices=(*scenes,"all"))
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    if args.rounds < 1 or (not args.scene and (args.rounds != 1 or args.json)):
        parser.error("rounds and json require a scene")
    if not 5 <= args.seconds <= 3600 or args.seconds % 5:
        parser.error("use a multiple of five seconds between 5 and 3600")
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as temp:
        tool = Path(temp)/"encode"
        subprocess.run(["clang", "-O2", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
                        "-mmacosx-version-min=13.0", "-framework", "VideoToolbox",
                        "-framework", "CoreVideo", "-framework", "CoreMedia", "-framework",
                        "Foundation", root/"macos/Tests/AgentVideoEncoder/main.m", "-o", tool],
                       check=True)
        if args.scene:
            reports = []
            for scene in scenes if args.scene == "all" else (args.scene,):
                for iteration in range(1,args.rounds+1):
                    report = run(tool,args.app,args.seconds,0,0,scene)
                    report["round"] = iteration
                    reports.append(report)
                    print(json.dumps({k:v for k,v in report.items() if k != "samples"}),flush=True)
                    if args.json:
                        args.json.parent.mkdir(parents=True,exist_ok=True)
                        args.json.write_text(json.dumps(reports,indent=2)+"\n",encoding="utf-8")
        elif args.adaptive:
            for limit in (0, 60, 30):
                run(tool, args.app, args.seconds, 0, limit)
        else:
            for loss in (0, 1, 3, 5):
                run(tool, args.app, args.seconds, loss)


if __name__ == "__main__":
    main()
