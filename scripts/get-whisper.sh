#!/bin/sh
# Sets up rex-voice's Talk: whisper.cpp's whisper-cli, a Whisper model and, on
# a Mac, a small recorder (rec.c), all in rex-voice's data folder. Nothing goes
# anywhere else, so deleting that folder takes it all away again:
#
#   ~/.local/share/rex-voice/bin/whisper-cli
#   ~/.local/share/rex-voice/bin/rex-voice-rec
#   ~/.local/share/rex-voice/models/ggml-<model>.bin
#
#   sh scripts/get-whisper.sh [model]
#
# model: small.en-q5_1 (the default, 190 MB, close to cloud dictation),
# base.en-q5_1 (60 MB, faster, more mistakes), large-v3-turbo-q5_0 (550 MB,
# best, and fast only on Apple silicon), or any other ggml model's name.
#
# A whisper-cli already on PATH (brew install whisper-cpp) is used as it is.
# Otherwise it's built from whisper.cpp's source, which takes a minute or two
# and needs git, cmake and a C++ compiler (on a Mac: xcode-select --install).
# The model comes from huggingface.co/ggerganov/whisper.cpp and is checked
# against the SHA-256 Hugging Face gives for it.

set -eu
model=${1:-small.en-q5_1}
version=v1.9.6
data=${XDG_DATA_HOME:-$HOME/.local/share}/rex-voice
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$data/bin" "$data/models"

# the recorder ----------------------------------------------------------------
# Linux records with ffmpeg, SoX or arecord.

if [ "$(uname -s)" = Darwin ]; then
  if ! command -v cc >/dev/null 2>&1; then
    echo "building the recorder needs a C compiler: xcode-select --install" >&2
    exit 1
  fi
  cc -O2 -o "$data/bin/rex-voice-rec.new" "$here/rec.c" \
    -framework AudioToolbox -framework CoreAudio -framework CoreFoundation
  mv -f "$data/bin/rex-voice-rec.new" "$data/bin/rex-voice-rec" # one may be running
  echo "recorder: $data/bin/rex-voice-rec"
fi

# whisper-cli ---------------------------------------------------------------

if [ -x "$data/bin/whisper-cli" ]; then
  echo "whisper-cli: $data/bin/whisper-cli"
elif command -v whisper-cli >/dev/null 2>&1; then
  echo "whisper-cli: $(command -v whisper-cli)"
else
  for tool in git cmake c++; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      echo "building whisper.cpp needs $tool" >&2
      exit 1
    fi
  done
  src=$(mktemp -d "${TMPDIR:-/tmp}/whisper.XXXXXX")
  trap 'rm -rf "$src"' EXIT
  echo "building whisper.cpp $version, a minute or two..."
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$version" https://github.com/ggml-org/whisper.cpp "$src/whisper.cpp"
  flags="-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DGGML_OPENMP=OFF"
  # On an Intel Mac whisper runs several times faster on the CPU than the GPU.
  if [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = x86_64 ]; then
    flags="$flags -DGGML_METAL=OFF"
  fi
  # shellcheck disable=SC2086
  if ! cmake -S "$src/whisper.cpp" -B "$src/build" $flags >"$src/cmake.log" 2>&1; then
    tail -20 "$src/cmake.log" >&2
    exit 1
  fi
  jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
  if ! cmake --build "$src/build" -j "$jobs" --target whisper-cli >"$src/build.log" 2>&1; then
    tail -20 "$src/build.log" >&2
    exit 1
  fi
  cp "$src/build/bin/whisper-cli" "$data/bin/whisper-cli"
  echo "whisper-cli: $data/bin/whisper-cli"
fi

# the model -----------------------------------------------------------------

case "$model" in ggml-*) ;; *) model="ggml-$model" ;; esac
case "$model" in *.bin) ;; *) model="$model.bin" ;; esac
dest="$data/models/$model"
if [ -f "$dest" ]; then
  echo "model: $dest"
else
  url="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$model"
  # Hugging Face gives a large file's SHA-256 as its linked ETag.
  want=$(curl -fsI "$url" | tr -d '\r' |
    sed -n 's/^[Xx]-[Ll]inked-[Ee][Tt]ag: *"\{0,1\}\([0-9a-f]\{64\}\)"\{0,1\} *$/\1/p' | tail -1)
  if [ -z "$want" ]; then
    echo "no model named $model at huggingface.co/ggerganov/whisper.cpp" >&2
    exit 1
  fi
  echo "downloading $model..."
  curl -fL --progress-bar -o "$dest.part" "$url"
  if command -v shasum >/dev/null 2>&1; then got=$(shasum -a 256 "$dest.part"); else got=$(sha256sum "$dest.part"); fi
  got=${got%% *}
  if [ "$got" != "$want" ]; then
    rm -f "$dest.part"
    echo "$model didn't download intact (SHA-256 $got, expected $want)" >&2
    exit 1
  fi
  mv "$dest.part" "$dest"
  echo "model: $dest"
fi

echo "ready: Voice: Talk to Pane… now writes down what you say"
