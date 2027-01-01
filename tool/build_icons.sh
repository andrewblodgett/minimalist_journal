#!/bin/sh
# Makes the app's PNG icons from linux/journal.svg: the one install.sh installs,
# and those for Android before 8, which has no adaptive icons.
#
# Needs rsvg-convert (Debian and Ubuntu: librsvg2-bin). Run it after changing the
# SVG, and make the same change in drawable/ic_launcher_foreground.xml.
set -eu
cd "$(dirname "$0")/.."

render() { # size, file
  rsvg-convert --width "$1" --height "$1" linux/journal.svg --output "$2"
}

res=android/app/src/main/res
render 512 linux/journal.png
render 48 $res/mipmap-mdpi/ic_launcher.png
render 72 $res/mipmap-hdpi/ic_launcher.png
render 96 $res/mipmap-xhdpi/ic_launcher.png
render 144 $res/mipmap-xxhdpi/ic_launcher.png
render 192 $res/mipmap-xxxhdpi/ic_launcher.png
