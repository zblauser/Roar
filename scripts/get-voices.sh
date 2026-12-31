#!/bin/sh
# Sets up Kokoro's voices for Roar, on a Mac: they sound more human than the
# system's, and are made on this computer too. Everything goes in Roar's data
# folder, about 400 MB, so deleting these takes it away again:
#
#   ~/.local/share/roar/bin/roar-say
#   ~/.local/share/roar/lib/
#   ~/.local/share/roar/voices/
#
#   sh scripts/get-voices.sh
#
# Then pick one with "Roar: Choose Voice…". While it reads, and for ten minutes after,
# the voice takes about 700 MB of memory.
#
# The model is Kokoro v1.0 (Apache 2.0) and the engine sherpa-onnx (Apache 2.0), both
# from github.com/k2-fsa/sherpa-onnx and checked against the SHA-256 here. say.c beside
# this is built with your own C compiler (xcode-select --install).

set -eu
[ "$(uname -s)" = Darwin ] || { echo "Kokoro's voices work on macOS only, so far" >&2; exit 1; }
command -v cc >/dev/null 2>&1 || { echo "this needs a C compiler: xcode-select --install" >&2; exit 1; }

from=https://github.com/k2-fsa/sherpa-onnx/releases/download
version=v1.13.8 # 2.x leaves out every word that isn't in the model's own list
model=kokoro-multi-lang-v1_0
model_sum=554078e536e7f426be00f3bda601307dbc26b3baa3607af962abe61fe167c25c
case "$(uname -m)" in
  arm64)
    engine=sherpa-onnx-$version-osx-arm64-shared
    engine_sum=b10e5c7e2c30ea03de9c442655d14860d9edc475c6251d58a8f5f06e913a1d56
    ;;
  *)
    engine=sherpa-onnx-$version-osx-x64-shared
    engine_sum=54aad64acee9d2d596535a6080d6f22602a720af5460e1d50461b1e1b06bee40
    ;;
esac

data=${XDG_DATA_HOME:-$HOME/.local/share}/roar
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$data/bin" "$data/lib" "$data/voices"
tmp=$(mktemp -d "$data/voices/new.XXXXXX") # beside where it goes, so it's only moved there
trap 'rm -rf "$tmp"' EXIT

get() { # URL SHA-256: unpacked in $tmp
  curl -fL --progress-bar -o "$tmp/got.tar.bz2" "$1"
  sum=$(shasum -a 256 "$tmp/got.tar.bz2")
  if [ "${sum%% *}" != "$2" ]; then
    echo "$1 didn't download intact (SHA-256 ${sum%% *}, expected $2)" >&2
    exit 1
  fi
  tar xjf "$tmp/got.tar.bz2" -C "$tmp"
  rm "$tmp/got.tar.bz2"
}

echo "downloading the engine, 23 MB..."
get "$from/$version/$engine.tar.bz2" "$engine_sum"
for lib in libsherpa-onnx-c-api.dylib libonnxruntime.dylib; do mv -f "$tmp/$engine/lib/$lib" "$data/lib/$lib"; done
cc -O2 -I"$tmp/$engine/include" -o "$tmp/roar-say" "$here/say.c" -L"$data/lib" -lsherpa-onnx-c-api \
  -Wl,-rpath,@executable_path/../lib -framework AudioToolbox -framework CoreFoundation

if [ -f "$data/voices/kokoro/model.onnx" ]; then
  echo "voices: $data/voices/kokoro"
else
  echo "downloading the voices, 350 MB..."
  get "$from/tts-models/$model.tar.bz2" "$model_sum"
  mkdir "$tmp/kokoro"
  for file in model.onnx voices.bin tokens.txt lexicon-us-en.txt espeak-ng-data LICENSE; do
    mv "$tmp/$model/$file" "$tmp/kokoro/"
  done
  rm -rf "$data/voices/kokoro" # only ever half of one
  mv "$tmp/kokoro" "$data/voices/kokoro"
  echo "voices: $data/voices/kokoro"
fi
mv -f "$tmp/roar-say" "$data/bin/roar-say"

# Does it work here?
echo "Hello." > "$tmp/hello.txt"
mkdir -p "$tmp/state/roar"
if ! printf '%s\tHello.\n' "$tmp/hello.aiff" |
  ROAR_SAY_IDLE=1 XDG_STATE_HOME="$tmp/state" "$data/bin/roar-say" -v heart --lines ||
  [ ! -s "$tmp/hello.aiff" ]; then
  echo "the voice doesn't work on this Mac" >&2
  exit 1
fi
echo "ready: pick Heart in Roar: Choose Voice…"
