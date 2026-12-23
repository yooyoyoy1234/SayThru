#!/bin/zsh
# macOS 26+, installed Sinji voice and Cantonese recognition model, ffmpeg.
# Pass --live to feed the synthetic second microphone channel in real time.
set -eu
here=${0:A:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/saythru-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
say -v Sinji -r 168 -f "$here/CantoneseHold.txt" -o "$tmp/input.aiff"
ffmpeg -v error -i "$tmp/input.aiff" -ar 48000 -ac 1 "$tmp/mono.wav"
ffmpeg -v error -i "$tmp/mono.wav" -af 'pan=stereo|c0=0*c0|c1=c0' -ar 44100 "$tmp/channel2.wav"
swiftc -swift-version 5 -D SAYTHRU_LITE "$here/../codex-ime-dictation/translator/HoldSpeech.swift" "$here/LongHold.swift" -o "$tmp/test"
"$tmp/test" "$tmp/channel2.wav" "$@"
