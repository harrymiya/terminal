#!/bin/sh
set -eu

job_dir="$1"
shift
rm -f "$job_dir/status.json"
nohup "$@" > "$job_dir/worker.log" 2>&1 < /dev/null &
