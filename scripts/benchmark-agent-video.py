"""Exercise the Go video encoder and Harbor's Metal viewer over local TCP."""
import argparse
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

SCENES = ("drag", "scroll", "static", "motion")


def run(agent, args, scene):
    env = {**os.environ, "HARBOR_VIDEO_TARGET_FPS": str(args.fps), "HARBOR_VIDEO_JSON": "1"}
    with socket.create_server(("127.0.0.1", 0)) as listener:
        sender = socket.create_connection(listener.getsockname())
        receiver, peer = listener.accept()
        if peer != sender.getsockname():
            raise RuntimeError("unexpected loopback peer")
    with sender, receiver:
        sender.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        viewer = subprocess.Popen([args.app/"Contents/MacOS/Harbor", "agent-video",
                                   "--verify-pattern"], stdin=receiver, stdout=subprocess.PIPE,
                                  text=True, env=env)
        receiver.close()
        try:
            result = subprocess.run([agent, "-source", "pattern", "-fps", str(args.fps),
                                     "-seconds", str(args.seconds), "-version", str(args.version),
                                     "-height", str(args.height or 0), "-resize-at", str(args.resize_at),
                                     "-scene", scene], stdout=sender, check=True,
                                     stderr=subprocess.PIPE, text=True, env=env, timeout=args.seconds*3+15)
            sender.close()
            output, _ = viewer.communicate(timeout=8)
            print(result.stderr + output, file=sys.stderr, end="")
            if viewer.returncode:
                raise RuntimeError("viewer failed")
        except subprocess.CalledProcessError as error:
            print(error.stderr, file=sys.stderr)
            raise
        finally:
            if viewer.poll() is None:
                viewer.kill()
                viewer.wait()
    report = {"scene":scene, "version":args.version, "requestedSeconds":args.seconds}
    for line in (result.stderr + output).splitlines():
        if line.startswith("{"):
            report.update(json.loads(line))
    report["bytesPerSecond"] = report["bytes"] / report["elapsed"]
    expected = 1 if scene == "static" else args.seconds*args.fps
    if report["sent"] != expected or report["received"] != expected or not report["sourceVerified"]:
        raise RuntimeError("incomplete source sequence")
    if not 0 <= report["shown"] <= expected:
        raise RuntimeError("inconsistent presented frame count")
    report["unpresentedFrames"] = expected - report["shown"]
    report["wholeRunLossRatio"] = report["unpresentedFrames"] / expected
    if scene == "static" and (report["shown"] != 1 or not report["visible"]):
        raise RuntimeError("static frame was not visibly presented")
    if scene in ("drag","scroll") and not args.resize_at:
        checks = {
            "display": report["builtin"] and not report["lowPower"] and report["maxHz"] >= 120 and report["visible"],
            "dimensions": report["width"] == 1920 and report["height"] == 1080,
            "duration": args.seconds >= 60 and report["seconds"] >= args.seconds - 1.5,
            "source": args.fps == 120 and (expected-1)/report["elapsed"] >= 119.5,
            "fps": report["fps"] >= 119.5,
            "intervals": report["longIntervalRatio"] < .01,
            "loss": report.get("lossRatio",1) < .01,
            "wholeRunLoss": report["wholeRunLossRatio"] < .01,
        }
        report["unmet"] = [name for name, passed in checks.items() if not passed]
        report["localUpdatePassed"] = not report["unmet"]
    return report


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--fps", type=int, default=120)
    parser.add_argument("--seconds", type=int, default=9)
    parser.add_argument("--version", type=int, choices=(1, 2), default=1)
    parser.add_argument("--height", type=int, choices=(720, 1080))
    parser.add_argument("--resize-at", type=int, default=0)
    parser.add_argument("--scene", choices=(*SCENES, "all"), default="drag")
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--require-pass", action="store_true",
                        help="require three 60-second 1080p120 rounds per selected local update scene")
    parser.add_argument("--json", type=Path, help="write per-run metrics after each completed round")
    args = parser.parse_args()
    if args.require_pass and (args.scene not in ("drag","scroll","all") or args.resize_at
                              or (args.version,args.height,args.fps,args.seconds,args.rounds) != (2,1080,120,60,3)):
        parser.error("--require-pass needs --version 2 --height 1080 --fps 120 --seconds 60 "
                     "--rounds 3 and drag, scroll or all without resizing")
    if args.rounds < 1 or args.seconds < 1 or not 1 <= args.fps <= 240:
        parser.error("invalid timing")
    if args.version == 1 and (args.scene != "drag" or args.resize_at or args.height):
        parser.error("use --version 2 for dimensions or alternate scenes")
    if args.scene in ("static", "all") and args.resize_at:
        parser.error("static scenes cannot resize")
    reports = []
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as directory:
        agent = Path(directory) / "agent"
        subprocess.run(["go", "build", "-o", agent, "."], cwd=root/"windows/agent", check=True)
        for scene in SCENES if args.scene == "all" else (args.scene,):
            for iteration in range(1,args.rounds+1):
                report = run(agent,args,scene)
                report["round"] = iteration
                reports.append(report)
                print(json.dumps(report,sort_keys=True),flush=True)
                if args.json:
                    args.json.write_text(json.dumps(reports,indent=2)+"\n",encoding="utf-8")
    if args.require_pass:
        failures = [f"{r['scene']} round {r['round']}: {', '.join(r['unmet'])}"
                    for r in reports if r["scene"] in ("drag","scroll") and not r["localUpdatePassed"]]
        if failures:
            sys.exit("\n".join(failures))


if __name__ == "__main__":
    main()
