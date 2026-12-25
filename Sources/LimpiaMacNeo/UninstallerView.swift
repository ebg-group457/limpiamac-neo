import SwiftUI
import AppKit

struct UninstallerView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var model = UninstallerViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                ModuleHeader(
                    title: "Desinstalador desde raíz",
                    subtitle: "Elige una app y revisa todos sus archivos en Library antes de enviarlos juntos a la Papelera.",
                    symbol: "trash.slash"
                )
                Button {
                    model.loadApps()
                } label: {
                    Label("Actualizar", systemImage: "arrow.clockwise")
                }
                Button {
                    if let url = Panels.chooseApp() {
                        model.addApp(at: url)
                    }
                } label: {
                    Label("Elegir otra app…", systemImage: "folder.badge.plus")
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            HSplitView {
                appList
                    .frame(minWidth: 280, idealWidth: 330, maxWidth: 440)
                detail
                    .frame(minWidth: 420, maxWidth: .infinity)
            }
        }
        .onAppear {
            if model.apps.isEmpty { model.loadApps() }
            consumePending()
        }
        .onChange(of: appState.pendingUninstallApp) { _ in
            consumePending()
        }
        .onChange(of: model.apps.count) { _ in
            consumePending()
        }
        .sheet(isPresented: $model.showPreview) {
            TrashPreviewSheet(
                title: "Vista previa: desinstalar " + (model.selectedApp?.name ?? "la app"),
                entries: model.trashEntries(),
                note: "Si la app está abierta, ciérrala antes de continuar."
            ) { report in
                model.applyReport(report)
            }
        }
    }

    private func consumePending() {
        guard let url = appState.pendingUninstallApp else { return }
        guard !model.apps.isEmpty || !model.isLoadingApps else { return }
        appState.pendingUninstallApp = nil
        model.addApp(at: url)
    }

    private var appList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Buscar app o identificador", text: $model.searchText)
                    .textFieldStyle(.plain)
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .padding(10)

            if model.isLoadingApps && model.apps.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Buscando apps…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Binding<String?>(
                    get: { model.selectedAppID },
                    set: { model.select(appID: $0) }
                )) {
                    ForEach(model.filteredApps) { app in
                        HStack(spacing: 10) {
                            AppIconView(url: app.url, size: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(app.name)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                    if app.isProtected {
                                        Image(systemName: "lock.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .help("App de Apple o del sistema: protegida")
                                    }
                                }
                                Text(app.bundleIdentifier ?? "Sin identificador")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(app.versionLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            SizeText(bytes: app.size)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .tag(app.id)
                    }
                }
                .listStyle(.inset)
            }

            HStack {
                Text("\(model.filteredApps.count) apps")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let app = model.selectedApp {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 14) {
                    AppIconView(url: app.url, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name)
                            .font(.system(.title2, design: .serif).weight(.semibold))
                        HStack(spacing: 8) {
                            Label(app.bundleIdentifier ?? "Sin identificador", systemImage: "number")
                                .textSelection(.enabled)
                            Text("·")
                            Text(app.versionLabel)
                            Text("·")
                            SizeText(bytes: app.size)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Text(app.url.path)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button {
                        AppScanner.revealInFinder([app.url])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .help("Mostrar en Finder")
                }
                .padding(16)

                Divider()

                if model.isScanningRelated {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Buscando archivos asociados en Library…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    if !model.relatedMessage.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: app.isProtected ? "lock.shield" : "info.circle")
                                .foregroundStyle(app.isProtected ? Theme.warning : Theme.kraft)
                            Text(model.relatedMessage)
                                .font(.callout)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }

                    relatedTable

                    Divider()
                    footer(app: app)
                }
            }
        } else {
            EmptyStateView(
                symbol: "cursorarrow.click.2",
                title: "Elige una app",
                message: "Selecciona una app de la lista o usa «Elegir otra app…» para buscar cualquier archivo .app. Aquí verás todos sus archivos asociados."
            )
        }
    }

    private var relatedTable: some View {
        Table(model.related) {
            TableColumn("") { item in
                Toggle("", isOn: Binding(
                    get: { item.isSelected },
                    set: { model.setSelected(item.id, $0) }
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(item.isProtected)
            }
            .width(28)

            TableColumn("Elemento") { item in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                        .resizable()
                        .frame(width: 18, height: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                            .lineLimit(1)
                        Text(item.url.path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(item.url.path)
                    }
                }
                .contextMenu {
                    Button("Mostrar en Finder") { AppScanner.revealInFinder([item.url]) }
                }
            }
            .width(min: 220, ideal: 340)

            TableColumn("Categoría") { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.category.rawValue)
                    Text(item.location)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .width(min: 120, ideal: 170)

            TableColumn("Coincidencia") { item in
                CategoryBadge(
                    text: item.match.rawValue,
                    color: item.match == .appName ? Theme.warning : Theme.olive
                )
                .help(item.match == .appName ? "Coincide por el nombre de la app. Revísalo antes de marcarlo." : "Coincide por el identificador de la app.")
            }
            .width(min: 110, ideal: 140)

            TableColumn("Tamaño") { item in
                Text(Fmt.bytes(item.size))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 90)
        }
    }

    private func footer(app: InstalledApp) -> some View {
        HStack(spacing: 10) {
            Button("Marcar todo") { model.selectAll(true) }
                .disabled(app.isProtected)
            Button("Desmarcar todo") { model.selectAll(false) }
                .disabled(app.isProtected)
            Text(model.selectionSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: 280, alignment: .leading)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(model.selectedItems.count) marcados")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(Fmt.bytes(model.selectedBytes))
                    .font(.headline)
                    .monospacedDigit()
            }
            Button {
                model.showPreview = true
            } label: {
                Label("Enviar marcados a la Papelera", systemImage: "trash")
            }
            .disabled(model.selectedItems.isEmpty || app.isProtected)
            Button {
                model.selectSafeItems()
                model.showPreview = true
            } label: {
                Label("Desinstalar todo", systemImage: "trash.slash")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.safeItems.isEmpty || app.isProtected || model.isScanningRelated)
            .help("Marca la app y todos sus residuos seguros y abre la confirmación.")
        }
        .padding(12)
    }
}
