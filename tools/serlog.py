"""Log a serial port to a file; optionally send lines from a command file.

usage: python serlog.py COM6 log.txt [cmdfile]
Lines appended to cmdfile (one command per line) are written to the port,
so other tools can drive the board console while this logger runs.
"""
import os
import sys
import time

import serial

port, logf = sys.argv[1], sys.argv[2]
cmdf = sys.argv[3] if len(sys.argv) > 3 else None
s = serial.Serial(port, 115200, timeout=0.1)
pos = os.path.getsize(cmdf) if cmdf and os.path.exists(cmdf) else 0
with open(logf, "ab", buffering=0) as f:
    while True:
        d = s.read(4096)
        if d:
            f.write(d)
        if cmdf and os.path.exists(cmdf):
            sz = os.path.getsize(cmdf)
            if sz > pos:
                with open(cmdf, "rb") as c:
                    c.seek(pos)
                    data = c.read()
                pos = sz
                for line in data.splitlines():
                    s.write(line + b"\n")
                    time.sleep(0.05)
