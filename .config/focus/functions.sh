# check active rules: sudo pfctl -a com.apple/throttle -s dummynet
# check active pipes: sudo dnctl list

# based on: https://github.com/sitespeedio/throttle

PF_THROTTLE_ANCHOR="com.apple/throttle"
PF_THROTTLE_TOKEN_FILE="/var/run/focus-throttle-pf.token"

_pf_root() {
	if (( EUID == 0 )); then
		"$@"
	else
		sudo "$@"
	fi
}

# Wrapper around pfctl that strips macOS's unconditional boilerplate notices
# (ALTQ disabled / -f main-ruleset warning) while keeping real errors and exit status.
_pfctl() {
	local err_file rc
	err_file=$(mktemp)
	_pf_root pfctl "$@" 2>"$err_file"
	rc=$?

	grep -Ev \
		-e '^$' \
		-e '^(No ALTQ support in kernel|ALTQ related functions disabled|pfctl: Use of -f option, could result in flushing of rules|present in the main ruleset added by the system at startup\.|See /etc/pf\.conf for further details\.)$' \
		"$err_file" >&2 || true
	command rm -f "$err_file"
	return $rc
}

_pf_token_active() {
	local token=$1
	[[ -n "$token" ]] && _pfctl -q -s References | grep -Eq "(^|[[:space:]])${token}([[:space:]]|$)"
}

_pf_ensure_apple_ruleset() {
	if ! _pfctl -q -s dummynet | grep -q 'dummynet-anchor "com\.apple/\*"'; then
		_pfctl -q -f /etc/pf.conf
	fi
}

throttle-internet() {
	local DOWNLOAD_LIMIT="20Mbit/s"
	local UPLOAD_LIMIT="10Mbit/s"

	# Configure pipe for incoming traffic (download)
	(_pf_root dnctl pipe 1 config bw "$DOWNLOAD_LIMIT" && echo "Download pipe configured") || echo "Failed to configure download pipe"

	# Configure pipe for outgoing traffic (upload)
	(_pf_root dnctl pipe 2 config bw "$UPLOAD_LIMIT" && echo "Upload pipe configured") || echo "Failed to configure upload pipe"

	# Ensure Apple's default main ruleset (with com.apple/*) is intact instead of clobbering it
	_pf_ensure_apple_ruleset

	# Load dummynet rules only into our sub-anchor under com.apple/*
	_pfctl -q -a "$PF_THROTTLE_ANCHOR" -f - <<-EOF
		dummynet in all pipe 1
		dummynet out all pipe 2
	EOF

	# Enable PF with a reference-counted token (-E) so we never clash with other PF users
	# or error with "pf already enabled", and avoid leaking duplicate tokens across re-runs.
	local existing_token=""
	[[ -f "$PF_THROTTLE_TOKEN_FILE" ]] && existing_token=$(<"$PF_THROTTLE_TOKEN_FILE")
	if ! _pf_token_active "$existing_token"; then
		local pf_out token
		if pf_out=$(_pfctl -E 2>&1); then
			token=$(awk '/^Token : / { print $3 }' <<< "$pf_out")
			if [[ -n "$token" ]]; then
				printf '%s\n' "$token" | _pf_root tee "$PF_THROTTLE_TOKEN_FILE" >/dev/null
			fi
		else
			printf '%s\n' "$pf_out" >&2
			return 1
		fi
	fi

	echo "Throttling applied ($DOWNLOAD_LIMIT down / $UPLOAD_LIMIT up)"
}

unthrottle-internet() {
	echo "Unthrottling internet..."

	_pf_root dnctl -q flush

	# Flush only our dummynet anchor instead of reloading /etc/pf.conf
	if _pfctl -q -s Anchors -a com.apple 2>/dev/null | grep -Eq '^[[:space:]]*(com\.apple/)?throttle$'; then
		_pfctl -q -a "$PF_THROTTLE_ANCHOR" -F dummynet
	fi

	# Clean up legacy top-level "throttle" anchor from older runs and restore /etc/pf.conf if needed
	if _pfctl -q -s Anchors 2>/dev/null | grep -Eq '^[[:space:]]*throttle$'; then
		_pfctl -q -a throttle -F all
	fi
	_pf_ensure_apple_ruleset

	# Release only our PF enable reference (-X) so other macOS services using PF stay enabled
	if [[ -f "$PF_THROTTLE_TOKEN_FILE" ]]; then
		local token
		token=$(<"$PF_THROTTLE_TOKEN_FILE")
		if _pf_token_active "$token"; then
			_pfctl -q -X "$token"
		fi
		_pf_root rm -f "$PF_THROTTLE_TOKEN_FILE"
	fi

	echo "Throttling removed"
}

# TODO i should use the same helper i have in my core dotfiles for this
# https://apple.stackexchange.com/questions/303110/flush-cache-of-dns-on-macos-sierra-high-sierra/303119#303119
flush-dns() {
	echo "Flushing DNS..."

	sudo dscacheutil -flushcache
	sudo killall -HUP mDNSResponder

	# TODO maybe use this trick https://apple.stackexchange.com/questions/303110/flush-cache-of-dns-on-macos-sierra-high-sierra/303119#303119

	# safari will often cache DNS, lets clear it to ensure everything is blocked
	osascript <<EOF
	tell application "Safari"
		activate
	end tell

	tell application "System Events"
		tell process "Safari"
			tell menu bar 1 to tell menu bar item "Develop" to tell menu 1 to tell menu item "Empty Caches" to click
		end tell
	end tell
EOF
}

# Not used yet because of the task timeout in hyper focus
# Example usage: sleep until noon (12:00)
sleep_until_hour() {
	target_hour=$1
	current_time=$(date +%s)
	target_time=$(date -j -f "%H:%M" "$target_hour:00" +%s)
	seconds_until_target=$((target_time - current_time))

	# If the current time is past the target hour, calculate the seconds until the target hour the next day
	if [ $seconds_until_target -lt 0 ]; then
		seconds_until_target=$((seconds_until_target + 86400))
	fi

	sleep $seconds_until_target
}
