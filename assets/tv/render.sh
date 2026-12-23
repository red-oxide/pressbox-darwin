#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: CC-BY-SA-4.0

# Renders the Apple TV app's icon layers and Top Shelf images into
# TV/Assets.xcassets, from the iPhone icon's shapes (Pressbox/AppIcon.icon):
# Icon Composer makes no tvOS icons, which are 5:3 stacks of flat layers.
# Run it after changing the icon. Needs rsvg-convert (librsvg):
#   nix shell nixpkgs#librsvg -c assets/tv/render.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

field='#0b0b0b'
plate='<path d="M212 212 H812 V516 L512 816 L212 516 Z" fill="#e5dfd2" stroke="#e5dfd2" stroke-width="40" stroke-linejoin="round"/>'
headlines='<g fill="none" stroke-linecap="round" stroke-width="56"><path d="M352 392 H672" stroke="#ff7a1a"/><path d="M392 500 H632" stroke="#ff7a1a"/><path d="M448 608 H576" stroke="#df4601"/></g>'

# svg WIDTH HEIGHT PLATE_HEIGHT BACKGROUND SHAPES: the shapes, centered, with
# the plate (644 units tall with its stroke) PLATE_HEIGHT pixels tall.
svg() {
  local w=$1 h=$2 size=$3 bg=$4 shapes=$5
  local scale
  scale=$(awk -v s="$size" 'BEGIN { printf "%.5f", s / 644 }')
  printf '<svg xmlns="http://www.w3.org/2000/svg" width="%s" height="%s" viewBox="0 0 %s %s">' "$w" "$h" "$w" "$h"
  [ -n "$bg" ] && printf '<rect width="%s" height="%s" fill="%s"/>' "$w" "$h" "$bg"
  printf '<g transform="translate(%s %s) scale(%s) translate(-512 -514)">%s</g></svg>' \
    "$((w / 2))" "$((h / 2))" "$scale" "$shapes"
}

# render FILE WIDTH HEIGHT PLATE_HEIGHT BACKGROUND SHAPES
render() {
  mkdir -p "$(dirname "$1")"
  svg "$2" "$3" "$4" "$5" "$6" | rsvg-convert -o "$1"
}

brand="TV/Assets.xcassets/App Icon & Top Shelf Image.brandassets"

# The icon: back, middle and front layers, at 400x240 and its 2x, and
# 1280x768 for the App Store. The plate fills about 70% of the height.
for stack in "App Icon:400:240:1 2" "App Icon - App Store:1280:768:1"; do
  IFS=: read -r name w h scales <<<"$stack"
  for s in $scales; do
    sw=$((w * s)) sh=$((h * s)) ph=$((h * s * 70 / 100))
    dir="$brand/$name.imagestack"
    render "$dir/Back.imagestacklayer/Content.imageset/back@${s}x.png" $sw $sh $ph "$field" ""
    render "$dir/Middle.imagestacklayer/Content.imageset/middle@${s}x.png" $sw $sh $ph "" "$plate"
    render "$dir/Front.imagestacklayer/Content.imageset/front@${s}x.png" $sw $sh $ph "" "$headlines"
  done
done

# Top Shelf: the logo on the field, standard and wide.
for shelf in "Top Shelf Image:1920" "Top Shelf Image Wide:2320"; do
  IFS=: read -r name w <<<"$shelf"
  for s in 1 2; do
    render "$brand/$name.imageset/shelf@${s}x.png" $((w * s)) $((720 * s)) $((360 * s)) \
      "$field" "$plate$headlines"
  done
done

# The logo on the setup screen.
for s in 1 2; do
  render "TV/Assets.xcassets/Plate.imageset/plate@${s}x.png" $((160 * s)) $((160 * s)) \
    $((156 * s)) "" "$plate$headlines"
done
