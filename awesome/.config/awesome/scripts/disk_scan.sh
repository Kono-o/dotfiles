#!/bin/sh
# Disk card data for awesome (configuration/disk.lua). Prints one record per line:
#   drive|<device>|<fstype>|<size bytes>|<used bytes>|<mount point>
#   pkg|<manager>|<package count>|<bytes on disk>
#   apps|<launcher count>
#   home|<label>|<bytes>
# Run at idle priority; the slow part is `du` on the package stores.

# real drives (one line per device; bind mounts dropped)
df -B1 --output=source,fstype,size,used,target -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null \
	| awk 'NR > 1 && !seen[$1]++ { t = $5; for (i = 6; i <= NF; i++) t = t " " $i; print "drive|" $1 "|" $2 "|" $3 "|" $4 "|" t }'

size() { du -sb "$@" 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'; }

# apt / dpkg: installed size comes from the package database (KiB)
if command -v dpkg-query >/dev/null 2>&1; then
	dpkg-query -W -f='${Installed-Size}\n' 2>/dev/null | awk '{ s += $1; n++ } END { print "pkg|apt|" n "|" s * 1024 }'
fi
if command -v flatpak >/dev/null 2>&1; then
	n=$(flatpak list --app --columns=application 2>/dev/null | wc -l)
	echo "pkg|flatpak|$n|$(size /var/lib/flatpak "$HOME/.local/share/flatpak")"
fi
if command -v snap >/dev/null 2>&1; then
	n=$(snap list 2>/dev/null | tail -n +2 | wc -l)
	echo "pkg|snap|$n|$(size /var/lib/snapd/snaps)"
fi
for b in /home/linuxbrew/.linuxbrew "$HOME/.linuxbrew" /opt/homebrew; do
	if [ -d "$b/Cellar" ]; then
		n=$(( $(ls "$b/Cellar" 2>/dev/null | wc -l) + $(ls "$b/Caskroom" 2>/dev/null | wc -l) ))
		echo "pkg|brew|$n|$(size "$b")"
		break
	fi
done
py=$(ls -d "$HOME"/.local/lib/python3*/site-packages 2>/dev/null)
if [ -n "$py" ]; then
	n=$(ls -d $py/*.dist-info 2>/dev/null | wc -l)
	echo "pkg|pip|$n|$(size "$HOME"/.local/lib/python3* "$HOME/.local/share/pipx")"
fi
if [ -d "$HOME/.local/share/fnm" ] || [ -d "$HOME/.npm-global" ]; then
	n=$(ls -d "$HOME"/.local/share/fnm/node-versions/*/installation/lib/node_modules/* "$HOME"/.npm-global/lib/node_modules/* 2>/dev/null | wc -l)
	echo "pkg|npm|$n|$(size "$HOME/.local/share/fnm" "$HOME/.npm-global")"
fi
if [ -d "$HOME/.cargo" ]; then
	n=$(ls "$HOME/.cargo/bin" 2>/dev/null | wc -l)
	echo "pkg|cargo|$n|$(size "$HOME/.cargo" "$HOME/.rustup")"
fi

# app launchers (system, your own, flatpak, snap)
echo "apps|$(ls /usr/share/applications/*.desktop "$HOME"/.local/share/applications/*.desktop \
	/var/lib/flatpak/exports/share/applications/*.desktop "$HOME"/.local/share/flatpak/exports/share/applications/*.desktop \
	/var/lib/snapd/desktop/applications/*.desktop 2>/dev/null | wc -l)"

# the usual space hogs in your home
echo "home|cache|$(size "$HOME/.cache")"
echo "home|downloads|$(size "$HOME/Downloads")"
echo "home|trash|$(size "$HOME/.local/share/Trash")"
