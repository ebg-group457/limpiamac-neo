#!/bin/bash
# Empaqueta LimpiaMac Neo para un GitHub Release.
# Uso:
#   ./scripts/package_release.sh 1.1.0
#   APP_BUILD=3 ./scripts/package_release.sh v1.2.0
# Genera LimpiaMacNeo-arm64.zip en la raíz del proyecto.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="LimpiaMac Neo"
EXEC_NAME="LimpiaMacNeo"
ZIP_NAME="LimpiaMacNeo-arm64.zip"

VERSION="${1:-1.1.0}"
VERSION="${VERSION#v}"
VERSION="${VERSION#V}"
BUILD="${APP_BUILD:-2}"

if [[ -z "$VERSION" ]]; then
  echo "La versión está vacía."
  exit 1
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Este script solo funciona en macOS."
  exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
  echo "No se encontró Swift. Instala las Command Line Tools con: xcode-select --install"
  exit 1
fi

echo "== Empaquetando LimpiaMac Neo v$VERSION (build $BUILD) =="
cd "$ROOT"

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
BIN="$BIN_DIR/$EXEC_NAME"
if [[ ! -x "$BIN" ]]; then
  echo "No se encontró el ejecutable compilado."
  exit 1
fi

STAGE="$ROOT/.build/release-paquete"
APP="$STAGE/$APP_NAME.app"
rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXEC_NAME"
chmod +x "$APP/Contents/MacOS/$EXEC_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>es</string>
    <key>CFBundleDisplayName</key>
    <string>LimpiaMac Neo</string>
    <key>CFBundleExecutable</key>
    <string>LimpiaMacNeo</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.limpiamac.neo</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>LimpiaMac Neo</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>LimpiaMac Neo</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

ICON_SRC="$ROOT/Assets/AppIcon.png"
if [[ -f "$ICON_SRC" ]]; then
  ICONSET="$STAGE/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET"
else
  echo "Aviso: no se encontró Assets/AppIcon.png; se usará el ícono genérico."
fi

codesign --force --deep --sign - "$APP"
echo "App firmada (ad-hoc)."

rm -f "$ROOT/$ZIP_NAME"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ROOT/$ZIP_NAME"

echo "Listo: $ROOT/$ZIP_NAME"
