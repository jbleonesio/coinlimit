#!/bin/sh
# license:BSD-3-Clause
# copyright-holders:Jean-Baptiste Leonesio

# Tests the coinlimit plugin of this repository with a limit of 2 coins per
# coin slot, on every game of a folder, in standalone MAME and, when found,
# lr-mame (RetroArch). The coin buttons are pressed on virtual gamepads
# (uinput: run as root), and the coins accepted are read from the game's own
# counters in RAM.
#   usage: run-tests.sh <games folder> [game...]
# The folder holds the ROM sets (zip, 7z or folders) and the BIOS sets they
# need. BIOS and other sets that cannot run alone are skipped. The first time a
# game is tested, its coin counters are found in RAM (find-counters.lua, MAME
# without the plugin) and kept in counters.txt next to this script; games where
# none are found are skipped. Delete a game's line to find its counters again.
# MAME needs field.live.lockout in its Lua API (see README.md). Without it the
# limit cannot be tested: only what the plugin then does is (it leaves the
# coins alone and says why), and the exit code is 3 when that is fine.
# Environment: COINLIMIT_TEST_MAME (default: mame in PATH, or /usr/bin/mame/mame),
# COINLIMIT_TEST_CORE (lr-mame core), COINLIMIT_TEST_MAME_PLUGINS (the plugins
# folder of MAME), COINLIMIT_TEST_MODE (standalone,
# libretro or all, the default).

HERE=$(cd "$(dirname "$0")" && pwd)
ROMS=${1:?usage: run-tests.sh <games folder> [game...]}
ROMS=$(cd "$ROMS" && pwd) || exit 2
shift
MAME=${COINLIMIT_TEST_MAME:-$(command -v mame || echo /usr/bin/mame/mame)}
[ -x "$MAME" ] || { echo "MAME not found, set COINLIMIT_TEST_MAME"; exit 2; }
CORE=${COINLIMIT_TEST_CORE:-}
if [ -z "$CORE" ]; then
	for c in /usr/lib/libretro/mame_libretro.so "$HOME/.config/retroarch/cores/mame_libretro.so"; do
		[ -f "$c" ] && { CORE=$c; break; }
	done
fi
MODE=${COINLIMIT_TEST_MODE:-all}
if [ "$MODE" != standalone ] && { [ -z "$CORE" ] || ! command -v retroarch >/dev/null; }; then
	[ "$MODE" = libretro ] && { echo "lr-mame or RetroArch not found, set COINLIMIT_TEST_CORE"; exit 2; }
	echo "(lr-mame or RetroArch not found: standalone MAME only)"
	MODE=standalone
fi
COUNTERS=$HERE/counters.txt
W=$(mktemp -d /tmp/coinlimit-test.XXXXXX)
PADS=
trap '[ -n "$PADS" ] && { kill $PADS 2>/dev/null; wait $PADS 2>/dev/null; }; rm -rf "$W"' EXIT
RP=$ROMS
# the plugins of MAME (boot.lua loads them, coinlimit uses json), with the
# coinlimit plugin of this repository (copied: MAME skips symbolic links)
for d in "${COINLIMIT_TEST_MAME_PLUGINS:-}" "$(dirname "$MAME")/plugins" /usr/share/mame/plugins /usr/local/share/mame/plugins; do
	[ -n "$d" ] && [ -f "$d/boot.lua" ] && [ -f "$d/json/init.lua" ] && { cp -r "$d" "$W/plugins"; break; }
done
[ -d "$W/plugins" ] || { echo "plugins of MAME not found, set COINLIMIT_TEST_MAME_PLUGINS"; exit 2; }
rm -rf "$W/plugins/coinlimit" && mkdir "$W/plugins/coinlimit" && cp "$HERE/../init.lua" "$HERE/../plugin.json" "$W/plugins/coinlimit/"
PLUGINS=$W/plugins

# games: the sets of the folder MAME can run
if [ $# -gt 0 ]; then
	GAMES=$*
else
	GAMES=
	for f in "$ROMS"/*; do
		g=$(basename "$f"); g=${g%.zip}; g=${g%.7z}
		"$MAME" -listxml "$g" 2>/dev/null | grep -m1 "<machine name=\"$g\"" | grep -qE 'isbios="yes"|isdevice="yes"|runnable="no"' && continue
		"$MAME" -listxml "$g" >/dev/null 2>&1 && GAMES="$GAMES $g"
	done
fi

export SDL_AUDIODRIVER=dummy COINLIMIT_TEST_PADS=$W/pads.txt COINLIMIT_TEST_DIR=$HERE
# a display for MAME and RetroArch, without a screen session of our own
if [ -z "$DISPLAY" ] && [ -z "$WAYLAND_DISPLAY" ]; then
	if [ -e /tmp/.X11-unix/X0 ]; then
		export DISPLAY=:0
		[ -f /var/lib/.Xauthority ] && export XAUTHORITY=/var/lib/.Xauthority
	else
		export WAYLAND_DISPLAY=wayland-0 XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/var/run}
	fi
fi

# the limit, in the plugin settings of <homepath>
mkdir "$W/coinlimit" && echo '{ "limit": 2 }' > "$W/coinlimit/plugin.cfg"

# pads left by an earlier run would shift the joystick numbers
n=0
while grep -q 'coinlimit test pad' /proc/bus/input/devices; do
	n=$((n + 1)); [ $n -gt 50 ] && { echo "virtual pads of an earlier run still there"; exit 2; }
	sleep 0.1
done
python3 "$HERE/pads.py" 4 "$COINLIMIT_TEST_PADS" > "$W/pads.log" 2>&1 &
PADS=$!
until grep -q ready "$W/pads.log" 2>/dev/null; do
	kill -0 $PADS 2>/dev/null || { cat "$W/pads.log"; exit 2; }
	sleep 0.1
done
sleep 1   # udev

status=0 ran=0 tested=
# finds the coin counters of a game in RAM, into <file>
find_counters() {  # find_counters <game> <file>
	f=$W/$1-find
	mkdir -p "$f/cfg" "$f/nvram"
	FIND_OUT=$2 timeout 900 "$MAME" "$1" -rompath "$RP" -video none -sound none -nothrottle \
		-cfg_directory "$f/cfg" -nvram_directory "$f/nvram" -homepath "$W" \
		-joystickprovider none -keyboardprovider none -mouseprovider none -noplugins \
		-autoboot_script "$HERE/find-counters.lua" -skip_gameinfo >"$f/output.txt" 2>&1
}
# a game's line of a counters file, without the comment and extra spaces
line_of() { sed -n "s/[[:space:]]*#.*//; s/[[:space:]][[:space:]]*/ /g; s/ $//; /^$1 /p" "$2" | head -1; }

run() {  # run <game> <name> <command...>
	game=$1 name=$2; shift 2
	d=$W/$game-$name
	export COINLIMIT_TEST_RESULT=$d/result.txt
	if [ "$name" = libretro ]; then
		# lr-mame crashes when the machine exits from Lua (coins.lua does it in
		# standalone MAME): RetroArch is stopped with SIGTERM once the result is
		# written, so that it unloads the core normally
		COINLIMIT_TEST_NO_EXIT=1 COINLIMIT_TEST_KEYBOARD=1 "$@" >"$d/output.txt" 2>&1 &
		pid=$!
		t=0
		while kill -0 $pid 2>/dev/null && [ $t -lt 6000 ] && ! tail -1 "$d/result.txt" 2>/dev/null | grep -qE '^(PASS|FAIL)$'; do
			t=$((t + 1)); sleep 0.1
		done
		kill -TERM $pid 2>/dev/null
		wait $pid
	else
		timeout 600 "$@" >"$d/output.txt" 2>&1
	fi
	rc=$?
	echo "== $game, $name"
	if grep -q 'Required files are missing' "$d/output.txt"; then echo "   SKIP missing ROM files"; return; fi
	ran=$((ran + 1))
	if [ -f "$d/result.txt" ]; then sed 's/^/   /' "$d/result.txt"; else echo "   no result (exit code $rc)"; tail -5 "$d/output.txt"; fi
	grep -o 'CoinLimit: coins accepted after.*' "$d/output.txt" | head -1 | sed 's/^/   info /'
	n=$(grep -c 'CoinLimit: coin refused by the game' "$d/output.txt")
	[ "$n" -gt 0 ] && echo "   info CoinLimit: $n coin(s) refused by the game's coin lockout"
	for msg in 'limit 2 coin(s) per coin slot' 'hotkey combination on COIN1' 'limit reached on COIN1'; do
		if grep -qF "CoinLimit: $msg" "$d/output.txt"; then echo "   ok   log: $msg"
		else echo "   FAIL log: $msg"; status=1; fi
	done
	n=$(grep -c COIN "$d/cfg/$game.cfg" 2>/dev/null)
	if [ "${n:-0}" -eq 0 ]; then echo "   ok   no coin input written to $game.cfg"
	else echo "   FAIL $n coin input line(s) written to $game.cfg"; status=1; fi
	tail -1 "$d/result.txt" 2>/dev/null | grep -q '^PASS' || status=1
}

# does this MAME let plugins lock the coin inputs? Asked to the first game that runs
cat > "$W/probe.lua" <<'EOF'
for _, port in pairs(manager.machine.ioport.ports) do
	for _, field in pairs(port.fields) do
		local f = io.open(os.getenv('PROBE_OUT'), 'w')
		f:write(field.live.lockout == nil and 'no' or 'yes', '\n')
		f:close()
		manager.machine:exit()
		return
	end
end
EOF
lockout= probed=
for game in $GAMES; do
	PROBE_OUT=$W/probe.txt timeout 120 "$MAME" "$game" -rompath "$RP" -video none -sound none -nothrottle \
		-cfg_directory "$W/probe-cfg" -nvram_directory "$W/probe-nvram" -homepath "$W" \
		-joystickprovider none -keyboardprovider none -mouseprovider none -noplugins \
		-autoboot_script "$W/probe.lua" -skip_gameinfo >"$W/probe-output.txt" 2>&1
	[ -f "$W/probe.txt" ] && { lockout=$(cat "$W/probe.txt"); probed=$game; break; }
done
if [ "$lockout" = no ]; then
	echo "(this MAME has no field.live.lockout: the limit cannot be tested, only what the plugin does without it)"
	d=$W/unpatched; mkdir -p "$d/cfg" "$d/nvram"
	COINLIMIT_TEST_RESULT=$d/result.txt timeout 600 "$MAME" "$probed" -rompath "$RP" -video none -sound none -verbose \
		-cfg_directory "$d/cfg" -nvram_directory "$d/nvram" -homepath "$W" \
		-ctrlrpath "$HERE/ctrlr" -ctrlr coinlimit-sdl -joystickprovider sdljoy -background_input \
		-pluginspath "$PLUGINS" -plugins -plugin coinlimit \
		-autoboot_script "$HERE/unpatched.lua" -skip_gameinfo >"$d/output.txt" 2>&1
	rc=$?
	echo "== MAME without coin lockout: $probed, standalone"
	if [ -f "$d/result.txt" ]; then sed 's/^/   /' "$d/result.txt"; else echo "   no result (exit code $rc)"; tail -5 "$d/output.txt"; fi
	tail -1 "$d/result.txt" 2>/dev/null | grep -q '^PASS' || status=1
	if grep -qF 'CoinLimit: this MAME has no coin lockout for plugins' "$d/output.txt"; then echo "   ok   the plugin says why the limit is not applied"
	else echo "   FAIL the plugin says why the limit is not applied"; status=1; fi
	if [ $status = 0 ]; then echo "LIMIT NOT TESTED (MAME without field.live.lockout), THE PLUGIN LEAVES THE COINS ALONE"; exit 3; fi
	echo "SOME TESTS FAILED"; exit 1
fi

[ -f "$COUNTERS" ] || printf '%s\n' '# Coin counters found by run-tests.sh (see find-counters.lua), one line per game.' > "$COUNTERS"
for game in $GAMES; do
	line=$(line_of "$game" "$COUNTERS")
	if [ -z "$line" ]; then
		found=$W/$game-found.txt
		find_counters "$game" "$found"
		if grep -q 'Required files are missing' "$W/$game-find/output.txt"; then echo "== $game"; echo "   SKIP missing ROM files"; continue; fi
		line=$(line_of "$game" "$found")
		if [ -z "$line" ]; then
			echo "== $game"; echo "   FAIL coin counters not found"; tail -5 "$W/$game-find/output.txt" | sed 's/^/   /'; status=1; continue
		fi
		echo "$line" >> "$COUNTERS"
		echo "== $game: coin counters found: ${line#$game }"
	fi
	if [ "$line" = "$game none" ]; then echo "== $game"; echo "   SKIP no coin counter found"; continue; fi
	export COINLIMIT_TEST_COUNTERS=$COUNTERS
	tested="$tested $game"
	if [ "$MODE" = standalone ] || [ "$MODE" = all ]; then
		d=$W/$game-standalone; mkdir -p "$d/cfg" "$d/nvram"
		run "$game" standalone "$MAME" "$game" -rompath "$RP" -video none -sound none -verbose \
			-cfg_directory "$d/cfg" -nvram_directory "$d/nvram" -homepath "$W" \
			-ctrlrpath "$HERE/ctrlr" -ctrlr coinlimit-sdl -joystickprovider sdljoy -background_input \
			-pluginspath "$PLUGINS" -plugins -plugin coinlimit \
			-autoboot_script "$HERE/coins.lua" -skip_gameinfo
	fi
	if [ "$MODE" = libretro ] || [ "$MODE" = all ]; then
		d=$W/$game-libretro; mkdir -p "$d/cfg" "$d/nvram"
		echo "$game -rompath $RP -cfg_directory $d/cfg -nvram_directory $d/nvram -homepath $W -verbose -ctrlrpath $HERE/ctrlr -ctrlr coinlimit-retro -pluginspath $PLUGINS -plugins -plugin coinlimit -autoboot_script $HERE/coins.lua" > "$d/$game.cmd"
		{
			printf 'video_driver = "null"\naudio_driver = "null"\naudio_enable = "false"\n'
			# as frontends do: the coin button is also RetroArch's hotkey button.
			# With the default delay of 5 frames, RetroArch hides the pad from the
			# core while the button is still held, and every combination is a coin
			printf 'input_enable_hotkey_btn = "6"\ninput_hotkey_block_delay = "600"\n'
			printf 'input_driver = "udev"\ninput_joypad_driver = "udev"\ninput_autodetect_enable = "false"\ninput_max_users = "4"\n'
			for p in 1 2 3 4; do
				printf 'input_player%s_joypad_index = "%s"\ninput_player%s_b_btn = "0"\ninput_player%s_a_btn = "1"\ninput_player%s_select_btn = "6"\ninput_player%s_start_btn = "7"\ninput_player%s_l3_btn = "8"\n' $p $((p - 1)) $p $p $p $p $p
			done
			printf 'libretro_log_level = "0"\nlog_verbosity = "true"\nconfig_save_on_exit = "false"\n'
			printf 'system_directory = "%s"\nsavefile_directory = "%s"\nrgui_config_directory = "%s"\ncore_options_path = "%s/core.opt"\n' "$d" "$d" "$d" "$d"
		} > "$d/retroarch.cfg"
		run "$game" libretro retroarch --verbose --config "$d/retroarch.cfg" -L "$CORE" "$d/$game.cmd" --max-frames=40000
	fi
done

# coin impulse, pause, hard reset and change of game, in one MAME process
# (sessions.lua), with the first two games tested
set -- $tested
if [ "$MODE" != libretro ] && [ $# -ge 2 ]; then
	d=$W/sessions; mkdir -p "$d/cfg" "$d/nvram" "$d/home/coinlimit"
	echo '{ "limit": 2 }' > "$d/home/coinlimit/plugin.cfg"
	COINLIMIT_TEST_RESULT=$d/result.txt COINLIMIT_TEST_STAGE=$d/stage COINLIMIT_TEST_OTHER=$2 \
		timeout 600 "$MAME" "$1" -rompath "$RP" -video none -sound none -verbose -coin_impulse 10 \
		-cfg_directory "$d/cfg" -nvram_directory "$d/nvram" -homepath "$d/home" \
		-ctrlrpath "$HERE/ctrlr" -ctrlr coinlimit-sdl -joystickprovider sdljoy -background_input \
		-pluginspath "$PLUGINS" -plugins -plugin coinlimit \
		-autoboot_script "$HERE/sessions.lua" -skip_gameinfo >"$d/output.txt" 2>&1
	rc=$?
	echo "== game sessions: $1 then $2, standalone"
	ran=$((ran + 1))
	if [ -f "$d/result.txt" ]; then sed 's/^/   /' "$d/result.txt"; else echo "   no result (exit code $rc)"; tail -5 "$d/output.txt"; fi
	if grep -qF 'CoinLimit: limit 100 coin(s) per coin slot' "$d/output.txt"; then echo "   ok   the limit of plugin.cfg, 100, is the one of the next game session"
	else echo "   FAIL the limit of plugin.cfg, 100, is the one of the next game session"; status=1; fi
	tail -1 "$d/result.txt" 2>/dev/null | grep -q '^PASS' || status=1
fi

if [ $ran = 0 ]; then echo "NO TEST RUN"; exit 2; fi
[ $status = 0 ] && echo "ALL TESTS PASSED" || echo "SOME TESTS FAILED"
exit $status
