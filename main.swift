// Dockfold — agrupa varias apps en un único icono del Dock.
// Al hacer clic en el icono, las apps se despliegan en abanico vertical
// (como la pila de Descargas). Los grupos aparecen dentro del abanico.

import AppKit
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Modelo

struct AppItem: Identifiable, Hashable {
    let path: String
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
    var name: String {
        let d = FileManager.default.displayName(atPath: path)
        return d.hasSuffix(".app") ? String(d.dropLast(4)) : d
    }
    var icon: NSImage { NSWorkspace.shared.icon(forFile: path) }
}

/// Grupo de apps que se muestra como una "carpeta" dentro del abanico.
struct StackGroup: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var paths: [String] = []
    var apps: [AppItem] { paths.map(AppItem.init(path:)) }
}

final class Store: ObservableObject {
    static let shared = Store()

    /// Apps sueltas (nivel principal del abanico).
    @Published var apps: [AppItem] {
        didSet { UserDefaults.standard.set(apps.map(\.path), forKey: "apps") }
    }
    @Published var groups: [StackGroup] {
        didSet {
            if let d = try? JSONEncoder().encode(groups) { UserDefaults.standard.set(d, forKey: "groups") }
        }
    }

    var isEmpty: Bool { apps.isEmpty && groups.isEmpty }

    private init() {
        apps = (UserDefaults.standard.stringArray(forKey: "apps") ?? []).map(AppItem.init(path:))
        groups = UserDefaults.standard.data(forKey: "groups")
            .flatMap { try? JSONDecoder().decode([StackGroup].self, from: $0) } ?? []
    }

    func group(_ id: UUID?) -> StackGroup? { id.flatMap { id in groups.first { $0.id == id } } }

    /// Apps del nivel principal (nil) o de un grupo.
    func apps(in g: UUID?) -> [AppItem] { g == nil ? apps : (group(g)?.apps ?? []) }

    func setApps(_ list: [AppItem], in g: UUID?) {
        if let g {
            if let i = groups.firstIndex(where: { $0.id == g }) { groups[i].paths = list.map(\.path) }
        } else {
            apps = list
        }
    }

    func add(_ urls: [URL], to g: UUID? = nil) {
        var list = apps(in: g)
        for u in urls where u.pathExtension == "app" && u.path != Bundle.main.bundlePath {
            if !list.contains(where: { $0.path == u.path }) { list.append(AppItem(path: u.path)) }
        }
        if list != apps(in: g) { setApps(list, in: g) }
    }

    @discardableResult
    func createGroup() -> UUID {
        var name = "New Group", n = 2
        while groups.contains(where: { $0.name == name }) { name = "New Group \(n)"; n += 1 }
        let g = StackGroup(name: name)
        groups.append(g)
        return g.id
    }

    func rename(_ id: UUID, to name: String) {
        if let i = groups.firstIndex(where: { $0.id == id }) { groups[i].name = name }
    }

    func deleteGroup(_ id: UUID) { groups.removeAll { $0.id == id } }

    /// Mueve apps (de otro nivel, del mismo o desde el Finder) al nivel principal (nil)
    /// o a un grupo. Se insertan antes de `before` (ruta de una app) o al final.
    func move(_ urls: [URL], to g: UUID?, before: String? = nil) {
        let paths = urls.filter { $0.pathExtension == "app" && $0.path != Bundle.main.bundlePath }.map(\.path)
        guard !paths.isEmpty, before.map({ !paths.contains($0) }) ?? true else { return }
        var root = apps.map(\.path).filter { !paths.contains($0) }
        var gs = groups
        for i in gs.indices { gs[i].paths.removeAll { paths.contains($0) } }
        func insert(into list: inout [String]) {
            let at = before.flatMap { b in list.firstIndex(of: b) } ?? list.count
            list.insert(contentsOf: paths, at: at)
        }
        if let g, let gi = gs.firstIndex(where: { $0.id == g }) {
            insert(into: &gs[gi].paths)
        } else {
            insert(into: &root)
        }
        apps = root.map(AppItem.init(path:))
        groups = gs
    }
}

/// Lee las URLs de archivo de un drop y las entrega en el hilo principal.
func loadFileURLs(_ providers: [NSItemProvider], _ done: @escaping ([URL]) -> Void) {
    let lock = NSLock()
    var urls: [URL] = []
    let group = DispatchGroup()
    for p in providers {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            if let url { lock.lock(); urls.append(url); lock.unlock() }
            group.leave()
        }
    }
    group.notify(queue: .main) { done(urls) }
}

/// Pie de Settings: "Created by <creador> | Version x (build)".
/// El creador es un enlace (DFCreatorURL) que se oscurece al pasar el ratón.
struct AboutFooter: View {
    @State private var hover = false

    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }
    private var versionText: String {
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0"
        if let build = info["CFBundleVersion"] as? String { return "Version \(version) (\(build))" }
        return "Version \(version)"
    }

    var body: some View {
        HStack(spacing: 4) {
            if let creator = info["DFCreator"] as? String, !creator.isEmpty {
                Text("Created by")
                if let s = info["DFCreatorURL"] as? String, let url = URL(string: s) {
                    Text(creator)
                        .foregroundStyle(hover ? UI.foreground : UI.mutedFg)
                        .underline(hover)
                        .onHover { inside in
                            hover = inside
                            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                        }
                        .onTapGesture { NSWorkspace.shared.open(url) }
                        .help(s)
                } else {
                    Text(creator)
                }
                Text("|")
            }
            Text(versionText)
        }
        .font(.system(size: 12))
        .foregroundStyle(UI.mutedFg)
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

var groupName: String {
    (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
        ?? (Bundle.main.infoDictionary?["CFBundleName"] as? String) ?? "Dockfold"
}

// MARK: - Iconos

/// Icono del Dock: rejilla de las primeras apps del grupo sobre una base translúcida.
func makeStackIcon(_ apps: [AppItem]) -> NSImage {
    NSImage(size: NSSize(width: 512, height: 512), flipped: true) { rect in
        let base = rect.insetBy(dx: 44, dy: 44)
        let path = NSBezierPath(roundedRect: base, xRadius: 96, yRadius: 96)
        NSGradient(starting: NSColor(white: 0.17, alpha: 1),
                   ending: NSColor(white: 0.02, alpha: 1))?.draw(in: path, angle: 90)
        NSColor(white: 1, alpha: 0.14).setStroke()
        path.lineWidth = 3
        path.stroke()

        let icons = apps.prefix(9).map(\.icon)
        guard !icons.isEmpty else {
            drawGenericGlyph(in: base)
            return true
        }
        let cols = icons.count <= 4 ? 2 : 3
        let pad: CGFloat = cols == 2 ? 34 : 26
        let gap: CGFloat = cols == 2 ? 20 : 12
        let cell = (base.width - pad * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols)
        for (i, img) in icons.enumerated() {
            let r = CGFloat(i / cols), c = CGFloat(i % cols)
            let frame = NSRect(x: base.minX + pad + c * (cell + gap),
                               y: base.minY + pad + r * (cell + gap),
                               width: cell, height: cell)
            img.draw(in: frame)
        }
        return true
    }
}

func drawGenericGlyph(in r: NSRect) {
    // Tres rectángulos blancos apilados (los de detrás más altos, estrechos y grises)
    let w: CGFloat = 270, h: CGFloat = 180
    for i in (0..<3).reversed() {
        let inset = CGFloat(i) * 24
        let f = NSRect(x: r.midX - w / 2 + inset, y: r.minY + 164 - CGFloat(i) * 42,
                       width: w - inset * 2, height: h)
        // Contorno negro para separar cada rectángulo del de detrás
        NSColor.black.setFill()
        NSBezierPath(roundedRect: f.insetBy(dx: -7, dy: -7), xRadius: 45, yRadius: 45).fill()
        NSColor(white: 1 - CGFloat(i) * 0.28, alpha: 1).setFill()
        NSBezierPath(roundedRect: f, xRadius: 38, yRadius: 38).fill()
    }
}

// MARK: - Abanico

enum DockEdge { case bottom, left, right }

func currentDockEdge() -> DockEdge {
    switch UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") {
    case "left": return .left
    case "right": return .right
    default: return .bottom
    }
}

enum FanRow: Hashable {
    case app(AppItem)
    case group(StackGroup)
    case openAll
    case edit
    case back
    case startEditing        // pulsación larga en un icono
    case endEditing
    case remove(AppItem)     // pulsar la x de un icono

    /// Apps y grupos se muestran grandes; las acciones, pequeñas.
    var isBig: Bool {
        switch self {
        case .app, .group: return true
        default: return false
        }
    }
}

/// Celda del panel: icono + nombre.
struct StackCell: View {
    let row: FanRow
    var editing = false
    let onSelect: (FanRow) -> Void
    @State private var hover = false

    private var app: AppItem? { if case .app(let a) = row { return a } else { return nil } }

    var body: some View {
        VStack(spacing: 6) {
            icon
                .frame(width: 56, height: 56)
                .overlay(alignment: .topLeading) {
                    // x en un círculo negro para quitar la app de la lista
                    if editing, let a = app {
                        Button { onSelect(.remove(a)) } label: {
                            ZStack {
                                Circle().fill(Color.black)
                                Circle().stroke(Color.white, lineWidth: 1.5)
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: -8, y: -8)
                        .transition(.scale.combined(with: .opacity))
                        .help("Remove from Dockfold")
                    }
                }
            Text(name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(UI.foreground)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 4)
        }
        .frame(width: StackPanelView.cellW, height: StackPanelView.cellH)
        .background(RoundedRectangle(cornerRadius: 12).fill(UI.muted.opacity(hover && !editing ? 1 : 0)))
        .contentShape(Rectangle())
        // Clic: abrir (o salir del modo edición). Mantener pulsado: modo edición.
        .gesture(
            LongPressGesture(minimumDuration: 0.5)
                .onEnded { _ in if app != nil { onSelect(.startEditing) } }
                .exclusively(before: TapGesture().onEnded { onSelect(editing ? .endEditing : row) })
        )
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.2), value: hover)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: editing)
    }

    private var name: String {
        switch row {
        case .app(let a): return a.name
        case .group(let g): return g.name
        case .openAll: return "Open All"
        default: return ""
        }
    }

    @ViewBuilder private var icon: some View {
        switch row {
        case .app(let a):
            Image(nsImage: a.icon).resizable().interpolation(.high).opacity(a.exists ? 1 : 0.35)
        case .group(let g):
            Image(nsImage: makeStackIcon(g.apps)).resizable().interpolation(.high)
        case .openAll:
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(UI.muted)
                RoundedRectangle(cornerRadius: 13).strokeBorder(UI.border, lineWidth: 1)
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(UI.foreground)
            }
            .padding(4)
        default:
            EmptyView()
        }
    }
}

/// Icono "settings-2" de Lucide (https://lucide.dev/icons/settings-2), viewBox 24×24.
struct LucideSettings2: View {
    var size: CGFloat = 16
    var body: some View {
        let k = size / 24
        Path { p in
            p.move(to: CGPoint(x: 14 * k, y: 17 * k)); p.addLine(to: CGPoint(x: 5 * k, y: 17 * k))
            p.move(to: CGPoint(x: 19 * k, y: 7 * k)); p.addLine(to: CGPoint(x: 10 * k, y: 7 * k))
            p.addEllipse(in: CGRect(x: 14 * k, y: 14 * k, width: 6 * k, height: 6 * k))
            p.addEllipse(in: CGRect(x: 4 * k, y: 4 * k, width: 6 * k, height: 6 * k))
        }
        .stroke(style: StrokeStyle(lineWidth: 2 * k, lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size)
    }
}

/// Fila de grupo en el panel: nombre + chevron.
struct GroupListRow: View {
    let group: StackGroup
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Text(group.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(UI.foreground)
                .lineLimit(1)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(UI.mutedFg)
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover ? UI.muted : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hover = $0 }
    }
}

/// Flecha que apunta al icono del Dock.
struct Caret: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}

/// Panel blanco (estilo shadcn) con las apps en rejilla.
struct StackPanelView: View {
    let title: String
    let items: [FanRow]          // apps y grupos
    let inGroup: Bool
    let edge: DockEdge
    var caretOffset: CGFloat = 0 // desplazamiento horizontal de la flecha respecto al centro
    var editing = false          // modo edición: muestra la x en cada app
    let onSelect: (FanRow) -> Void

    static let cols = 4
    static let cellW: CGFloat = 92
    static let cellH: CGFloat = 96
    static let gap: CGFloat = 6
    static let pad: CGFloat = 12
    static let outer: CGFloat = 24      // margen para la sombra
    static let caretH: CGFloat = 9
    static let maxRows = 4
    static var cardWidth: CGFloat { CGFloat(cols) * cellW + CGFloat(cols - 1) * gap + pad * 2 }

    @State private var shown = false

    private var apps: [FanRow] { items.filter { if case .app = $0 { return true } else { return false } } }
    private var groups: [StackGroup] { items.compactMap { if case .group(let g) = $0 { return g } else { return nil } } }
    private var appCount: Int { apps.count }

    private var gridHeight: CGFloat {
        guard !apps.isEmpty else { return 110 }
        let rows = min(Self.maxRows, (apps.count + Self.cols - 1) / Self.cols)
        return CGFloat(rows) * Self.cellH + CGFloat(rows - 1) * Self.gap + Self.pad * 2
    }

    var body: some View {
        VStack(spacing: 0) {
            // Cabecera
            HStack(spacing: 4) {
                if inGroup {
                    Button { onSelect(.back) } label: {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(ShadButtonStyle(variant: .ghost, iconOnly: true))
                    .help("Back")
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(UI.foreground)
                    .lineLimit(1)
                Spacer()
                Button { onSelect(.edit) } label: { LucideSettings2(size: 16) }
                    .buttonStyle(ShadButtonStyle(variant: .ghost, iconOnly: true))
                    .help("Settings")
            }
            .padding(.leading, inGroup ? 8 : 16)
            .padding(.trailing, 8)
            .frame(height: 46)

            Rectangle().fill(UI.border).frame(height: 1)

            // Rejilla de apps (se oculta si en el nivel principal solo hay grupos)
            if !apps.isEmpty || groups.isEmpty {
            Group {
                if apps.isEmpty {
                    Text(inGroup ? "No apps in this group" : "No apps yet")
                        .font(.system(size: 12))
                        .foregroundStyle(UI.mutedFg)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cellW), spacing: Self.gap),
                                                 count: Self.cols),
                                  alignment: .leading, spacing: Self.gap) {
                            ForEach(apps, id: \.self) { StackCell(row: $0, editing: editing, onSelect: onSelect) }
                        }
                        .padding(Self.pad)
                    }
                }
            }
            .frame(height: gridHeight)

            // Bajo los iconos: "Done" (en modo edición, a la izquierda) y "Open All" (a la derecha)
            if appCount > 1 || editing {
                HStack {
                    if editing {
                        Button("Done") { onSelect(.endEditing) }
                            .buttonStyle(ShadButtonStyle(variant: .primary, compact: true))
                            .transition(.opacity)
                    }
                    Spacer()
                    if appCount > 1 {
                        Button("Open All") { onSelect(.openAll) }
                            .buttonStyle(ShadButtonStyle(variant: .outline, compact: true))
                    }
                }
                .padding(.horizontal, Self.pad)
                .padding(.bottom, Self.pad)
            }
            }

            // Bloque de grupos: solo el nombre y un chevron
            if !groups.isEmpty {
                if !apps.isEmpty { Rectangle().fill(UI.border).frame(height: 1) }
                VStack(spacing: 2) {
                    ForEach(groups) { g in
                        GroupListRow(group: g, action: { onSelect(.group(g)) })
                    }
                }
                .padding(6)
            }

        }
        .frame(width: Self.cardWidth)
        .background(
            RoundedRectangle(cornerRadius: 14).fill(UI.background)
                .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
        )
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(UI.border, lineWidth: 1))
        .overlay(alignment: .bottom) {
            if edge == .bottom {
                ZStack {
                    Caret().fill(UI.background)
                    Caret().stroke(UI.border, lineWidth: 1)
                }
                .frame(width: 20, height: Self.caretH)
                .offset(x: caretOffset, y: Self.caretH - 0.5)
            }
        }
        .scaleEffect(shown ? 1 : 0.94, anchor: .bottom)
        .opacity(shown ? 1 : 0)
        .padding(Self.outer)
        .onAppear { withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) { shown = true } }
    }
}

final class FanPanel: NSPanel {
    var onCancel: (() -> Void)?
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        isFloatingPanel = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

// MARK: - Settings (estilo shadcn/ui: paleta zinc, bordes finos, radio 8)

extension Color {
    /// Color que cambia entre modo claro y oscuro.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

extension NSColor {
    static func hex(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

enum UI {
    static let background = Color(light: .hex(0xffffff), dark: .hex(0x09090b))
    static let foreground = Color(light: .hex(0x09090b), dark: .hex(0xfafafa))
    static let muted      = Color(light: .hex(0xf4f4f5), dark: .hex(0x27272a))
    static let mutedFg    = Color(light: .hex(0x71717a), dark: .hex(0xa1a1aa))
    static let border     = Color(light: .hex(0xe4e4e7), dark: .hex(0x27272a))
    static let input      = Color(light: .hex(0xe4e4e7), dark: .hex(0x3f3f46))
    static let primary    = Color(light: .hex(0x18181b), dark: .hex(0xfafafa))
    static let primaryFg  = Color(light: .hex(0xfafafa), dark: .hex(0x18181b))
    static let destructive = Color(light: .hex(0xdc2626), dark: .hex(0xf87171))
    static let radius: CGFloat = 14
}

/// Botón tipo shadcn: variantes default (negro), outline y ghost.
struct ShadButtonStyle: ButtonStyle {
    enum Variant { case primary, outline, ghost, destructive }
    var variant: Variant = .primary
    var iconOnly = false
    var compact = false
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(variant == .primary ? UI.primaryFg : variant == .destructive ? .white : UI.foreground)
            .padding(.horizontal, iconOnly ? 0 : (compact ? 10 : 14))
            .frame(width: iconOnly ? 30 : nil, height: iconOnly ? 30 : (compact ? 26 : 34))
            // El borde del outline es una cápsula rellena bajo otra 1 pt más pequeña
            // (un stroke sobre Capsule deja marcas en los laterales al renderizar)
            .background(
                ZStack {
                    if variant == .outline { Capsule().fill(UI.input) }
                    Capsule().fill(fill(pressed: configuration.isPressed))
                        .padding(variant == .outline ? 1 : 0)
                }
            )
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.1), value: hover)
    }

    private func fill(pressed: Bool) -> Color {
        switch variant {
        case .primary: return UI.primary.opacity(pressed ? 0.8 : hover ? 0.9 : 1)
        case .outline: return hover || pressed ? UI.muted : UI.background
        case .ghost:   return hover || pressed ? UI.muted : .clear
        case .destructive: return UI.destructive.opacity(pressed ? 0.8 : hover ? 0.9 : 1)
        }
    }
}

/// Switch de shadcn.
struct ShadSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Capsule()
            .fill(configuration.isOn ? UI.primary : UI.input)
            .frame(width: 36, height: 20)
            .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                Circle().fill(UI.background)
                    .frame(width: 16, height: 16)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
                    .padding(2)
            }
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            .onTapGesture { configuration.isOn.toggle() }
    }
}

struct AppRow: View {
    let app: AppItem
    let onRemove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(UI.mutedFg.opacity(hover ? 1 : 0.5))
            Image(nsImage: app.icon).resizable().interpolation(.high)
                .frame(width: 30, height: 30)
                .opacity(app.exists ? 1 : 0.4)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(UI.foreground)
                Text(app.exists ? app.url.deletingLastPathComponent().path : "App not found")
                    .font(.system(size: 11))
                    .foregroundStyle(app.exists ? UI.mutedFg : UI.destructive)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(ShadButtonStyle(variant: .ghost, iconOnly: true))
            .opacity(hover ? 1 : 0)
            .help("Remove")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover ? UI.muted.opacity(0.6) : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

/// Diálogo de confirmación (estilo shadcn AlertDialog) que se muestra sobre la ventana.
struct ConfirmDialog: View {
    let title: String
    let message: String
    let confirmTitle: String
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @State private var shown = false

    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.35 : 0)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(UI.foreground)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(UI.mutedFg)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel", action: onCancel)
                        .buttonStyle(ShadButtonStyle(variant: .outline))
                        .keyboardShortcut(.cancelAction)
                    Button(confirmTitle, action: onConfirm)
                        .buttonStyle(ShadButtonStyle(variant: .destructive))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 12)
            }
            .padding(24)
            .frame(width: 380)
            .background(
                RoundedRectangle(cornerRadius: UI.radius).fill(UI.background)
                    .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
            )
            .overlay(RoundedRectangle(cornerRadius: UI.radius).stroke(UI.border, lineWidth: 1))
            .scaleEffect(shown ? 1 : 0.96)
            .opacity(shown ? 1 : 0)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.15)) { shown = true } }
    }
}

/// Fila de app que se puede arrastrar; al soltar otra app encima, se inserta antes de esta.
struct DraggableAppRow: View {
    let app: AppItem
    let group: UUID?
    let store: Store
    @State private var targeted = false

    var body: some View {
        AppRow(app: app) {
            store.setApps(store.apps(in: group).filter { $0.id != app.id }, in: group)
        }
        .onDrag { NSItemProvider(object: app.url as NSURL) }
        .overlay(alignment: .top) {
            Capsule().fill(UI.primary)
                .frame(height: 2)
                .padding(.horizontal, 8)
                .offset(y: -1)
                .opacity(targeted ? 1 : 0)
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            loadFileURLs(providers) { store.move($0, to: group, before: app.path) }
            return true
        }
    }
}

/// Cabecera de un grupo dentro del panel de Apps (se despliega para ver sus apps).
struct GroupHeaderRow: View {
    let group: StackGroup
    let expanded: Bool
    var nameFocus: FocusState<UUID?>.Binding
    let onToggle: () -> Void
    let onRename: (String) -> Void
    let onAdd: () -> Void
    let onDelete: () -> Void
    let onDropApps: ([URL]) -> Void
    @State private var hover = false
    @State private var dropTarget = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(UI.mutedFg)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Al editar el nombre (p. ej. un grupo nuevo) se muestra como input de shadcn
            let editing = nameFocus.wrappedValue == group.id
            TextField("Group name", text: Binding(get: { group.name }, set: onRename))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(UI.foreground)
                .focused(nameFocus, equals: group.id)
                .onSubmit { nameFocus.wrappedValue = nil }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .frame(maxWidth: editing ? 240 : .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(editing ? UI.background : .clear))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(editing ? UI.mutedFg.opacity(0.6) : .clear, lineWidth: 1))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(editing ? UI.input.opacity(0.9) : .clear, lineWidth: 3).padding(-2))
                .padding(.leading, -10)
                .animation(.easeOut(duration: 0.12), value: editing)
            Spacer(minLength: 8)
            Group {
                Button(action: onAdd) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(ShadButtonStyle(variant: .ghost, iconOnly: true))
                .help("Add apps to this group")
                Button(action: onDelete) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(ShadButtonStyle(variant: .ghost, iconOnly: true))
                .help("Delete group")
            }
            .opacity(hover ? 1 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover || dropTarget ? UI.muted.opacity(0.6) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(dropTarget ? UI.primary : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        // Soltar apps encima del grupo las mueve dentro
        .onDrop(of: [.fileURL], isTargeted: $dropTarget) { providers in
            loadFileURLs(providers, onDropApps)
            return true
        }
    }
}

struct EditorView: View {
    @ObservedObject var store: Store
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var dropTarget = false
    @State private var expanded = Set<UUID>()
    @State private var pendingDelete: UUID?   // grupo pendiente de confirmar borrado
    @FocusState private var focusedGroup: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Settings")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(UI.foreground)

            // Panel de Apps: apps sueltas y grupos
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Apps").font(.system(size: 14, weight: .semibold)).foregroundStyle(UI.foreground)
                    Spacer()
                    Button("New group") { newGroup() }
                        .buttonStyle(ShadButtonStyle(variant: .outline))
                    Button { addApps(to: nil) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                            Text("Add app")
                        }
                    }
                        .buttonStyle(ShadButtonStyle(variant: .primary))
                }
                .padding(16)

                Group {
                    if store.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "square.stack")
                                .font(.system(size: 22)).foregroundStyle(UI.mutedFg)
                            Text("No apps yet").font(.system(size: 13, weight: .medium)).foregroundStyle(UI.foreground)
                            Text("Click Add app or drop apps here.")
                                .font(.system(size: 12)).foregroundStyle(UI.mutedFg)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(UI.input, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        )
                        .padding(12)
                    } else {
                        ScrollView {
                            VStack(spacing: 2) {
                                ForEach(store.apps) { a in
                                    DraggableAppRow(app: a, group: nil, store: store)
                                }

                                ForEach(store.groups) { g in
                                    GroupHeaderRow(
                                        group: g,
                                        expanded: expanded.contains(g.id),
                                        nameFocus: $focusedGroup,
                                        onToggle: { toggle(g.id) },
                                        onRename: { store.rename(g.id, to: $0) },
                                        onAdd: { addApps(to: g.id) },
                                        onDelete: { deleteGroup(g.id) },
                                        onDropApps: { urls in
                                            store.move(urls, to: g.id)
                                            expanded.insert(g.id)
                                        })
                                    if expanded.contains(g.id) {
                                        if g.apps.isEmpty {
                                            Text("Drop apps here")
                                                .font(.system(size: 12))
                                                .foregroundStyle(UI.mutedFg)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.leading, 66).padding(.vertical, 10)
                                                .contentShape(Rectangle())
                                                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                                                    loadFileURLs(providers) { store.move($0, to: g.id) }
                                                    return true
                                                }
                                        }
                                        ForEach(g.apps) { a in
                                            DraggableAppRow(app: a, group: g.id, store: store)
                                                .padding(.leading, 24)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 6)
                        }
                    }
                }
                .frame(minHeight: 320)
            }
            .background(RoundedRectangle(cornerRadius: UI.radius).fill(UI.background))
            .overlay(
                RoundedRectangle(cornerRadius: UI.radius)
                    .stroke(dropTarget ? UI.primary : UI.border, lineWidth: dropTarget ? 2 : 1)
            )
            // Soltar en un hueco libre del panel: la app pasa (o se añade) al nivel principal
            .onDrop(of: [.fileURL], isTargeted: $dropTarget) { providers in
                loadFileURLs(providers) { store.move($0, to: nil) }
                return true
            }

            // Switch de inicio de sesión
            HStack(alignment: .center, spacing: 16) {
                Text("Open at login").font(.system(size: 14, weight: .medium)).foregroundStyle(UI.foreground)
                Spacer()
                Toggle("", isOn: $launchAtLogin)
                    .toggleStyle(ShadSwitchStyle())
                    .labelsHidden()
            }
            .padding(16)
            .overlay(RoundedRectangle(cornerRadius: UI.radius).stroke(UI.border, lineWidth: 1))
            .onChange(of: launchAtLogin) { _, on in
                do {
                    if on { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                } catch {
                    NSSound.beep()
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                }
            }

            // Nota con el creador y la versión (los escribe build.sh en el Info.plist)
            AboutFooter()
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 640)
        .background(UI.background)
        .overlay {
            if let id = pendingDelete {
                ConfirmDialog(
                    title: "Delete “\(store.group(id)?.name ?? "")”?",
                    message: "The group and its list of apps will be removed. The apps themselves are not affected.",
                    confirmTitle: "Delete",
                    onCancel: { pendingDelete = nil },
                    onConfirm: {
                        pendingDelete = nil
                        expanded.remove(id)
                        store.deleteGroup(id)
                    })
            }
        }
    }

    private func toggle(_ id: UUID) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    private func newGroup() {
        let id = store.createGroup()
        expanded.insert(id)
        DispatchQueue.main.async { focusedGroup = id }
    }

    private func addApps(to group: UUID?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        if let group, let name = store.group(group)?.name { panel.message = "Add apps to “\(name)”" }
        if panel.runModal() == .OK {
            store.add(panel.urls, to: group)
            if let group { expanded.insert(group) }
        }
    }

    private func deleteGroup(_ id: UUID) {
        pendingDelete = id
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store.shared
    let panel = FanPanel()
    var editor: NSWindow?
    var outsideMonitor: Any?
    var lastHide = Date.distantPast
    /// Grupo abierto en el abanico (nil = nivel principal) y punto donde se abrió.
    var currentGroup: UUID?
    var anchor: NSPoint?
    /// Modo edición del panel (pulsación larga): muestra la x para quitar apps.
    var editing = false
    var panelEdge: DockEdge = .bottom
    var caretOffset: CGFloat = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        // Esc: primero sale del modo edición; después cierra el panel
        panel.onCancel = { [weak self] in
            guard let self else { return }
            if self.editing { self.setEditing(false) } else { self.hideFan() }
        }

        if store.isEmpty {
            showEditor()
        } else if mouseIsNearDock() {
            // Lanzada con un clic en el Dock → mostrar el abanico directamente
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.showFan() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        toggleFan()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Soltar apps sobre el icono del Dock
    func application(_ application: NSApplication, open urls: [URL]) {
        store.add(urls)
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let m = NSMenu()
        for a in store.apps {
            let item = NSMenuItem(title: a.name, action: #selector(openFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = a
            let img = a.icon.copy() as! NSImage
            img.size = NSSize(width: 16, height: 16)
            item.image = img
            m.addItem(item)
        }
        for g in store.groups {
            let item = NSMenuItem(title: g.name, action: nil, keyEquivalent: "")
            let img = makeStackIcon(g.apps)
            img.size = NSSize(width: 16, height: 16)
            item.image = img
            let sub = NSMenu()
            for a in g.apps {
                let it = NSMenuItem(title: a.name, action: #selector(openFromMenu(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = a
                let ic = a.icon.copy() as! NSImage
                ic.size = NSSize(width: 16, height: 16)
                it.image = ic
                sub.addItem(it)
            }
            if g.apps.count > 1 {
                sub.addItem(.separator())
                let all = NSMenuItem(title: "Open All", action: #selector(openAllFromMenu(_:)), keyEquivalent: "")
                all.target = self
                all.representedObject = g.id
                sub.addItem(all)
            }
            item.submenu = sub
            m.addItem(item)
        }
        if store.apps.count > 1 {
            m.addItem(.separator())
            let all = NSMenuItem(title: "Open All", action: #selector(openAllFromMenu(_:)), keyEquivalent: "")
            all.target = self
            m.addItem(all)
        }
        if !store.isEmpty { m.addItem(.separator()) }
        let edit = NSMenuItem(title: "Settings…", action: #selector(editFromMenu), keyEquivalent: "")
        edit.target = self
        m.addItem(edit)
        return m
    }

    @objc func openFromMenu(_ sender: NSMenuItem) {
        if let a = sender.representedObject as? AppItem { launch(a) }
    }
    @objc func editFromMenu() { showEditor() }
    @objc func openAllFromMenu(_ sender: NSMenuItem) { openAll(in: sender.representedObject as? UUID) }

    // MARK: Abanico

    func toggleFan() {
        if panel.isVisible { hideFan(); return }
        // El clic en el Dock que cerró el abanico (monitor global) no debe reabrirlo
        if Date().timeIntervalSince(lastHide) < 0.35 { return }
        if store.isEmpty { showEditor() } else { showFan() }
    }

    /// Filas del abanico, desde el Dock hacia arriba.
    /// Elementos del panel: apps del nivel y, en el principal, también los grupos.
    func items(for groupID: UUID?) -> [FanRow] {
        let apps = store.apps(in: groupID).map(FanRow.app)
        return groupID == nil ? apps + store.groups.map(FanRow.group) : apps
    }

    func select(_ row: FanRow) {
        switch row {
        case .app(let a): launch(a)
        case .group(let g): showFan(group: g.id)
        case .back: showFan(group: nil)
        case .openAll: openAll(in: currentGroup)
        case .edit: hideFan(); showEditor()
        case .startEditing: setEditing(true)
        case .endEditing: setEditing(false)
        case .remove(let a):
            store.setApps(store.apps(in: currentGroup).filter { $0.id != a.id }, in: currentGroup)
            if store.apps(in: currentGroup).isEmpty { editing = false }
            refreshPanel()
        }
    }

    func makePanelView() -> StackPanelView {
        StackPanelView(title: store.group(currentGroup)?.name ?? groupName,
                       items: items(for: currentGroup),
                       inGroup: currentGroup != nil,
                       edge: panelEdge,
                       caretOffset: caretOffset,
                       editing: editing,
                       onSelect: { [weak self] in self?.select($0) })
    }

    func setEditing(_ on: Bool) {
        guard editing != on else { return }
        editing = on
        refreshPanel()
    }

    /// Actualiza el contenido del panel abierto sin volver a animar su aparición,
    /// manteniendo su borde inferior (junto al Dock) en el mismo sitio.
    func refreshPanel() {
        guard panel.isVisible, let host = panel.contentView as? NSHostingView<StackPanelView> else { return }
        host.rootView = makePanelView()
        let size = host.fittingSize
        var frame = panel.frame
        switch panelEdge {
        case .bottom: frame.origin.y = frame.minY
        case .left, .right: frame.origin.y = frame.midY - size.height / 2
        }
        frame.size = size
        host.frame = NSRect(origin: .zero, size: size)
        panel.setFrame(frame, display: true)
    }

    func showFan(group: UUID? = nil) {
        // Al entrar/salir de un grupo se reutiliza el punto donde se abrió el abanico
        let mouse = panel.isVisible ? (anchor ?? NSEvent.mouseLocation) : NSEvent.mouseLocation
        anchor = mouse
        currentGroup = store.group(group) == nil ? nil : group
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.main else { return }
        let edge = currentDockEdge()
        panelEdge = edge
        editing = false
        caretOffset = 0
        let host = NSHostingView(rootView: makePanelView())
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)

        let f = screen.frame, v = screen.visibleFrame
        let outer = StackPanelView.outer
        var origin: NSPoint
        switch edge {
        case .bottom:
            let dockTop = v.minY > f.minY + 1 ? v.minY : mouse.y + 40   // Dock oculto automáticamente
            // La punta de la flecha queda justo encima del Dock
            origin = NSPoint(x: mouse.x - size.width / 2, y: dockTop + 4 - (outer - StackPanelView.caretH))
        case .right:
            let dockLeft = v.maxX < f.maxX - 1 ? v.maxX : mouse.x - 40
            origin = NSPoint(x: dockLeft - size.width + outer - 8, y: mouse.y - size.height / 2)
        case .left:
            let dockRight = v.minX > f.minX + 1 ? v.minX : mouse.x + 40
            origin = NSPoint(x: dockRight - outer + 8, y: mouse.y - size.height / 2)
        }
        origin.x = min(max(origin.x, f.minX), f.maxX - size.width)
        origin.y = min(max(origin.y, f.minY), f.maxY - size.height)

        // Si el panel se ha desplazado para caber en pantalla, la flecha sigue apuntando al icono
        let maxCaret = StackPanelView.cardWidth / 2 - 24
        caretOffset = min(max(mouse.x - (origin.x + size.width / 2), -maxCaret), maxCaret)
        host.rootView = makePanelView()

        panel.appearance = nil   // sigue el tema del sistema (claro u oscuro)
        panel.contentView = host
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.makeKeyAndOrderFront(nil)

        if outsideMonitor == nil {
            outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
                [weak self] _ in self?.hideFan()
            }
        }
    }

    func hideFan() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        currentGroup = nil
        anchor = nil
        editing = false
        lastHide = Date()
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
    }

    func launch(_ a: AppItem) {
        hideFan()
        guard a.exists else { NSSound.beep(); return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: a.url, configuration: cfg)
    }

    func openAll(in groupID: UUID?) {
        hideFan()
        let existing = store.apps(in: groupID).filter(\.exists)
        guard !existing.isEmpty else { NSSound.beep(); return }
        for (i, a) in existing.enumerated() {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = i == 0   // solo la primera pasa a primer plano
            NSWorkspace.shared.openApplication(at: a.url, configuration: cfg)
        }
    }

    func mouseIsNearDock() -> Bool {
        let m = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }) else { return false }
        let f = s.frame
        switch currentDockEdge() {
        case .bottom: return m.y - f.minY < 140
        case .left: return m.x - f.minX < 140
        case .right: return f.maxX - m.x < 140
        }
    }

    // MARK: Editor / Dock

    func showEditor() {
        if editor == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 660),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "\(groupName) Settings"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: EditorView(store: store))
            w.setContentSize(NSSize(width: 500, height: 660))
            w.center()
            editor = w
        }
        NSApp.activate()
        editor?.makeKeyAndOrderFront(nil)
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(editFromMenu), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide \(groupName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit \(groupName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = winMenu
        NSApp.mainMenu = main
    }
}

// MARK: - Entrada

let args = CommandLine.arguments
if args.count == 3, args[1] == "--render-icon" {
    // Usado por build.sh para generar el icono del bundle
    let img = makeStackIcon([])
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    img.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
