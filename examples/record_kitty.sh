#!/usr/bin/env bash
# Records the GIF of an example that needs pixel graphics, which vhs does not
# have: runs it in Kitty on a virtual display. From the root of the repository:
#
#   examples/record_kitty.sh gradient
#   examples/record_kitty.sh video 6 24     # frames per second and colors, 15 and 256 by default
#   examples/record_kitty.sh the_big_swallow 25 64 finale     # another take: finale.keys and finale.gif
#
# The keys to press are in examples/NAME/NAME.keys, one command per line:
#   size WIDTH HEIGHT      of the window in pixels, 1000 620 by default
#   crop HEIGHT Y          keeps only HEIGHT pixels of the window, from the row Y; all of it by default
#   background COLOR       of the window, #171717 by default
#   start SECONDS          to wait before the recording, 4 by default
#   once                   the GIF stops on its last frame, without a loop
#   sleep SECONDS
#   key NAME [TIMES] [SECONDS BETWEEN KEYS]
#
# It needs kitty, xvfb-run and ffmpeg.
set -euo pipefail

name="${1:?usage: examples/record_kitty.sh NAME [FRAMES PER SECOND] [COLORS] [TAKE]}"
dir="examples/$name"
take="$dir/${4:-$name}"
read -r width height < <(sed -n 's/^size //p' "$take.keys"; echo 1000 620)
read -r crop_height crop_y < <(sed -n 's/^crop //p' "$take.keys"; echo "$height 0")
read -r background < <(sed -n 's/^background //p' "$take.keys"; echo '#171717')
fps="${2:-15}"
colors="${3:-256}"
loop=0
! grep -qx once "$take.keys" || loop=-1
dither=bayer:bayer_scale=4
[[ "$colors" == 256 ]] || dither=none

if [[ -z "${RECORD_KITTY_DISPLAY:-}" ]]; then
  export RECORD_KITTY_DISPLAY=1
  exec xvfb-run -a -s "-screen 0 ${width}x${height}x24" "$0" "$@"
fi

tmp=$(mktemp -d)
socket="unix:@record-kitty-$$"
kitty=""
trap '[[ -z "$kitty" ]] || kill "$kitty" 2>/dev/null || true; rm -rf "$tmp"' EXIT

kitty --config NONE --listen-on "$socket" -o allow_remote_control=yes -o update_check_interval=0 \
  -o remember_window_size=no -o initial_window_width=$width -o initial_window_height=$height \
  -o font_family='FiraCode Nerd Font Mono' -o font_size=13 -o window_padding_width=7 -o background="$background" \
  ruby -Ilib "$dir/app.rb" >"$tmp/kitty.log" 2>&1 &
kitty=$!
sleep "$(sed -n 's/^start //p' "$take.keys" | grep . || echo 4)" # the start of Kitty and of the example

ffmpeg -loglevel error -f x11grab -draw_mouse 0 -framerate $fps -video_size ${width}x${height} -i "$DISPLAY" \
  -c:v libx264rgb -preset ultrafast -qp 0 "$tmp/video.mkv" </dev/null &
video=$!
while read -r command arg times pause; do
  case "$command" in
    sleep) sleep "$arg" ;;
    key)
      for ((i = 0; i < ${times:-1}; i++)); do
        kitty @ --to "$socket" send-key "$arg" </dev/null
        sleep "${pause:-0.1}"
      done
      ;;
  esac
done <"$take.keys"
kill -INT "$video"
wait "$video" || true

# one palette per frame, for the gradients; without the repeated frames, so the last one needs its own pause
ffmpeg -y -loglevel error -i "$tmp/video.mkv" -fps_mode vfr \
  -vf "crop=$width:$crop_height:0:$crop_y,mpdecimate=hi=1:lo=1:frac=0,split[a][b];[a]palettegen=stats_mode=single:max_colors=$colors[p];[b][p]paletteuse=new=1:dither=$dither" -loop $loop -final_delay 200 "$take.gif"
echo "$take.gif"
