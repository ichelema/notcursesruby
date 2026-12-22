# Records the GIF of this example, from the root of the repository:
#   vhs examples/cli/cli.tape
Output examples/cli/cli.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 420
Set Padding 10
Set Framerate 20

Type@20ms "ruby -Ilib examples/cli/app.rb"
Sleep 300ms
Enter
Sleep 2s
Down
Sleep 500ms
Up
Sleep 500ms
Enter
Sleep 5s
