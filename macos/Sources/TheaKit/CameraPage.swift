#if os(macOS)
import SwiftUI
import TheaFigure

/// The picture others see, what is in it, and controls for the one thing that is chosen.
struct CameraPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: TheaCamera
    let openBoard: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) { content }.onAppear { camera.refresh(); camera.staging = true }.onDisappear { camera.staging = false; camera.previewing = false }
    }
    @ViewBuilder private var content: some View {
        CameraSetup(camera: camera)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                CameraStage(camera: camera)
                Text("What others see. Click something to edit it, drag to move it. Your meeting app may show it to you mirrored.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) { ForEach(TheaCamera.Element.allCases, id: \.self) { ElementRow(model: model, camera: camera, element: $0) } }.frame(width: 196)
        }
        ElementEditor(model: model, camera: camera, openBoard: openBoard)
    }
}

/// One line once it is set up; more only while there is something to do.
private struct CameraSetup: View {
    @ObservedObject var camera: TheaCamera
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if camera.installed {
                HStack(spacing: 8) {
                    Circle().fill(camera.watched ? .orange : .green).frame(width: 7, height: 7)
                    Text(camera.watched ? "In use by another app now" : "Ready. Choose Thea Camera in your meeting app.").foregroundStyle(.secondary); Spacer(minLength: 8)
                    webcam
                    if TheaCamera.included { Menu { Button("Remove Thea Camera from this Mac", role: .destructive) { camera.uninstall() } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(camera.installing).accessibilityLabel("More") }
                }
            } else {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) { Text("Add Thea Camera").font(.system(size: 14, weight: .semibold)); Text(TheaCamera.included ? "A webcam you can choose in Teams, Zoom and others. It shows you with Thea in the room." : "This build needs an Apple developer signature before the camera can be installed.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    Spacer()
                    if TheaCamera.included { Button(camera.installing ? "Waiting…" : "Install") { camera.install() }.buttonStyle(.borderedProminent).disabled(camera.installing) } else { webcam }
                }.card()
            }
            if let error = camera.error { Text(error).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }.font(.system(size: 13))
    }
    @ViewBuilder private var webcam: some View {
        if !camera.watched { Button { camera.previewing.toggle() } label: { Label(camera.previewing ? "Hide me" : "Show me", systemImage: camera.previewing ? "video.slash" : "video") }.help(camera.previewing ? "Turns your webcam off here" : "Turns your webcam on, for this page only") }
        Picker("Webcam", selection: $camera.selected) { Text("Same as Mac").tag(""); ForEach(camera.cameras, id: \.id) { Text($0.name).tag($0.id) } }.labelsHidden().frame(maxWidth: 170).help("The real webcam Thea Camera uses")
    }
}

private struct CameraStage: View {
    @ObservedObject var camera: TheaCamera
    @State private var from: CGPoint?
    var body: some View {
        CameraPicture(camera: camera)
            .overlay { GeometryReader { space in
                ChosenOutline(camera: camera, stage: camera.stage, scale: space.size.width / FigureComposer.size.width)
                Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    func spot(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / space.size.width, y: p.y / space.size.height) }
                    let start = spot(drag.startLocation), now = spot(drag.location)
                    if from == nil {
                        if let hit = camera.element(at: CGPoint(x: start.x * FigureComposer.size.width, y: start.y * FigureComposer.size.height)) { camera.chosen = hit; let at = camera.position ?? start; from = CGPoint(x: at.x - start.x, y: at.y - start.y) } else { from = CGPoint(x: CGFloat.nan, y: 0) }
                    }
                    guard let from, !from.x.isNaN, hypot(drag.translation.width, drag.translation.height) > 3 else { return }
                    camera.move(to: CGPoint(x: now.x + from.x, y: now.y + from.y))
                }.onEnded { _ in from = nil })
            } }
            .clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.1)))
    }
}
/// Follows the picture, because what is drawn decides where things are.
private struct ChosenOutline: View {
    let camera: TheaCamera
    @ObservedObject var stage: StagePicture
    let scale: CGFloat
    var body: some View {
        if let area = camera.frame(of: camera.chosen)?.insetBy(dx: -8, dy: -8).intersection(CGRect(origin: .zero, size: FigureComposer.size).insetBy(dx: 5, dy: 5)), !area.isNull {
            RoundedRectangle(cornerRadius: 6).strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).shadow(color: .black.opacity(0.5), radius: 1)
                .frame(width: area.width * scale, height: area.height * scale).offset(x: area.minX * scale, y: area.minY * scale).allowsHitTesting(false)
        }
    }
}

private extension TheaCamera.Element {
    var title: String { switch self { case .thea: "Thea"; case .banner: "Banner"; case .whiteboard: "Whiteboard"; case .captions: "Captions" } }
    var symbol: String { switch self { case .thea: "figure.stand"; case .banner: "exclamationmark.triangle"; case .whiteboard: "scribble.variable"; case .captions: "captions.bubble" } }
    /// Nil for Thea, who is always there.
    @MainActor func on(_ model: AppModel, _ camera: TheaCamera) -> Binding<Bool>? {
        switch self {
        case .thea: nil
        case .banner: Binding(get: { camera.bannerOn }, set: { camera.bannerOn = $0 })
        case .whiteboard: Binding(get: { model.whiteboard.on }, set: { model.setWhiteboardOnCamera($0) })
        case .captions: Binding(get: { camera.captionsOn }, set: { camera.captionsOn = $0 })
        }
    }
}

/// Click to edit it; the switch shows or hides it.
private struct ElementRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: TheaCamera
    let element: TheaCamera.Element
    var body: some View {
        let chosen = camera.chosen == element, on = element.on(model, camera)
        Button { camera.chosen = element } label: {
            HStack(spacing: 9) {
                Image(systemName: element.symbol).font(.system(size: 14)).foregroundStyle(chosen ? .white : pale).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) { Text(element.title).font(.system(size: 13, weight: .semibold)); Text(state).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
            }.padding(.leading, 10).frame(height: 54).background(chosen ? accent.opacity(0.3) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? accent : .white.opacity(0.07), lineWidth: chosen ? 1.5 : 1)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
            .overlay(alignment: .trailing) { if let on { Toggle(element.title, isOn: on).labelsHidden().toggleStyle(.switch).controlSize(.mini).padding(.trailing, 10).disabled(element == .whiteboard && !model.online) } }
    }
    private var state: String {
        switch element {
        case .thea: camera.placement.inRoom ? "In the room" : "In the corner"
        case .banner: !camera.bannerOn ? "Off" : model.style.banner.shape == .bar ? "Full width" : model.style.banner.shape == .pill ? "Pill" : "On the wall"
        case .whiteboard: !model.whiteboard.on ? "Off" : model.whiteboard.content == nil ? "Empty" : camera.annotationPlace == .wall ? "On the wall" : "Over the picture"
        case .captions: !camera.captionsOn ? "Off" : camera.captionPlace == .bubble ? "Beside her" : "Along the bottom"
        }
    }
}

private struct ElementEditor: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: TheaCamera
    let openBoard: () -> Void
    @AppStorage("camera.fineTuning") private var fine = false
    private static let colors = ["#FFB020", "#E5484D", "#2F9E5B", "#3E7BFA", "#8E5CF7", "#16181F", "#FFFFFF"]
    private var banner: Banner { model.style.banner }
    private func of<T>(_ path: WritableKeyPath<Banner, T>) -> Binding<T> { Binding(get: { banner[keyPath: path] }, set: { value in model.restyle { $0.banner[keyPath: path] = value } }) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text(camera.chosen.title).font(.system(size: 14, weight: .semibold)); if camera.chosen.on(model, camera)?.wrappedValue == false { Text("Off, so not in the picture").font(.system(size: 12)).foregroundStyle(.secondary) }; Spacer(); if let reset { Button("Reset", action: reset).controlSize(.small) } }
            switch camera.chosen { case .thea: thea; case .banner: notice; case .whiteboard: board; case .captions: captions }
        }.font(.system(size: 13)).card()
    }

    @ViewBuilder private var thea: some View {
        FormRow("Where") { choice($camera.placement.inRoom, [(true, "In the room"), (false, "In the corner")]) }
        if camera.placement.inRoom {
            fit("Auto fit to room", note: camera.fitNote) { camera.fitToRoom() }
            EndsRow("Size", $camera.placement.height, 0.25...1, "Small", "Tall")
            tuning { angle; LampRows(lamp: $camera.placement.lamp); EndsRow("Shadow", $camera.placement.shadow, 0...1, "Faint", "Strong"); SwitchRow("Let people pass in front of her", $camera.placement.behindPeople) }
        }
    }
    @ViewBuilder private var notice: some View {
        FormRow("Says") { TextField("Thea is active in this meeting", text: Binding(get: { banner.text }, set: { text in model.restyle { $0.banner.text = String(text.prefix(120)) } })).textFieldStyle(.roundedBorder) }
        FormRow("Colour") { Swatches(colors: Self.colors, chosen: of(\.color)) }
        FormRow("Shape") { choice(of(\.shape), [(.bar, "Full width"), (.pill, "Pill"), (.sign, "Sign on the wall")]) }
        if banner.shape == .sign { hanging(.sign) } else { EndsRow("Size", of(\.size), 0.6...1.8, "Small", "Large"); SwitchRow("Warning symbol", of(\.icon)) }
    }
    @ViewBuilder private var board: some View {
        FormRow("Where") { choice($camera.annotationPlace, [(.camera, "Over the picture"), (.wall, "On the wall")]) }
        if camera.annotationPlace == .wall { hanging(.annotation) } else {
            FormRow("Layer") { choice($camera.annotationDepth, [(.head, "Behind my head"), (.back, "Behind me"), (.front, "In front")]) }
            EndsRow("Size", $camera.annotationSize, 0.6...1.6, "Small", "Large")
        }
        HStack { Text(model.whiteboard.content == nil ? "Nothing is on it yet." : "Everyone in a call sees what is on it.").font(.system(size: 12)).foregroundStyle(.secondary); Spacer(); Button("Open whiteboard", action: openBoard).controlSize(.small) }
    }
    @ViewBuilder private var captions: some View {
        FormRow("Where") { choice($camera.captionPlace, [(.bubble, "Beside her"), (.bottom, "Along the bottom")]) }
        Text("Shows what Thea says, as she says it, from calls on this Mac. Never what other people say.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// The same for anything on the wall.
    @ViewBuilder private func hanging(_ thing: TheaCamera.Hung) -> some View {
        let spot = thing == .sign ? $camera.signSpot : $camera.annotationSpot
        fit("Find a clear wall", note: camera.hangNote.flatMap { $0.thing == thing ? $0.text : nil }) { camera.hang(thing) }
        EndsRow("Size", thing == .sign ? of(\.size) : $camera.annotationSize, 0.6...1.8, "Small", "Large")
        if thing == .sign { SwitchRow("Warning symbol", of(\.icon)) }
        tuning {
            EndsRow("Wall angle", Binding(get: { -spot.wrappedValue.turn }, set: { spot.wrappedValue.turn = -$0 }), -65...65, "Left wall", "Right wall")
            angle; LampRows(lamp: spot.lamp); EndsRow("Shadow", spot.shadow, 0...1, "Faint", "Strong"); SwitchRow("Let people pass in front of it", spot.behindPeople)
        }
    }
    private var angle: some View { EndsRow("Camera angle", $camera.placement.horizon, -0.3...0.55, "Looks down", "Level").help("Shared by everything in the room") }
    @ViewBuilder private func fit(_ title: String, note: String?, _ action: @escaping () -> Void) -> some View {
        FormRow("Position") { Button(camera.fitting ? "Looking…" : title, action: action).disabled(camera.fitting || camera.chosen.on(model, camera)?.wrappedValue == false); Text(note ?? (camera.previewing || camera.watched ? "Or drag in the picture." : "Uses your webcam. Or drag in the picture.")).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }
    private func tuning<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { fine.toggle() } label: { HStack(spacing: 6) { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(fine ? 90 : 0)); Text("Fine tuning"); if !fine { Text("Angle, light and shadow").foregroundStyle(.tertiary) }; Spacer() }.foregroundStyle(.secondary).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityValue(fine ? "Open" : "Closed")
            if fine { content() }
        }
    }
    private func choice<T: Hashable>(_ value: Binding<T>, _ options: [(T, String)]) -> some View { Picker("", selection: value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented).labelsHidden().fixedSize() }
    private var reset: (() -> Void)? {
        switch camera.chosen {
        case .thea: camera.placement == Placement() ? nil : { camera.placement = Placement() }
        case .banner: banner == Banner() && camera.signSpot == TheaCamera.Hung.sign.start ? nil : { model.restyle { $0.banner = Banner() }; camera.signSpot = TheaCamera.Hung.sign.start }
        case .whiteboard: camera.annotationSpot == TheaCamera.Hung.annotation.start && camera.annotationSize == 1 && camera.annotationDepth == .head ? nil : { camera.annotationSpot = TheaCamera.Hung.annotation.start; camera.annotationSize = 1; camera.annotationDepth = .head }
        case .captions: nil
        }
    }
}
#endif
