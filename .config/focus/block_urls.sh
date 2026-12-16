#!/usr/bin/env zsh

source "${0:A:h}/env.sh"
focus_activate_mise

# block all distracting websites as defined by our configuration
hostile load ~/.config/distracting_sites.txt

# these seem to be wiped out for some reason...
hostile set 127.0.0.1 localhost
hostile set ::1 localhost

# source ~/.config/focus/functions.sh
# flush-dns
