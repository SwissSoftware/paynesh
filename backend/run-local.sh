#!/usr/bin/env bash
# Starts the backend for local development from a terminal, with a debug port for IntelliJ.
#
# Why from a terminal: on macOS, a backend started by IntelliJ may be blocked from the local network (printers),
# although "Local Network" is allowed for IntelliJ. Started from a terminal, it reaches the printers. To debug, attach
# IntelliJ with a "Remote JVM Debug" configuration to localhost:$DEBUG_PORT.
#
# While the backend runs, a phone connected by USB gets "adb reverse" for the backend port, also after it is
# unplugged and plugged in again, so the app on the phone reaches the backend as localhost.
#
# Settings (environment): POS_PORT (default 8081), DEBUG_PORT (default 5005), DEBUG_SUSPEND=y to wait for the
# debugger before starting, ADB (default: adb from PATH, else ~/Library/Android/sdk/platform-tools/adb).
set -euo pipefail

cd "$(dirname "$0")"

PORT="${POS_PORT:-8081}"
DEBUG_PORT="${DEBUG_PORT:-5005}"
DEBUG_SUSPEND="${DEBUG_SUSPEND:-n}"

if [[ -z "${ADB:-}" ]]; then
	if command -v adb >/dev/null 2>&1; then
		ADB="$(command -v adb)"
	elif [[ -x "$HOME/Library/Android/sdk/platform-tools/adb" ]]; then
		ADB="$HOME/Library/Android/sdk/platform-tools/adb"
	else
		ADB=""
	fi
fi

watcher=""
if [[ -n "$ADB" ]]; then
	# Keeps "adb reverse" in place for every connected phone; it is lost when the phone is reconnected.
	(
		announced=""
		while true; do
			devices="$("$ADB" devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { print $1 }')"
			for device in $devices; do
				if ! "$ADB" -s "$device" reverse --list 2>/dev/null | grep -q "tcp:$PORT tcp:$PORT"; then
					if "$ADB" -s "$device" reverse "tcp:$PORT" "tcp:$PORT" >/dev/null 2>&1; then
						echo "[run-local] adb reverse tcp:$PORT set for phone $device"
					fi
				fi
			done
			if [[ -z "$devices" && "$announced" != "none" ]]; then
				echo "[run-local] no phone connected by USB; adb reverse is set when one is connected"
				announced="none"
			elif [[ -n "$devices" ]]; then
				announced=""
			fi
			sleep 3
		done
	) &
	watcher=$!
	trap '[[ -n "$watcher" ]] && kill "$watcher" 2>/dev/null || true' EXIT INT TERM
else
	echo "[run-local] adb not found; the app on a phone by USB will not reach the backend (set ADB=/path/to/adb)"
fi

echo "[run-local] backend on http://localhost:$PORT, debugger on localhost:$DEBUG_PORT (suspend=$DEBUG_SUSPEND)"
./mvnw spring-boot:run \
	-Dspring-boot.run.jvmArguments="-agentlib:jdwp=transport=dt_socket,server=y,suspend=$DEBUG_SUSPEND,address=localhost:$DEBUG_PORT"
