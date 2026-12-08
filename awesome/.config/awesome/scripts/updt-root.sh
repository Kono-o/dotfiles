#!/bin/bash
# updt's root half: run through pkexec (one password prompt), streams machine-readable lines:
#   ::stage <name>                     a stage starts (refresh / apt / flatpak / snap)
#   pmstatus:<pkg>:<pct>:<desc>        apt progress (APT::Status-Fd)
#   dlstatus:<pkg>:<pct>:<desc>        apt download progress
#   ::line <text>                      anything else worth showing
#   ::done <name> <rc>                 a stage ended with exit code rc
# usage: updt-root.sh [--id N] [--refresh-only] [--simulate] [apt|aptsec] [flatpak] [snap]
# (replace this file with a new one + mv, never edit it in place: a running copy reads it as it goes)
set -u
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
REFRESH_ONLY=0 SIM=0 ID=""
STAGES=()
NEXT_ID=0
for a in "$@"; do
	if [ "$NEXT_ID" = 1 ]; then ID="${a//[^0-9]/}"; NEXT_ID=0; continue; fi
	case "$a" in
	--id) NEXT_ID=1 ;;
	--refresh-only) REFRESH_ONLY=1 ;;
	--simulate) SIM=1 ;;
	apt | aptsec | flatpak | snap) STAGES+=("$a") ;;
	esac
done

stage() { echo "::stage $1"; }
done_() { echo "::done $1 $2"; }

if [ "$(id -u)" != 0 ] && [ "$SIM" = 0 ]; then
	echo "::line needs root (run through pkexec)"
	exit 1
fi

# one run at a time (a second one says so and leaves); progress goes to a log file that awesome
# follows, so the run carries on (and can be picked up again) even if awesome restarts meanwhile
LOCK=/run/updt.lock LOG=/var/log/updt.log
[ "$SIM" = 1 ] && LOCK=/tmp/updt-sim.lock LOG=/tmp/updt-sim.log
exec 9>"$LOCK"
if ! flock -n 9; then
	echo "::busy"
	exit 3
fi
exec >"$LOG" 2>&1
chmod 644 "$LOG" 2>/dev/null
echo "::run $ID"
echo "::pid $$"
echo "::plan $([ "$REFRESH_ONLY" = 1 ] && echo --refresh-only) ${STAGES[*]}"
trap 'echo "::exit $?"' EXIT

# refresh the package lists first (that's what "check" means for apt)
if [ "$SIM" = 0 ]; then
	stage refresh
	apt-get update -o APT::Status-Fd=1 2>&1 | sed -u 's/^/::line /; s/^::line \(dlstatus\|pmstatus\)/\1/'
	done_ refresh "${PIPESTATUS[0]}"
else
	stage refresh
	echo "::line (simulated) skipping apt-get update"
	done_ refresh 0
fi
[ "$REFRESH_ONLY" = 1 ] && exit 0

for s in "${STAGES[@]}"; do
	case "$s" in
	apt)
		stage apt
		# upgrade, also installing new dependencies (new kernels) but never removing anything;
		# keep local config files untouched when a package ships a new one
		SIMF=()
		[ "$SIM" = 1 ] && SIMF=(-s)
		apt-get -y "${SIMF[@]}" --with-new-pkgs \
			-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
			-o APT::Status-Fd=1 upgrade 2>&1 |
			sed -u -E '/^(pmstatus|dlstatus):/!s/^/::line /'
		done_ apt "${PIPESTATUS[0]}"
		;;
	aptsec)
		# only packages coming from a -security pocket (worked out here, as root, from apt itself)
		stage apt
		mapfile -t PKGS < <(apt list --upgradable 2>/dev/null | awk -F/ '/-security/ {print $1}')
		if [ "${#PKGS[@]}" = 0 ]; then
			echo "::line no security updates"
			done_ apt 0
		else
			SIMF=()
			[ "$SIM" = 1 ] && SIMF=(-s)
			apt-get -y "${SIMF[@]}" --only-upgrade \
				-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
				-o APT::Status-Fd=1 install "${PKGS[@]}" 2>&1 |
				sed -u -E '/^(pmstatus|dlstatus):/!s/^/::line /'
			done_ apt "${PIPESTATUS[0]}"
		fi
		;;
	flatpak)
		stage flatpak
		if command -v flatpak >/dev/null; then
			if [ "$SIM" = 1 ]; then
				flatpak remote-ls --updates --columns=application 2>&1 | sed -u 's/^/::line would update /'
				done_ flatpak 0
			else
				flatpak update -y --noninteractive --system 2>&1 | sed -u 's/^/::line /'
				done_ flatpak "${PIPESTATUS[0]}"
			fi
		else
			done_ flatpak 0
		fi
		;;
	snap)
		stage snap
		if command -v snap >/dev/null; then
			if [ "$SIM" = 1 ]; then
				snap refresh --list 2>&1 | sed -u 's/^/::line /'
				done_ snap 0
			else
				snap refresh 2>&1 | sed -u 's/^/::line /'
				done_ snap "${PIPESTATUS[0]}"
			fi
		else
			done_ snap 0
		fi
		;;
	esac
done
exit 0
