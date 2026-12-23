# Records the GIF of this example, from the root of the repository:
#   vhs examples/tabbed/tabbed.tape
Output examples/tabbed/tabbed.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 420
Set Padding 10
Set Framerate 20

Hide
Type "clear; ruby -Ilib examples/tabbed/app.rb"
Enter
Sleep 2s
Show
Sleep 500ms
Right@400ms 2
Sleep 400ms
Type@600ms "aa"
Sleep 400ms
Type@400ms "..."
Sleep 400ms
Left@400ms 2
Type@600ms "r"
Sleep 1500ms
