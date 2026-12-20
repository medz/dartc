#!/usr/bin/env bash
set -euxo pipefail
build/clock build/dartc-build --checkout="$PWD" --with="$PWD/build/dartc" build/current | tee build/results/current.txt
file build/current
wc -c build/current
shasum -a 256 build/current build/dartc
python3 -u build/self.py
