# LimpiaMac Neo

App nativa de macOS (Swift / SwiftUI) para mantener limpio tu MacBook Neo (Apple Silicon).
Interfaz en español, con cuatro herramientas en una ventana normal de macOS.

Versión 1.0 · Requiere macOS 13 Ventura o superior · Compila de forma nativa para arm64.

## Qué hace

1. **Desinstalador desde raíz**
   Lista las apps de `/Applications` y `~/Applications` con su ícono, nombre, versión, identificador (`CFBundleIdentifier` leído del `Info.plist`) y tamaño. También puedes elegir cualquier otro `.app` con «Elegir otra app…» y buscar por nombre o identificador.
   Al elegir una app, busca sus archivos en `~/Library` y `/Library`: Application Support, Caches, Preferences (incluye ByHost), Containers, Group Containers, Logs, Saved Application State, LaunchAgents, LaunchDaemons, WebKit, HTTPStorages, Cookies y Application Scripts.
   Empareja por identificador exacto (y contenedores de grupo que contienen el identificador). Las coincidencias por nombre de la app solo se usan cuando el nombre es distintivo y no lo usa otra app, y vienen **desmarcadas** para que las revises.
   Puedes marcar o desmarcar cada elemento y enviarlos todos juntos a la Papelera después de ver la vista previa.
   Las apps de Apple o dentro de `/System` aparecen con candado y no se pueden desinstalar.

2. **Residuos huérfanos**
   Escanea `~/Library` (y, si marcas la opción, `/Library`) buscando restos de apps que ya no están instaladas. Compara contra las apps de `/Applications`, `~/Applications`, `/System/Applications`, `/System/Library/CoreServices`, los componentes dentro de esas apps y lo que Launch Services todavía reconoce como instalado.
   Siempre excluye `com.apple.*`, `apple.*`, `group.com.apple.*` y carpetas del sistema o de datos personales (CloudDocs, Keychains, MobileSync, Metadata, CoreData, CrashReporter, DiagnosticReports, AddressBook, Calendars, Mail, Messages, Safari, Finder, Dock, WindowServer, iCloud, SyncedPreferences, Biome, Suggestions, entre otras).
   Agrupa los restos por identificador huérfano y muestra ruta, categoría, tamaño y fecha de modificación. Los restos detectados solo por nombre vienen desmarcados.

3. **Apps sin usar**
   Lista las apps instaladas con la fecha de último uso según Spotlight (`kMDItemLastUsedDate`) y su peso, calculado en segundo plano.
   Filtros: **+3 meses**, **+6 meses**, **+12 meses**, **Nunca abierta / sin fecha** y **Todas**. Orden por peso o por tiempo sin usar.
   En el menú de cada app: Mostrar en Finder, Abrir en el Desinstalador desde raíz (para quitar la app y sus residuos juntos) o Enviar a la Papelera con vista previa.

4. **Archivos duplicados**
   Accesos rápidos a Descargas, Documentos y Escritorio, más «Agregar carpeta…» para cualquier otra carpeta.
   Escaneo en dos fases, con progreso y botón para cancelar:
   1. Agrupa por tamaño exacto en bytes. Ignora archivos de 0 bytes, enlaces simbólicos, `.DS_Store` y paquetes como `.app`, `.bundle` o `.photoslibrary`.
   2. Calcula SHA-256 por streaming (bloques de 64 KB) solo entre archivos del mismo tamaño.
   Muestra cada grupo con rutas, tamaños y fechas. Selección inteligente: **Dejar el más antiguo**, **Dejar el más reciente** y **Limpiar selección**. Siempre queda al menos una copia sin marcar en cada grupo.

## Seguridad

- **Nada se borra de forma definitiva.** Toda eliminación pasa por `TrashService`, que usa `FileManager.default.trashItem(at:resultingItemURL:)`. Lo que quites queda en la Papelera de macOS y se puede recuperar mientras no la vacíes.
- **Vista previa obligatoria.** Antes de mover algo a la Papelera se muestra la lista de rutas exactas, el tamaño de cada una, el total y el aviso de que irá a la Papelera.
- Si algún elemento (por ejemplo en `/Library`) no se puede mover por permisos, el resumen dice cuántos fueron a la Papelera y cuáles requieren permisos, con el botón **Mostrar en Finder**.
- La app bloquea rutas principales como `/`, `/System`, `/Library`, tu carpeta de usuario, `~/Library`, las carpetas de Library y cualquier cosa de Apple.

## Acceso total al disco

macOS protege algunas carpetas de Library. Para que el escaneo sea completo:

1. Abre la app. Si falta el permiso, aparece un aviso arriba con **Cómo activarlo**.
2. Pulsa **Abrir Ajustes del Sistema** (abre Privacidad y seguridad › Acceso total al disco).
3. Activa **LimpiaMac Neo**. Si no aparece, usa el botón **+**, entra a Aplicaciones y elígelo.
4. Si macOS lo pide, cierra y vuelve a abrir la app. Luego pulsa **Volver a comprobar**.

## Instalar en el MacBook Neo

1. Copia la carpeta `mac-cleaner-neo` a tu Mac (por ejemplo a Descargas o Documentos).
2. Si nunca has instalado las herramientas de desarrollo, ejecuta en Terminal:
   ```bash
   xcode-select --install
   ```
3. En Terminal, entra a la carpeta y ejecuta el instalador:
   ```bash
   cd ~/Downloads/mac-cleaner-neo
   ./instalar.sh
   ```

El instalador verifica que estás en macOS y que Swift está disponible, compila con `swift build -c release` (arm64 nativo en el MacBook Neo), arma `LimpiaMac Neo.app` con su ícono (`sips` + `iconutil`), la firma ad-hoc y la copia a `/Applications/LimpiaMac Neo.app`. Si no tienes permiso para escribir en `/Applications`, la instala en `~/Applications`. Al final pregunta si quieres abrirla.

Opciones:

```bash
./instalar.sh --universal   # binario universal arm64 + x86_64
./instalar.sh --abrir       # abre la app al terminar sin preguntar
./instalar.sh --no-abrir    # no abre la app ni pregunta
```

Si macOS dice que no puede verificar la app, haz clic derecho sobre ella en Aplicaciones y elige **Abrir**.

## Probar

Compilar y correr las pruebas:

```bash
cd ~/Downloads/mac-cleaner-neo
swift build
swift test
swift run LimpiaMacNeo
```

Las pruebas revisan la detección de identificadores de Apple, las coincidencias del desinstalador, la extracción de identificadores huérfanos, el SHA-256, que siempre se conserve una copia en cada grupo de duplicados y que las rutas protegidas no se puedan enviar a la Papelera.

Guía de prueba manual (mejor con apps de prueba, no con apps que uses):

1. **Desinstalador:** elige una app de terceros. Revisa que aparezcan sus archivos de Library con ruta, categoría y tamaño. Desmarca alguno, pulsa «Vista previa y enviar a la Papelera», revisa la lista y confirma. Abre la Papelera y comprueba que todo está allí y se puede devolver con «Devolver».
2. **Residuos huérfanos:** pulsa «Escanear». Verifica que no aparezca nada que empiece por `com.apple` ni carpetas como Keychains, Mail o Safari. Revisa cada grupo antes de marcar.
3. **Apps sin usar:** cambia los filtros y el orden. Usa «Mostrar en Finder» y «Abrir en el Desinstalador desde raíz» desde el menú de una app.
4. **Archivos duplicados:** crea una carpeta de prueba con dos copias iguales de un archivo y otra distinta. Agrégala, escanea y prueba «Dejar el más antiguo» y «Dejar el más reciente». Intenta marcar todas las copias de un grupo: la app no lo permite.
5. **Permisos:** abre la guía de Acceso total al disco y prueba «Volver a comprobar».

## Estructura

```
mac-cleaner-neo/
├── Package.swift
├── instalar.sh
├── README.md
├── Assets/
│   └── AppIcon.png
├── Sources/LimpiaMacNeo/
│   ├── LimpiaMacNeoApp.swift        App, estado compartido y tema
│   ├── ContentView.swift            Barra lateral y componentes comunes
│   ├── Models.swift                 Modelos, formato y cancelación
│   ├── SafetyRules.swift            Exclusiones y rutas protegidas
│   ├── FileInfo.swift               Tamaños, fechas y lectura de Info.plist
│   ├── AppScanner.swift             Apps instaladas, Spotlight y inventario
│   ├── RelatedFilesScanner.swift    Archivos asociados a una app
│   ├── OrphanScanner.swift          Residuos huérfanos
│   ├── DuplicateScanner.swift       Duplicados por tamaño + SHA-256
│   ├── TrashService.swift           Papelera y detector de Acceso total al disco
│   ├── TrashPreviewSheet.swift      Vista previa y resumen
│   ├── FullDiskAccessGuide.swift    Aviso y guía de permisos
│   ├── UninstallerView.swift        Módulo 1
│   ├── UninstallerViewModel.swift
│   ├── OrphansView.swift            Módulo 2
│   ├── UnusedAppsView.swift         Módulo 3
│   └── DuplicatesView.swift         Módulo 4
└── Tests/LimpiaMacNeoTests/
    └── LimpiaMacNeoTests.swift
```
