#!/usr/bin/env zsh

# you'll need to run this as root to modify the /etc/hosts file
# test with `sudo env -i wake.sh` which replicates a `sudo` hyper-focus execution

source "${0:A:h}/env.sh"
focus_activate_mise

hostile load ~/.config/distracting_sites.txt

source ~/.config/focus/functions.sh
flush-dns
