#!/bin/bash
# LimpiaMac Neo - compila e instala la app nativa en este Mac.
# Uso:
#   ./instalar.sh               compila para el procesador de este Mac (arm64 en MacBook Neo)
#   ./instalar.sh --universal   compila binario universal (arm64 + x86_64)
#   ./instalar.sh --abrir       abre la app al terminar sin preguntar
#   ./instalar.sh --no-abrir    no pregunta ni abre la app

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="LimpiaMac Neo"
EXEC_NAME="LimpiaMacNeo"
UNIVERSAL=0
OPEN_MODE="ask"

for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    --abrir) OPEN_MODE="yes" ;;
    --no-abrir) OPEN_MODE="no" ;;
    -h|--help)
      sed -n '2,7p' "$0"
      exit 0
      ;;
    *)
      echo "Opción desconocida: $arg"
      exit 1
      ;;
  esac
done

echo "== LimpiaMac Neo: instalación =="

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Este instalador solo funciona en macOS. Ejecútalo en tu MacBook Neo."
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "No se encontró Swift. Instala las Command Line Tools de Apple con:"
  echo "  xcode-select --install"
  echo "Cuando termine, vuelve a ejecutar ./instalar.sh"
  exit 1
fi

echo "Swift encontrado: $(swift --version 2>/dev/null | head -n 1)"
echo "macOS $(sw_vers -productVersion) · arquitectura $(uname -m)"

cd "$ROOT"

BUILD_ARGS=(-c release)
if [[ "$UNIVERSAL" == "1" ]]; then
  echo "Compilando versión universal (arm64 + x86_64)…"
  BUILD_ARGS+=(--arch arm64 --arch x86_64)
else
  echo "Compilando versión release para $(uname -m)…"
fi

swift build "${BUILD_ARGS[@]}"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BIN="$BIN_DIR/$EXEC_NAME"
if [[ ! -x "$BIN" ]]; then
  for c in "$ROOT/.build/release/$EXEC_NAME" "$ROOT/.build/apple/Products/Release/$EXEC_NAME"; do
    if [[ -x "$c" ]]; then BIN="$c"; break; fi
  done
fi
if [[ ! -x "$BIN" ]]; then
  echo "No se encontró el ejecutable compilado."
  exit 1
fi
echo "Ejecutable: $BIN"
if command -v lipo >/dev/null 2>&1; then
  lipo -info "$BIN" || true
fi

# ---- Armar el bundle .app ----
STAGE="$ROOT/.build/paquete"
APP="$STAGE/$APP_NAME.app"
rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXEC_NAME"
chmod +x "$APP/Contents/MacOS/$EXEC_NAME"

cat > "$APP/Contents/Info.plist" <<'PLIST'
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
    <string>__APP_VERSION__</string>
    <key>CFBundleVersion</key>
    <string>__APP_BUILD__</string>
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

# Versión configurable: APP_VERSION=1.2.0 APP_BUILD=3 ./instalar.sh
/usr/bin/sed -i '' -e "s/__APP_VERSION__/${APP_VERSION:-1.1.0}/" -e "s/__APP_BUILD__/${APP_BUILD:-2}/" "$APP/Contents/Info.plist"

printf 'APPL????' > "$APP/Contents/PkgInfo"

# ---- Ícono ----
ICON_SRC="$ROOT/Assets/AppIcon.png"
if [[ -f "$ICON_SRC" ]] && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
  ICONSET="$STAGE/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  if iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"; then
    echo "Ícono generado."
  else
    echo "Aviso: no se pudo generar el ícono; la app usará el ícono genérico."
  fi
  rm -rf "$ICONSET"
else
  echo "Aviso: no se encontró Assets/AppIcon.png o faltan sips/iconutil; se usará el ícono genérico."
fi

# ---- Firma ad-hoc ----
if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP"
  echo "App firmada (ad-hoc)."
fi

# ---- Instalar ----
DEST_DIR="/Applications"
if [[ ! -w "$DEST_DIR" ]]; then
  DEST_DIR="$HOME/Applications"
  mkdir -p "$DEST_DIR"
  echo "No hay permiso para escribir en /Applications; se instalará en $DEST_DIR."
fi
DEST="$DEST_DIR/$APP_NAME.app"

if [[ -d "$DEST" ]]; then
  echo "Ya existe una versión anterior en $DEST; se reemplaza."
  rm -rf "$DEST"
fi

if ! ditto "$APP" "$DEST" 2>/dev/null; then
  DEST_DIR="$HOME/Applications"
  mkdir -p "$DEST_DIR"
  DEST="$DEST_DIR/$APP_NAME.app"
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
fi

# Quitar la marca de cuarentena si existe, para que macOS la abra sin bloqueos.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

echo ""
echo "Listo: $DEST"
echo "La primera vez, dale Acceso total al disco desde la guía que aparece dentro de la app."

if [[ "$OPEN_MODE" == "yes" ]]; then
  open "$DEST"
elif [[ "$OPEN_MODE" == "ask" && -t 0 ]]; then
  read -r -p "¿Abrir LimpiaMac Neo ahora? [S/n] " answer || answer="n"
  case "$answer" in
    n|N|no|No|NO) echo "Puedes abrirla desde $DEST_DIR." ;;
    *) open "$DEST" ;;
  esac
fi
