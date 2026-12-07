# awesome keeps a terminal ready in the background so Mod4+Return / Mod4+E open instantly;
# when it's shown, awesome sends SIGUSR1 so the prompt is redrawn (fresh time, git state)
function __kono_repaint --on-signal SIGUSR1
    commandline -f repaint
end
