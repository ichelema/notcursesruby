# Records the GIF of this example, from the root of the repository:
#   vhs examples/monitor/monitor.tape
#
# unshare hides the processes of the computer. The list has only a worker and a
# builder, whose CPU and memory go up and down every 22 seconds: at most two
# cores and 2.2 GB. The dialog stops the builder at the top of a wave.
Output examples/monitor/monitor.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 760
Set Padding 10
Set Framerate 20

Hide
Type "unshare --user --map-root-user --pid --fork --mount-proc bash --norc"
Enter
Sleep 500ms
Type@1ms "work() { printf worker > /proc/$BASHPID/comm; while :; do for ((n = RANDOM * 3; n > 0; n--)); do :; done; sleep 0.3; done; }"
Enter
Type@1ms `build() { exec ruby -W0 -e '`
Enter
Type@1ms `File.write("/proc/self/comm", "builder")`
Enter
Type@1ms `def wave(start) = (1 - Math.cos((Time.now.to_f - start) * 0.285)) / 2`
Enter
Type@1ms `start = Time.now.to_f`
Enter
Type@1ms `2.times { Ractor.new(start) { |from| loop { busy = 0.2 * wave(from); stop = Time.now + busy; 1 while Time.now < stop; sleep 0.21 - busy } } }`
Enter
Type@1ms `blocks = []`
Enter
Type@1ms `loop { size = 44 * wave(start); blocks << "x" * 50_000_000 while blocks.size < size; blocks.pop while blocks.size > size; GC.start; sleep 0.3 }`
Enter
Type@1ms `'; }`
Enter
Type@1ms "work & build & clear; ruby -Ilib examples/monitor/app.rb"
Enter
Sleep 45s
Show
Sleep 5s
Type "m"
Sleep 2s
Enter
Sleep 1500ms
Tab
Sleep 700ms
Enter
Sleep 7s
Type "c"
Sleep 2s
