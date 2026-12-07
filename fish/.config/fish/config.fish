# ~/.config/fish/config.fish

# ── Aliases ─────────────────────────────────────────────────────
function enter
    if test -d "$argv"
        cd "$argv"
        echo (fish)" entered 📂 '$argv'"
    else
        echo (fish)" '$argv' is not a dir 🚨."
        return 1
    end
end
alias vars='set'
alias into='enter'
alias in='into'
alias exit='..'
alias ..='cd ..; and echo (fish)" went back ⮝ to $PWD"'
alias ...='cd ../..; and echo (fish)" went back ⮝⮝ to $PWD"'
alias ....='cd ../../..; and echo (fish)" went back ⮝⮝⮝ to$PWD"'
alias home='cd ~; and echo (fish)" went 🏠📂 $HOME"'
alias dl='cd ~/Downloads; and echo (fish)" went 📥📂 $PWD"'
alias docs='cd ~/Documents; and echo (fish)" went 📚📂 $PWD"'
alias doc='docs'
alias bin='cd ~/.local/bin; and echo (fish)" went ⚙️📂 $PWD"'
alias dev='cd /media/kono/HDD/dev; and echo (fish)" went 🚀📂 $PWD"'
alias hdd='cd /media/kono/HDD; and echo (fish)" went 💽📂 $PWD"'
alias usb='cd /media/kono/usb; and echo (fish)" went $PWD"'
alias goback='cd -; echo (fish)" teleported back 🛸 to 📁 $PWD"'
alias back='goback'
alias lf='loopfetch'
alias ff='fastfetch --config ~/.config/fastfetch/minimal.jsonc'
alias ffv='fastfetch --config ~/.config/fastfetch/config.jsonc'
alias ffa='fastfetch --config ~/.config/fastfetch/arch.jsonc'
alias ffk='fastfetch --config ~/.config/fastfetch/kat.jsonc'

alias lfetch='lf'
alias ffetch='ff'
alias clr='clear; echo (fish)" terminal cleaned 🧹."'
alias cl='clr'
alias new='clear'
alias fresh='refresh;new'
alias hex='hexyl'
function pingf
    set -l url $argv[1]
    echo (fish) "pinging $url 5 times..."

    set -l times
    set -l successful_pings 0
    for i in (seq 1 5)
        set -l ping_output (ping -c 1 $url)
        echo "$ping_output"

        set -l time_line (echo $ping_output | grep 'time=')
        if test -n "$time_line"
            set -l time_ms (echo $time_line | sed 's/.*time=\([0-9.]*\) ms.*/\1/')
            set times $times $time_ms
            set successful_pings (math "$successful_pings + 1")
        end
    end

    if test (count $times) -eq 0
        echo "could not parse ping times. ensure the url is valid."
        return 1
    end

    set -l total_time 0
    for time in $times
        set total_time (math "$total_time + $time")
    end

    set -l num_pings (count $times)
    set -l average_time (math "$total_time / $num_pings")
    set -l min_time (math (printf '%s\n' $times | sort -n | head -n 1))
    set -l max_time (math (printf '%s\n' $times | sort -n | tail -n 1))

    echo "min: $min_time ms"
    echo "max: $max_time ms"
    echo "avg: $average_time ms"
end

function cfg
    set base ~/.config
    set app (string lower -- $argv[1])
    set file ""
    set app_path "$base/$app"
    set method tx

    #known config files for specific apps
    set -l config_map fastfetch minimal.jsonc awesome rc.lua picom picom.conf btop btop.conf polybar config.ini loopfetch init.lua rofi config.rasi cava config fish config.fish kitty kitty.conf starship starship.toml nvim init.lua micro settings.json

    if test (count $argv) -eq 0
        cd $base
        echo (fish)" went to 📂 $PWD"
        return
    end

    # detect if GUI mode is requested
    if contains -- (string lower -- $argv[-1]) g gui
        set method txg
    end

    # lookup default file if known
    for i in (seq 1 2 (count $config_map))
        if test $config_map[$i] = $app
            set file $config_map[(math $i + 1)]
            break
        end
    end

    # If user passed a second arg (that isn't g/gui), treat as filename override
    if test (count $argv) -gt 1
        set maybe_file $argv[2]
        if not contains -- (string lower -- $maybe_file) g gui
            set file $maybe_file
        end
    end

    # special handling for starship
    if test $app = starship
        set target "$base/starship.toml"
    else
        set target "$app_path/$file"
    end

    if test -f $target
        $method $target
    else if test -d $app_path
        cd $app_path
        echo (fish)" went to 📝 $PWD"
    else
        echo (fish)" '$app_path' not found 🚨."
        return 1
    end
end

function clbin
    set trash_path ~/.local/share/Trash
    if test -d $trash_path
        set items (find $trash_path -mindepth 1)
        if test (count $items) -gt 0
            rm -rf $items
            echo (fish)" trash emptied from 🗑️$trash_path"
        else
            echo (fish)" trash is already clean 🧼."
        end
    else
        echo (fish)" trash dir not found 🚨."
    end
end

alias gs='git status'
alias ga='git add .'
alias gc='git clone'
alias gp='git push'
alias gl='git pull'
alias gd='git diff'
alias gco='git checkout'
alias gb='git branch'
alias gch='gh contribs -s gh_contrast'
alias gcom='git commit -m'
alias gcam='git commit -am'
alias crgo='cargo'
alias krgo='kargo'
alias cr='cargo run'
alias cb='cargo build'

function runx
    set bin $argv[1]
    if not type -q $bin
        echo (fish)" '$bin' not found 🚨 ."
        return 1
    end

    if not test -x (which $bin)
        echo (fish)" '$bin' exists but is not executable 🚨."
        return 1
    end

    echo (fish)" running ▶️ '$bin' with args: $argv[2..-1]"
    command $bin $argv[2..-1]
end

function mkexe
    chmod +x $argv
    echo (fish)" ✅ made executable: $argv"
end
alias mkx="mkexe"

function file
    set target $argv[1]

    if not test -e "$target"
        echo (fish)" '$target' does not exist 🚨."
        return 1
    end

    echo "📄 info for: $target"
    echo "──────────────────────────────"
    echo "type:     "(file --brief --mime-type "$target")
    echo "size:     "(du -sh "$target" ^/dev/null | cut -f1)
    echo "modified: "(stat --format '%y' "$target")
    echo "perms:    "(stat --format '%A' "$target")
    echo "owner:    "(stat --format '%U:%G' "$target")
    echo "path:     "(realpath "$target")
    echo "──────────────────────────────"

    if test -f "$target"
        file "$target"
        head -n 10 "$target" | bat --language=txt -p --style=plain --color=always
    else if test -d "$target"
        ls -lah "$target" | bat -p
    else
        echo (fish)" not a regular file or dir."
    end
end
alias fi='file'
alias contents='cat'
alias content='contents'
alias cont='contents'

function hunt
    set pattern $argv[1]
    set location $argv[2]
    if test -z "$pattern"
        echo (fish)" usage: hunt <pattern> [dir|'here']"
        return 1
    end
    switch "$location"
        case ''
            set target_dir ~
        case 'here'
            set target_dir (pwd)
        case '*'
            if test -d "$location"
                set target_dir "$location"
            else
                echo (fish)" invalid dir '$location' 🚨."
                return 1
            end
    end

    echo (fish)" hunting 🔍 for '$pattern' in $target_dir..."
    set results (find $target_dir -iname "*$pattern*" 2>/dev/null)

    if test (count $results) -eq 0
        echo (fish)" nothing found."
    else
        for item in $results
            if test -d $item
                echo "    📁 $item"
            else if test -f $item
                echo "    📄 $item"
            else if test -L $item
                echo "    🔗 $item"
            else
                echo "    ❓ $item"
            end
        end
    end
end


function fm
    set dir (pwd)
    set fm (xdg-mime query default inode/directory | sed 's/\.desktop$//' | tr -d '\n')

    if test -z "$fm"
        echo (fish)" could not detect default file manager 🚨."
        return 1
    end

    echo (fish)" opening $dir in 📂 $fm..."

    switch $fm
        case nemo thunar nautilus dolphin pcmanfm
            eval "$fm '$dir' >/dev/null 2>&1 &"
        case '*'
            xdg-open "$dir" >/dev/null 2>&1 &
    end
end

function txgui
    set file $argv[1]

    if test -z "$file"
        echo (fish)" no file provided 🚨."
        return 1
    end

    if not test -e "$file"
        echo  (fish)" file '$file' does not exist 🚨."
        return 1
    end

    set mimetype (xdg-mime query filetype "$file")
    set editor (xdg-mime query default $mimetype | sed 's/\.desktop$//' | tr -d '\n')

    if test -z "$editor"
        echo (fish)" could not detect default editor for $file 🚨."
        return 1
    end

    echo (fish)" opening $file in 📝 $editor..."
    xdg-open $file >/dev/null 2>&1 &
end

alias txg='txgui'
alias editg='txgui'

function tx
    set file $argv[1]
    set dir (dirname $file)
    set old_dir (pwd)
    echo "Opening $file in 📝 $EDITOR..."
    sleep 0.5
    cd $dir
    $EDITOR "$file"
    cd $old_dir
end
alias edit='tx'

function my-default-extension-mappings
    set editor (xdg-mime query default text/plain)

    if test -z "$editor"
        echo (fish)" Could not determine default GUI editor for files 🚨."
        return 1
    end

    echo (fish)" setting $editor as default for common config/text types..."

    set mimes \
    application/json \
    application/x-yaml \
    application/xml \
    application/toml \
    application/x-troff-man \
    text/plain \
    text/markdown \
    text/x-ini \
    text/x-c \
    text/x-c++ \
    text/x-java \
    text/x-csrc \
    text/x-c++src \
    text/x-h \
    text/x-python \
    text/x-lua \
    text/x-shellscript \
    text/x-makefile \
    text/x-pascal \
    text/x-rustsrc \
    text/x-go \
    text/x-scss \
    text/x-sql \
    text/x-asm \
    text/x-perl \
    text/x-php \
    text/x-ruby \
    text/x-tcl

    for mime in $mimes
        xdg-mime default $editor $mime
        echo "$mime → $editor"
    end
end

function mkd #make dir
    for d in $argv
        if mkdir -p "$d"
            echo (fish)" created 📁 dir '$d'"
        else
            echo (fish)" failed to create '$d' 🚨."
        end
    end
end
function mkde
   set target $argv[1]

    if mkdir -p -- "$target"
        if cd -- "$target"
            echo (fish)" created 📂 and entered '$target'"
        else
            echo (fish)" created 📂 '$target' but failed to enter it 🚨."
        end
    else
        echo (fish)" failed to create '$target' 🚨."
    end
end

function mkf #make file
    for f in $argv
        if touch "$f"
            echo (fish)" created 📄 file '$f'"
        else
            echo (fish)" failed to create 📄 '$f' 🚨."
        end
    end
end

function write
   set file $argv[1]
    set text (string join ' ' $argv[2..-1])

    if test -f $file
        echo $text >> $file
        echo (fish)" wrote ✍️ to '$file': $text"
    else
        echo (fish)" '$file' does not exist 🚨."
        return 1
    end
end

alias wr='write'

alias ls='exa -lah --icons'
alias lsr='exa -R -lah --icons'
function del #delete
    if rm -r $argv
        echo (fish)" trashed $argv 🗑️."
    else
        echo (fish)" failed to remove $argv  🚨."
    end
end

function delllll #delete rf
    if rm -rf $argv
        echo (fish)" obliterated $argv 💥!"
    else
        echo (fish)" failed to obliterate $argv 🚨."
    end
end

function delhere #delete dir
    set name (basename (pwd))
    ..
    if rm -r $name
        echo (fish)" trashed dir '$name' 🗑️."
    end
end

function delllllhere #delete dir rf
    set name (basename (pwd))
    ..
    if rm -rf $name
        echo (fish)" obliterated '$name' 💥!"
    end
end


alias whoami='echo "$USER" 🦀'
alias idme='id && hostnamectl hostname'
alias now='date "+%d-%m-%Y %H:%M:%S %Z"'
alias today='date "+%B %d, %A, %Y"'
alias epoch='date +%s'
alias tz='date +%Z'

alias update='sudo apt update && sudo apt upgrade -y'
alias install='sudo apt install'
alias get='install'
alias remove='sudo apt remove'
alias yuck='sudo apt autoremove && sudo apt clean'

function matrix
    set msg ""
    set config 0

    if test (count $argv) -ge 1
        # If the first arg looks like a number, treat it as config
        if string match -qr '^[0-9]+$' -- $argv[1]
            set config $argv[1]
        else
            set msg $argv[1]
        end
    end

    if test (count $argv) -ge 2
        set config $argv[2]
    end

    switch $config
        case 1
            neo -m $msg --charset=hex --color=green --shortpct=100 --speed=12 --async -d 1.5 --lingerms=1,1 --rippct=0 --maxdpc=1
        case 2
            neo -m $msg --charset=hex --color=green2 --shortpct=0 --shadingmode=1 --lingerms=5000,7000 --rippct=10 --maxdpc=1 -d 0.4 --async --glitchms=500,500 --bold=1 --speed=10 --glitchpct=5
        case 3
            neo -m $msg --charset=digits --color=green3 --chars=0x21,0x2F --bold=1 --speed=25 --async -d 0.15 --glitchpct=10
        case 4
            neo -m $msg --charset=greek --color=gold --colormode=256 --bold=2 --noglitch --speed=12 --async -d 0.42
        case 5
            neo -m $msg --charset=extended --color=cyan --colormode=256 --speed=18 --async -d 0.2 --glitchpct=30 --glitchms=200,600 --bold=2
        case 6
            neo -m $msg --charset=devanagari --color=orange --colormode=256 --speed=8 --async -d 0.6 --bold=1 --shortpct=30
        case 7
            neo -m $msg --charset=braille --color=red --bold=2 --noglitch --speed=10 --async -d 0.4 --shadingmode=1
        case 8
            neo -m $msg --chars=0x1F600,0x1F64F --colormode=256 --color=rainbow --speed=8 --async -d 0.5 --bold=1
        case 9
            neo -m $msg --charset=runic --color=blue --colormode=256 --speed=12 --async -d 0.35 --bold=2 --glitchpct=8
        case 10
            neo -m $msg --charset=katakana --color=red --colormode=256 --speed=20 --async -d 0.2 --bold=2 --glitchpct=25 --glitchms=150,400
        case 11
            neo -m $msg --charset=ascii --chars=0x21,0x7E --colormode=256 --color=rainbow --speed=22 --async -d 0.18 --glitchpct=40 --glitchms=100,250 --bold=2
        case 12
            neo -m $msg --charset=hex --color=yellow --speed=4 --async -d 1.2 --shadingmode=1 --glitchpct=2 --bold=1
        case 13
            neo -m $msg --charset=braille --chars=0x30,0x39 --color=green3 --colormode=256 --speed=7 --async -d 0.7 --bold=2 --shortpct=20
        case 14
            neo -m $msg --charset=cyrillic --color=red --colormode=256 --speed=16 --async -d 0.25 --bold=2 --glitchpct=15
        case 15
            neo -m $msg --charset=greek --color=cyan --colormode=256 --speed=9 --async -d 0.5 --bold=1 --shadingmode=1 --noglitch
        case 16
            neo -m $msg --charset=katakana --colormode=256 --color=rainbow --speed=25 --async -d 0.15 --glitchpct=60 --glitchms=80,200 --bold=1
        case '*'
            neo -m $msg --color=green
    end
end

alias pipes='pipes.sh -r0 -f60'
alias pipe='pipes'

function bonsai
    cbonsai -l -c -t 40 -L 50
end

function aqua

    asciiquarium
   
end

alias cow='cowsay -f "moo 🐄."'
alias fortunecow='fortune | cowsay'
alias fcow='fortunecow'
alias py='python3'

alias top='btop'
alias diagnostics='top'
alias diagnostic='top'
alias diag='top'
alias monitor='top'
alias grep='grep --color=auto'
alias cpu='lscpu | bat -p'
alias gpu='lshw -C display | bat -p'
alias pls='sudo'
alias free='free -h'
alias ports='ss -tuln'
alias cloud='curl wttr.in'
alias wttr='curl wttr.in'
alias weather='curl wttr.in'
alias myip='curl ifconfig.me'

alias shrug='echo (fish)" ¯\_(ツ)_/¯"'
alias rage='echo (fish)" (╯°□°）╯︵ ┻━┻"'
alias nvmd='echo (fish)" ┬─┬ノ( º _ ºノ)"'

alias ktty='kitty --working-directory $PWD'
alias split='kitty @ launch --type=window fish'
alias vsplit='kitty @ launch --type=window fish --location=vsplit'
alias bsplit='kitty @ launch --type=window bash'
alias zsplit='kitty @ launch --type=window zsh'

alias theme='lxappearance'
alias starwars='telnet towel.blinkenlights.nl'

# ── Greeting + Prompt ───────────────────────────────────────────
function fish
    echo "🐟"
end

function kat
    echo "🐱"
end

function whoru
    echo (fish)" i am fish, "(whoami).""
end

function colors
    for i in (seq 0 7)
        set normal $i
        set bright (math $i + 8)

        for color in $normal $bright
            printf "\e[38;5;%sm %2s \e[0m" $color $color
            printf "\e[1;38;5;%sm %2s \e[0m" $color $color
            printf "\e[48;5;%sm\e[38;2;255;255;255m %2s \e[0m" $color $color
            printf "\e[48;5;%sm\e[1;38;2;255;255;255m %2s \e[0m" $color $color
            printf "\e[48;5;%sm\e[38;2;0;0;0m %2s \e[0m" $color $color
            printf "\e[48;5;%sm\e[1;38;2;0;0;0m %2s \e[0m " $color $color
        end

        echo
    end
end

function styleprint 
    set text $argv[1]

    set reset "\e[0m"

    # Text attributes
    set bold "\e[1m"
    set italic "\e[3m"
    set underline "\e[4m"
    set strike "\e[9m"

    # Colors
    set fg_white "\e[37m"
    set fg_black "\e[30m"
    set bg_white "\e[47m"
    set bg_black "\e[40m"

    echo -e "$fg_white$text$reset"
    echo -e "$bold$fg_white$text$reset"
    echo -e "$italic$fg_white$text$reset"
    echo -e "$underline$fg_white$text$reset"
    echo -e "$strike$fg_white$text$reset"
    echo -e "$bold$italic$fg_white$text$reset"
    echo -e "$bold$italic$strike$fg_white$text$reset"

    echo
    echo -e "$fg_black$bg_white$text$reset"
    echo -e "$bold$fg_black$bg_white$text$reset"
    echo -e "$italic$fg_black$bg_white$text$reset"
    echo -e "$underline$fg_black$bg_white$text$reset"
    echo -e "$strike$fg_black$bg_white$text$reset"
    echo -e "$bold$italic$fg_black$bg_white$text$reset"
    echo -e "$bold$italic$strike$fg_black$bg_white$text$reset"

    echo
    echo -e "$fg_white$bg_black$text$reset"
    echo -e "$bold$fg_white$bg_black$text$reset"
    echo -e "$italic$fg_white$bg_black$text$reset"
    echo -e "$underline$fg_white$bg_black$text$reset"
    echo -e "$strike$fg_white$bg_black$text$reset"
    echo -e "$bold$italic$fg_white$bg_black$text$reset"
    echo -e "$bold$italic$strike$fg_white$bg_black$text$reset"
end
function hello
    echo (fish)" hello there, "(whoami)"."
end
alias hi='hello'
alias hey='hello'
alias yo='hello'
function wisdom
    echo (fish)" "(fortune)""
end
alias quote='wisdom'

function refresh
    echo "🔁 refreshing "(fish)"..."
    source ~/.config/fish/config.fish

    echo "🔁 refreshing "(kat)"..."
    kitty @ set-colors --all --configured

    echo (fish)" ✅ all refreshed."
end
alias ref='refresh'
alias rfresh='refresh'
alias rfr='refresh'

function day
    set hour (date +%H)
    if test $hour -lt 12
        echo (fish)" good morning ☀️, "(whoami)"!"
    else if test $hour -lt 18
        echo (fish)" good afternoon 🌤️, "(whoami)"!"
    else
        echo (fish)" good evening 🌙, "(whoami)"!"
    end
end
set fish_greeting " "(fish)" welcome back, "(whoami)"."
alias greet='fish_greeting'
starship init fish | source

alias insta='instagram && instagram chat start'

# ── Startup Commands ──────────────────────────────────────────

#echo -e "Normal"
#echo -e "\e[1mBold\e[0m"
#echo -e "\e[2mFaint\e[0m"
#echo -e "\e[3mItalic\e[0m"
#echo -e "\e[1;3mBold Italic\e[0m"
#echo -e "\e[4mUnderline\e[0m"
#echo -e "\e[9mStrikethrough\e[0m"

if status is-interactive
    cd /media/kono/HDD
end

fish_add_path /home/kono/.spicetify
eval (/home/linuxbrew/.linuxbrew/bin/brew shellenv)
eval (/home/linuxbrew/.linuxbrew/bin/brew shellenv)

set -gx DOTNET_ROOT $HOME/.dotnet
set -gx PATH $PATH $DOTNET_ROOT $DOTNET_ROOT/tools
set -gx PATH $PATH ~/bin/godot
set -gx PATH $PATH /usr/local/go/bin

# >>> grok installer >>>
fish_add_path $HOME/.grok/bin
# <<< grok installer <<<


# Pi
fish_add_path "/home/kono/.local/share/fnm/node-versions/v24.16.0/installation/bin"

# kimi-code
fish_add_path -g "/home/kono/.kimi-code/bin"

# QODER_DISPATCHER_PATH v1
fish_add_path -p -m $HOME/.qoder/entry
# END QODER_DISPATCHER_PATH v1


# Added by Antigravity CLI installer
set -gx PATH "/home/kono/.local/bin" $PATH
