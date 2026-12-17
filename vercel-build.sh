#!/usr/bin/env bash
set -euo pipefail

# Run from the project root (the directory containing this script).
cd "$(dirname "$0")"

FLUTTER_SDK="$HOME/flutter"

# Install Flutter SDK if it is not already available (Vercel build image).
if [ ! -d "$FLUTTER_SDK" ]; then
  git clone https://github.com/flutter/flutter.git --depth 1 -b stable "$FLUTTER_SDK"
fi

export PATH="$FLUTTER_SDK/bin:$PATH"

flutter --version
flutter config --enable-web --no-analytics
flutter pub get
flutter build web --release
