#!/usr/bin/env zsh

source "${0:A:h}/env.sh"

source ~/.config/focus/functions.sh

# stop caffinating so the computer actually falls back to sleep
/usr/bin/killall caffeinate

throttle-internet

# TODO maybe ask for the one big thing I want to do tomorrow?