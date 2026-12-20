#!/bin/bash
# Fetch GNU Unifont (BMP) and pack it as unifont.bin: 65536 x (1 width byte + 32 bitmap bytes)
set -e
source "$(dirname "$0")/../../linux/env.sh"
mkdir -p $GB/font && cd $GB/font
[ -f unifont.hex ] || curl -sL https://unifoundry.com/pub/unifont/unifont-15.1.05/font-builds/unifont-15.1.05.hex.gz | gunzip > unifont.hex
python3 - <<'PY'
import os
out = bytearray(65536 * 33)
n = 0
for line in open(os.path.expanduser('~/gba_build/font/unifont.hex')):
    cp, bits = line.strip().split(':')
    cp = int(cp, 16)
    if cp > 0xFFFF: continue
    b = bytes.fromhex(bits)
    o = cp * 33
    if len(b) == 16:   out[o] = 8;  out[o+1:o+17] = b
    elif len(b) == 32: out[o] = 16; out[o+1:o+33] = b
    n += 1
open(os.path.expanduser('~/gba_build/out/unifont.bin'), 'wb').write(out)
print('glyphs', n)
PY
ls -la $GB/out/unifont.bin
