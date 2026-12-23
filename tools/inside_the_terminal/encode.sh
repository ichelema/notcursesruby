#!/usr/bin/env bash
# Encodes the lossless master of render.py as VP9, in two passes: encode.sh MASTER.mkv OUT.webm [BITRATE]
set -euo pipefail
log="$(mktemp -d)"
trap 'rm -rf "$log"' EXIT
options=(-an -vf "scale=out_color_matrix=bt601:out_range=tv,format=yuv420p" -c:v libvpx-vp9 -b:v "${3:-1260k}"
  -colorspace smpte170m -color_primaries bt709 -color_trc iec61966-2-1 -color_range tv
  -g 240 -row-mt 1 -tile-columns 1 -threads 16 -lag-in-frames 25 -auto-alt-ref 1 -passlogfile "$log/vp9")
ffmpeg -y -loglevel error -i "$1" "${options[@]}" -deadline good -cpu-used 4 -pass 1 -f null /dev/null
ffmpeg -y -loglevel error -i "$1" "${options[@]}" -deadline good -cpu-used 1 -pass 2 "$2"
stat -c '%n: %s bytes' "$2"
