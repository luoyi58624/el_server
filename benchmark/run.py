"""Build loopback fixtures and compare with the same oha binary. See README.md."""
import argparse
import csv
import http.client
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess as sp
import tempfile
import time

import psutil

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "benchmark"
EXE = ".exe" if os.name == "nt" else ""
DATA = '{"id":42,"name":"el","active":true}'
HELLO = [
    ("el", 1), ("el", 4), ("el", 8), ("raw", 1), ("fixed", 1), ("no-timer", 1),
    ("express", 1), ("bun", 1), ("static", 1), ("java", 1), ("java", 8)
]


def build(tmp, suite):
    sp.run([shutil.which("dart"), "compile", "exe", HERE / "server.dart", "-o", tmp / ("server" + EXE)], check=True)
    if suite != "el":
        shutil.copy(HERE / "express.cjs", tmp)
        sp.run([shutil.which("npm"), "install", "--prefix", tmp, "--ignore-scripts", "--no-save", "--no-package-lock",
                "--no-fund", "--no-audit", "express@5.3.0"], cwd=tmp, check=True)
    if suite in ("hello", "all"):
        sp.run(["javac", "-d", tmp, HERE / "Hello.java"], check=True)


def command(tmp, kind, workers, routes):
    if kind == "express":
        return ["node", tmp / "express.cjs", str(routes)]
    if kind in ("bun", "static"):
        return ["bun", HERE / "bun.js", kind]
    if kind == "java":
        # The Windows javapath redirector may launch a separate JVM. Measure the JVM itself.
        settings = sp.check_output(["java", "-XshowSettings:properties", "-version"], stderr=sp.STDOUT)
        home = re.search(rb"java.home = (.+)", settings).group(1).strip().decode()
        return [Path(home) / "bin" / ("java" + EXE), "-cp", tmp, "Hello", str(workers)]
    return [tmp / ("server" + EXE), kind, str(routes), str(workers)]


def measure(proc, port, path, expected, count, concurrency):
    cmd = ["oha", f"http://127.0.0.1:{port}{path}", "-n", str(count), "-c", str(concurrency),
           "--no-tui", "--output-format", "json"]
    if path == "/echo":
        cmd.extend(["-m", "POST", "-H", "Content-Type: application/json", "-d", DATA])
    before = proc.cpu_times()
    start = time.monotonic()
    result = sp.check_output(cmd, timeout=90)
    elapsed = time.monotonic() - start
    after = proc.cpu_times()
    stats = json.loads(result)
    summary = stats["summary"]
    if (stats["statusCodeDistribution"] != {"200": count} or stats["errorDistribution"]
            or summary["totalData"] != len(expected.encode()) * count):
        raise RuntimeError((stats["statusCodeDistribution"], stats["errorDistribution"], summary))
    latency = stats["latencyPercentiles"]
    cores = (after.user + after.system - before.user - before.system) / elapsed
    return dict(rps=round(summary["requestsPerSec"]), p50_ms=round(latency["p50"]*1000, 3),
                p99_ms=round(latency["p99"]*1000, 3), cpu_cores=round(cores, 2),
                rss_mib=round(proc.memory_info().rss / 1048576, 1))


def cases(suite):
    if suite in ("hello", "all"):
        for kind, workers in HELLO:
            yield kind, workers, 0, [("/text", "hello")]
    if suite != "hello":
        for kind in (["el"] if suite == "el" else ["el", "express"]):
            paths = [("/json", DATA), ("/echo", DATA), ("/users/42", "42"), ("/mw", "hello")]
            if suite != "all":
                paths.insert(0, ("/text", "hello"))
            yield kind, 1, 0, paths
            for count in (100, 1000, 10000):
                yield kind, 1, count, [(f"/items/{count}", str(count))]


def run(tmp, suite, out, rounds, count, concurrency, warm):
    writer = None
    for kind, workers, routes, paths in cases(suite):
        args = command(tmp, kind, workers, routes)
        server = sp.Popen(args, stdout=sp.PIPE, env=dict(os.environ, NODE_ENV="production"))
        try:
            port = int(server.stdout.readline())
            proc = psutil.Process(server.pid)
            for path, expected in paths:
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
                if path == "/echo":
                    conn.request("POST", path, body=DATA, headers={"Content-Type":"application/json"})
                else:
                    conn.request("GET", path)
                response = conn.getresponse()
                if response.status != 200 or response.read() != expected.encode():
                    raise ValueError(f"Incorrect response: {kind} {path}")
                conn.close()
                measure(proc, port, path, expected, warm, concurrency)
                rows = []
                for i in range(rounds):
                    row = dict(server=kind, workers=workers, routes=routes, path=path, round=i+1,
                               requests=count, connections=concurrency, warmup=warm)
                    row.update(measure(proc, port, path, expected, count, concurrency))
                    if writer is None:
                        writer = csv.DictWriter(out, fieldnames=list(row))
                        writer.writeheader()
                    writer.writerow(row)
                    out.flush()
                    rows.append(row)
                med = {key: statistics.median(r[key] for r in rows)
                       for key in ("rps", "p50_ms", "p99_ms", "cpu_cores", "rss_mib")}
                print(kind, workers, path, med, flush=True)
        finally:
            server.kill()
            server.wait()
            server.stdout.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("suite", choices=["all", "hello", "routes", "el"])
    parser.add_argument("--requests", type=int)
    parser.add_argument("--connections", type=int, default=50)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--warmup", type=int)
    parser.add_argument("--out", type=Path)
    options = parser.parse_args()
    if options.requests is None:
        options.requests = 50000 if options.suite == "hello" else 5000
    if options.warmup is None:
        options.warmup = 10000 if options.suite == "hello" else 1000
    if min(options.requests, options.connections, options.rounds, options.warmup) <= 0:
        parser.error("Counts must be positive")
    os.chdir(ROOT)
    os.environ["NO_COLOR"] = "true"
    (ROOT / ".temp").mkdir(exist_ok=True)
    output = options.out or ROOT / ".temp" / (options.suite + ".csv")
    with tempfile.TemporaryDirectory(dir=ROOT / ".temp") as work:
        build(Path(work), options.suite)
        with output.open("w", newline="") as f:
            run(Path(work), options.suite, f, options.rounds, options.requests,
                options.connections, options.warmup)
