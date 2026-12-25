#!/bin/bash
set -u
cd "$(dirname "$0")"

clear
echo "=========================================="
echo "      Instalador de LimpiaMac Neo         "
echo "=========================================="
echo ""

# Si faltan las herramientas de compilación de Apple, lanzar el instalador oficial
if ! xcode-select -p >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "Tu Mac necesita las herramientas gratuitas de Apple (Command Line Tools)"
  echo "para compilar la app por primera vez."
  echo ""
  echo "Abriendo la ventana de instalación de Apple..."
  xcode-select --install 2>/dev/null || true
  echo ""
  echo "1. Dale clic a 'Instalar' en la ventana que acaba de salir."
  echo "2. Cuando termine, vuelve a darle doble clic a 'Instalar LimpiaMac Neo.command'."
  echo ""
  read -r -p "Presiona Enter para cerrar esta ventana..." _
  exit 0
fi

chmod +x ./instalar.sh
./instalar.sh --abrir
STATUS=$?

echo ""
if [[ "$STATUS" -eq 0 ]]; then
  echo "¡Instalación completa! LimpiaMac Neo ya quedó en Aplicaciones."
else
  echo "Hubo un error durante la instalación (código $STATUS)."
  echo "Puedes copiar este texto y enviárselo a Jacobo para corregirlo de una."
fi
echo ""
read -r -p "Presiona Enter para cerrar esta ventana..." _
