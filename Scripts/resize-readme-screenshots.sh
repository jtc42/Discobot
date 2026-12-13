#!/bin/bash
set -euo pipefail
shopt -s nullglob
export LC_ALL=C

root="$(cd "$(dirname "$0")/.." && pwd)"
input="$root/Resources/Store Screenshots/iphone"
output="$root/Resources/readme-screenshots"
screenshots=("$input"/*.jpg)

if ((${#screenshots[@]} < 3)); then
    printf 'Expected at least three screenshots in %s\n' "$input" >&2
    exit 1
fi

mkdir -p "$output"
for index in 0 1 2; do
    screenshot="${screenshots[$index]}"
    height="$(/usr/bin/sips -g pixelHeight "$screenshot" | awk '/pixelHeight:/ {print $2}')"
    /usr/bin/sips -s formatOptions high --resampleHeight "$((height / 2))" "$screenshot" \
        --out "$output/0$((index + 1)).jpg" >/dev/null
done
