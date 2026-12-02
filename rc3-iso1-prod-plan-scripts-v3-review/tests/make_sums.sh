#!/bin/bash
# usage: make_sums.sh <bundle dir>   -> writes SHA256SUMS for every file except itself
set -euo pipefail; cd "$1"; rm -f SHA256SUMS; sha256sum $(ls | LC_ALL=C sort) > SHA256SUMS; sha256sum SHA256SUMS | cut -d' ' -f1
