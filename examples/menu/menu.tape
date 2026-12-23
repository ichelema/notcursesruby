# Records the GIF of this example, from the root of the repository:
#   vhs examples/menu/menu.tape
Output examples/menu/menu.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 420
Set Padding 10
Set Framerate 20

Hide
Type "clear; ruby -Ilib examples/menu/app.rb"
Enter
Sleep 2s
Show
Sleep 500ms
Down
Sleep 700ms
Down@400ms 2
Sleep 400ms
Right
Sleep 700ms
Down@400ms 2
Sleep 400ms
Enter
Sleep 2s
