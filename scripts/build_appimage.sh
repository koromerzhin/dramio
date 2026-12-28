#!/usr/bin/env bash
# Construit la version Linux release et la package en AppImage.
# Prérequis : flutter, libmpv-dev, libwebkit2gtk-4.1-dev, curl.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  flutter build linux --release
fi

BUNDLE="$ROOT/build/linux/x64/release/bundle"
APPDIR="$ROOT/build/appimage/AppDir"
OUT="$ROOT/build/dramio-linux-x86_64.AppImage"

rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib"
cp -a "$BUNDLE/." "$APPDIR/usr/bin/"

# Embarque libmpv (les autres bibliothèques système sont résolues via LD_LIBRARY_PATH).
MPV_LIB="$(ldconfig -p | grep 'libmpv\.so\.2 ' | head -1 | awk '{print $NF}')"
if [[ -n "$MPV_LIB" ]]; then
  cp -L "$MPV_LIB" "$APPDIR/usr/lib/libmpv.so.2"
fi

cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/bash
HERE="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="$HERE/usr/lib:$HERE/usr/bin/lib:${LD_LIBRARY_PATH:-}"
exec "$HERE/usr/bin/dramio" "$@"
EOF
chmod +x "$APPDIR/AppRun"

cat > "$APPDIR/dramio.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Dramio
Exec=dramio
Icon=dramio
Categories=Video;Player;
Terminal=false
EOF

cp "$ROOT/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" "$APPDIR/dramio.png"

APPIMAGETOOL="${APPIMAGETOOL:-/tmp/appimagetool-x86_64.AppImage}"
if [[ ! -x "$APPIMAGETOOL" ]]; then
  curl -fL --retry 3 "https://github.com/AppImage/AppImageKit/releases/download/continuous/appimagetool-x86_64.AppImage" -o "$APPIMAGETOOL"
  chmod +x "$APPIMAGETOOL"
fi

ARCH=x86_64 "$APPIMAGETOOL" --appimage-extract-and-run "$APPDIR" "$OUT"
chmod +x "$OUT"
echo "AppImage créé : $OUT"
