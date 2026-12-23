# Records the GIF of this example, from the root of the repository:
#   vhs examples/test_fps/test_fps.tape
Output examples/test_fps/test_fps.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 620
Set Padding 10
Set Framerate 10

Hide
Type "clear; ruby -Ilib examples/test_fps/app.rb"
Enter
Sleep 2s
Show
Sleep 2s
Type "2"
Sleep 2s
Type "3"
Sleep 2s
