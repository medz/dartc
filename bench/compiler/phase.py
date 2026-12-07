"""Sample resident memory between the compiler's ready and result messages."""

import ctypes
import json
import select
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]


def quantity(value, units, digits=3):
    for scale, suffix in reversed(units):
        if abs(value) >= scale or scale == units[0][0]:
            return f"{value / scale:.{digits}g} {suffix}"


class Usage(ctypes.Structure):
    # Darwin's rusage_info_v0 in sys/resource.h. Memory fields are bytes.
    _fields_ = [("uuid", ctypes.c_ubyte * 16)] + [
        (name, ctypes.c_uint64) for name in (
            "user_time", "system_time", "idle_wakeups", "interrupt_wakeups",
            "pageins", "wired_size", "resident_size", "phys_footprint",
            "start_abstime", "exit_abstime",
        )
    ]


def sample_phase(command):
    read_usage = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True).proc_pid_rusage
    with subprocess.Popen(command, cwd=REPO, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True) as child:
        if child.stdout.readline().strip() != "ready":
            raise RuntimeError("The compiler did not finish resolving the ASTs")
        usage = Usage()
        peak = samples = 0
        child.stdin.write("run\n")
        child.stdin.flush()
        while True:
            if read_usage(child.pid, 0, ctypes.byref(usage)) != 0:
                raise OSError(ctypes.get_errno(), "proc_pid_rusage")
            peak = max(peak, usage.resident_size)
            samples += 1
            if select.select([child.stdout], [], [], 0.00025)[0]:
                break
        row = json.loads(child.stdout.readline())
        child.stdin.write("done\n")
        child.stdin.flush()
        if child.wait() != 0:
            raise RuntimeError("Native code generation failed")
    # A new OS high-water mark was necessarily reached inside this interval.
    exact = row["endPeak"] > row["previousPeak"]
    row.update(samples=samples, exactPeak=exact,
               peakRss=row["endPeak"] if exact else max(peak, row["startRss"], row["endRss"]))
    return row
