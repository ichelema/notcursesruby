# Records the GIF of this example, from the root of the repository:
#   vhs examples/tree/tree.tape
Output examples/tree/tree.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 620
Set Padding 10
Set Framerate 20

Hide
Type "clear; ruby -Ilib examples/tree/app.rb"
Enter
Sleep 2s
Show
Sleep 500ms
Down@120ms 30
Sleep 500ms
Up@120ms 10
Sleep 1500ms
