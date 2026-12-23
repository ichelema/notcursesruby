# Records the GIF of this example, from the root of the repository:
#   vhs examples/selector/selector.tape
Output examples/selector/selector.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 420
Set Padding 10
Set Framerate 20

Hide
Type "clear; ruby -Ilib examples/selector/app.rb"
Enter
Sleep 2s
Show
Sleep 500ms
Down@300ms 4
Sleep 400ms
Down@300ms 4
Sleep 700ms
Enter
Sleep 2s
