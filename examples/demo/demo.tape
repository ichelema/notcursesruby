# Records the GIF of this example, from the root of the repository:
#   vhs examples/demo/demo.tape
Output examples/demo/demo.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 620
Set Padding 10
Set Framerate 20

Hide
Type "clear; ruby -Ilib examples/demo/app.rb"
Enter
Sleep 2s
Show
Sleep 500ms
Type@150ms "Ada"
Sleep 300ms
Tab
Sleep 300ms
Enter
Sleep 700ms
Tab@200ms 2
Sleep 300ms
Enter
Sleep 3s
Tab
Down@200ms 3
Enter
Sleep 1s
Ctrl+X
Sleep 2s
