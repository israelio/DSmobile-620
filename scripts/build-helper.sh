#!/bin/sh
# Builds the x86_64 TWAIN helper (the Brother driver is Intel-only; runs under Rosetta).
set -e
cd "$(dirname "$0")/.."
mkdir -p build
clang -arch x86_64 -O2 -Wall -Wno-deprecated-declarations -fobjc-arc \
  -framework Foundation -framework CoreServices \
  helper/ds620-twain-helper.m -o build/ds620-twain-helper
echo "Built build/ds620-twain-helper"
