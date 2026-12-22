# Records the GIF of this example, from the root of the repository:
#   vhs examples/direct/direct.tape
Output examples/direct/direct.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 700
Set Padding 10
Set Framerate 20

Type@20ms "ruby -Ilib examples/direct/app.rb examples/markdown/images/gradient.png"
Sleep 300ms
Enter
Sleep 4s
Space
Sleep 2s
