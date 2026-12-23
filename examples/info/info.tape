# Records the GIF of this example, from the root of the repository:
#   vhs examples/info/info.tape
Output examples/info/info.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1040
Set Height 740
Set Padding 10
Set Framerate 20

Type@20ms "ruby -Ilib examples/info/app.rb"
Sleep 300ms
Enter
Sleep 4s
