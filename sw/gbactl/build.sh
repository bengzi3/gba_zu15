#!/bin/bash
source "$(dirname "$0")/../../linux/env.sh"
${CROSS_COMPILE}gcc -O2 -static -Wall -o $GB/out/gbactl $REPO/sw/gbactl/gbactl.c && ls -la $GB/out/gbactl
