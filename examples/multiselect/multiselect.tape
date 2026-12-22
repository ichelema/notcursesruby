# Records the GIF of this example, from the root of the repository:
#   vhs examples/multiselect/multiselect.tape
Output examples/multiselect/multiselect.gif

Set Shell "bash"
Set FontFamily "FiraCode Nerd Font Mono"
Set FontSize 18
Set Width 1000
Set Height 420
Set Padding 10
Set Framerate 20

Hide
Type "clear; ruby -Ilib examples/multiselect/app.rb"
Enter
Sleep 2s
Show
Sleep 500ms
Down@300ms 2
Space
Sleep 400ms
Down@300ms 2
Space
Sleep 400ms
Down@300ms 3
Sleep 700ms
Enter
Sleep 2s
