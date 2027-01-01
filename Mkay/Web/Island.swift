import SwiftUI
import WebKit

/// The one bar. On a page it holds the tabs, and on an open site it holds the site's controls,
/// a panel for links and sites, or a question about a redirect. Scrolling down shrinks it to a small label.
struct Island: View {
    @Environment(AppModel.self) private var app
    let tab: WebTab?
    @Binding var onTop: Bool
    @State private var drag: CGFloat = 0

    /// What leaves is gone before what comes appears, so the two never show on top of each other.
    private static let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.16)), removal: .opacity.animation(.easeOut(duration: 0.08)))

    private var shape: String {
        if let question = tab?.question { return "ask" + question.token }
        if tab != nil, app.web.panel { return "panel" }
        return app.small ? "small" : tab == nil ? "tabs" : "pill"
    }

    var body: some View {
        let shape = shape
        GlassEffectContainer(spacing: 9) { ZStack {
            if let tab, let question = tab.question {
                Ask(tab: tab, question: question).id(question.token).frame(width: 420).transition(.opacity)
            } else if let tab, shape == "panel" {
                WebPanel(tab: tab).frame(width: 540).transition(.opacity)
            } else if shape == "small" {
                Button { app.small = false } label: {
                    Text(tab.map { shortHost($0.url) } ?? (app.page == .videos ? "Videos" : "Internet"))
                        .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 14).frame(height: 28).contentShape(.capsule)
                }
                .buttonStyle(.plain).help("Show the bar").transition(Self.swap)
            } else if let tab {
                Pill(tab: tab, onTop: $onTop).transition(.opacity)
            } else {
                Color.clear.frame(width: Tabs.size.width, height: Tabs.size.height) // the tabs lie over the glass, not in it
            }
        }
        .modifier(IslandGlass(radius: shape == "small" ? 14 : shape == "pill" || shape == "tabs" ? 28 : 34))
        .background(alignment: .trailing) {
            // An empty library has a large button of its own.
            let out = shape == "tabs" && app.page == .videos && !app.library.videos.isEmpty
            if out {
                Button("Add Videos", systemImage: "plus") { app.chooseVideos() }
                    .buttonStyle(GlassButton(size: 56, symbol: 18)).modifier(IslandGlass(radius: 28)).help("Add Videos")
                    .offset(x: 66).transition(.offset(x: -66).combined(with: .scale(scale: 0.5)).combined(with: .opacity))
            }
        } }
        .overlay { if shape == "tabs" { Tabs().transition(Self.swap) } }
        .foregroundStyle(Color.primary)
        .environment(\.colorScheme, tab?.light == true ? .light : .dark)
        .offset(y: drag)
        .highPriorityGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { drag = $0.translation.height }
            .onEnded { move in
                let height = app.window?.frame.height ?? 800, end = move.predictedEndTranslation.height
                withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
                    if abs(end) > height * 0.35 { onTop = end < 0 }
                    drag = 0
                }
            }, isEnabled: tab != nil && !app.web.panel && tab?.question == nil)
        .animation(.spring(duration: 0.42, bounce: 0.22), value: shape)
        .animation(.spring(duration: 0.42, bounce: 0.22), value: app.page)
    }
}

/// Videos and Internet, with a drop of glass over the chosen one. It lifts off the bar while pressed or moving.
/// The edge in front moves faster than the one behind, which stretches the drop. It can be dragged too.
private struct Tabs: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still
    static let pages: [(page: AppModel.Page, name: String, symbol: String)] = [(.videos, "Videos", "play.rectangle.fill"), (.internet, "Internet", "globe")]
    static let item = CGSize(width: 128, height: 42), inset: CGFloat = 7
    static let size = CGSize(width: item.width * CGFloat(pages.count) + inset * 2, height: item.height + inset * 2)
    @State private var left: CGFloat = 0
    @State private var right: CGFloat = 128
    @State private var lifted = false
    @State private var held = false
    @State private var moves = 0

    private var last: CGFloat { Self.item.width * CGFloat(Self.pages.count - 1) }
    private var home: CGFloat { Self.item.width * CGFloat(Self.pages.firstIndex { $0.page == app.page } ?? 0) }

    var body: some View {
        let grow: CGFloat = lifted ? 7 : 0, width = max(40, right - left) + grow * 2, x = Self.inset + left - grow
        ZStack(alignment: .leading) {
            // The lens draws its own sharp label, so the one under it is cut out.
            labels.opacity(0.7).mask {
                Rectangle().overlay(alignment: .leading) {
                    Capsule().frame(width: width, height: Self.item.height + grow * 2).offset(x: x).blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            Color.clear
                .frame(width: width, height: Self.item.height + grow * 2)
                .overlay(alignment: .leading) {
                    labels.scaleEffect(lifted ? 1.1 : 1, anchor: UnitPoint(x: (x + width / 2) / Self.size.width, y: 0.5)).offset(x: -x)
                }
                .clipShape(.capsule)
                .glassEffect(.clear.interactive(), in: .capsule)
                .offset(x: x)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { move in
                    held = true
                    lift(true)
                    slide(to: min(max(move.location.x - Self.inset - Self.item.width / 2, 0), last))
                }
                .onEnded { move in
                    held = false
                    let index = Int(min(max(move.location.x - Self.inset, 0), last + Self.item.width - 1) / Self.item.width)
                    app.page = Self.pages[index].page
                    settle()
                })
            .onAppear { left = home; right = home + Self.item.width }
            .onChange(of: app.page) { if !held { lift(true); settle() } }
            .task(id: moves) { // comes down once it has arrived
                guard lifted, !held else { return }
                try? await Task.sleep(for: .seconds(0.3))
                if !Task.isCancelled, !held { lift(false) }
            }
            .allowsWindowActivationEvents(true) // works with one click when another app is in front
            .accessibilityRepresentation {
                HStack {
                    ForEach(Self.pages, id: \.page) { tab in
                        Button(tab.name) { app.page = tab.page }.accessibilityAddTraits(app.page == tab.page ? .isSelected : [])
                    }
                }
            }
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(Self.pages, id: \.page) { tab in
                Label(tab.name, systemImage: tab.symbol).font(.system(size: 14, weight: .semibold)).frame(width: Self.item.width, height: Self.item.height)
            }
        }
        .padding(Self.inset).fixedSize()
    }

    private func settle() { slide(to: home); moves += 1 }

    private func lift(_ up: Bool) {
        guard lifted != up, !(up && still) else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.3)) { lifted = up }
    }

    private func slide(to x: CGFloat) {
        guard x != left else { return }
        let front = Animation.spring(duration: 0.28, bounce: 0.15), back = Animation.spring(duration: 0.5, bounce: 0.25)
        let forward = x > left
        withAnimation(still ? nil : forward ? back : front) { left = x }
        withAnimation(still ? nil : forward ? front : back) { right = x + Self.item.width }
    }
}

/// The system's glass as it is, so it follows the glass setting of the Mac.
struct IslandGlass: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.clipShape(shape).glassEffect(.regular, in: shape)
    }
}

// MARK: Pill

private struct Pill: View {
    @Environment(AppModel.self) private var app
    let tab: WebTab
    @Binding var onTop: Bool

    var body: some View {
        HStack(spacing: 2) {
            Button("Back to Videos", systemImage: "play.rectangle.fill") { app.showVideos() }.help("Back to Videos")
            Rectangle().fill(Color.primary.opacity(0.17)).frame(width: 1, height: 22).padding(.horizontal, 4)
            Button("Back", systemImage: "chevron.left") { tab.view.goBack() }.disabled(!tab.canGoBack).help("Back")
            Button { app.web.showPanel() } label: {
                HStack(spacing: 9) {
                    if tab.loading { ProgressView().controlSize(.small).frame(width: 22, height: 22) } else { SiteIcon(url: tab.url, size: 22) }
                    Text(shortHost(tab.url)).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    if tab.url?.scheme == "http" { Image(systemName: "lock.open.fill").font(.system(size: 11)).foregroundStyle(.orange).help("Not secure") }
                }
                .frame(maxWidth: .infinity).frame(height: 40).contentShape(.capsule)
            }
            .buttonStyle(.plain).help(tab.url?.absoluteString ?? "")
            .contextMenu {
                Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tab.url?.absoluteString ?? "", forType: .string) }
                Button(onTop ? "Move to Bottom" : "Move to Top") { onTop.toggle() }
            }
            Button("Blocker settings", systemImage: "checkmark.shield") { app.web.showBlockerSettings() }.help("Blocker settings")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { app.web.shield = $0 }
            Button { app.web.showPanel() } label: {
                Text("\(app.web.tabs.count)").font(.system(size: 11, weight: .bold)).frame(minWidth: 12).padding(.horizontal, 3).frame(height: 19)
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.9), lineWidth: 1.7) }
            }
            .help("Open sites").accessibilityLabel("\(app.web.tabs.count) open sites")
        }
        .buttonStyle(GlassButton())
        .padding(8).frame(width: 414)
    }
}

// MARK: Panel

/// Opens a link, or changes the link of the site it was opened from.
struct LinkField: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    let tab: WebTab?
    var height: CGFloat = 52
    @State private var text = ""
    @State private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "link").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.6))
                TextField("Paste a link", text: $text, prompt: Text("Paste a link").foregroundStyle(Color.primary.opacity(0.55)))
                    .textFieldStyle(.plain).font(.system(size: 17)).focused($focused).autocorrectionDisabled().onSubmit(go)
                if !text.isEmpty {
                    Button("Open", systemImage: "arrow.right", action: go).labelStyle(.iconOnly).font(.system(size: 14, weight: .bold)).foregroundStyle(scheme == .dark ? .black : .white)
                        .frame(width: 34, height: 34).background(Color.primary, in: .circle).contentShape(.circle).buttonStyle(.plain)
                }
            }
            .padding(.leading, height * 0.36).padding(.trailing, (height - 34) / 2).frame(height: height)
            if wrong {
                Text("That doesn't look like a website link. Try something like example.com.")
                    .font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.75)).padding(.horizontal, height * 0.36).padding(.bottom, 14)
            }
        }
        .onAppear {
            if app.web.editing, let url = tab?.url { text = url.absoluteString }
            focused = true
        }
        .onChange(of: text) { wrong = false }
    }

    private func go() {
        guard let url = Browser.link(from: text) else { wrong = true; return }
        text = ""
        if app.web.editing, let tab { tab.view.load(URLRequest(url: url)); app.web.panel = false }
        else { app.web.open(url) }
    }
}

/// The open and saved sites, and what can be done with the one showing.
private struct WebPanel: View {
    @Environment(AppModel.self) private var app
    let tab: WebTab

    var body: some View {
        let web = app.web
        VStack(alignment: .leading, spacing: 18) {
            LinkField(tab: tab).background(Color.primary.opacity(0.12), in: .rect(cornerRadius: 26, style: .continuous))
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 12) { ForEach(web.tabs) { Thumb(tab: $0, on: $0 === tab).id($0.id) } }.padding(5)
                }
                .scrollIndicators(.never).padding(-5)
                .onAppear { scroll.scrollTo(tab.id, anchor: .center) }
            }
            HStack(spacing: 10) {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(web.saved) { site in
                            Button { web.open(site.url) } label: { SiteIcon(url: site.url, size: 40) }
                                .buttonStyle(.plain).help(site.name).accessibilityLabel(site.name)
                                .contextMenu { Button("Remove from Saved") { web.remove(site) } }
                        }
                    }
                }
                .scrollIndicators(.never)
                Actions(tab: tab)
            }
            .frame(height: 40)
        }
        .padding(16)
        .onExitCommand { web.panel = false }
    }

    private struct Actions: View {
        @Environment(AppModel.self) private var app
        let tab: WebTab
        var body: some View {
            let browser = app.web
            HStack(spacing: 2) {
                Button("Forward", systemImage: "chevron.right") { tab.view.goForward() }.disabled(!tab.canGoForward).help("Forward")
                Button(tab.loading ? "Stop" : "Reload", systemImage: tab.loading ? "xmark" : "arrow.clockwise") {
                    if tab.loading { tab.view.stopLoading() } else { tab.view.reload(); browser.panel = false }
                }.help("Reload")
                Button("Save", systemImage: browser.isSaved(tab) ? "star.fill" : "star") { browser.toggleSaved(tab) }
                    .help(browser.isSaved(tab) ? "Remove from Saved" : "Save this site")
                Button(app.fullScreen ? "Exit Full Screen" : "Full Screen", systemImage: app.fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    browser.panel = false
                    app.toggleFullScreen()
                }.help(app.fullScreen ? "Exit Full Screen" : "Full Screen")
            }
            .buttonStyle(GlassButton(size: 38))
        }
    }
}

/// A picture of an open site.
struct Thumb: View {
    @Environment(AppModel.self) private var app
    let tab: WebTab
    let on: Bool
    @State private var hover = false

    var body: some View {
        Button { app.web.select(tab) } label: {
            VStack(alignment: .leading, spacing: 7) {
                Color.white.opacity(0.1).frame(width: 160, height: 92)
                    .overlay(alignment: .top) { if let image = tab.preview { Image(nsImage: image).resizable().scaledToFill() } else { SiteIcon(url: tab.url, size: 34).padding(.top, 29) } }
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(hover ? 0.6 : 0.18)) }
                    // Set apart from the picture, so it shows on white pages too.
                    .overlay { if on { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary, lineWidth: 2).padding(-4) } }
                Text(tab.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).frame(width: 156, alignment: .leading).padding(.leading, 2)
            }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { app.web.close(tab) }.labelStyle(.iconOnly).font(.system(size: 10, weight: .bold))
                .frame(width: 24, height: 24).foregroundStyle(.white).background(.black.opacity(0.7), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.25)) }
                .contentShape(.circle).buttonStyle(.plain).padding(6).help("Close this site")
        }
        .onHover { hover = $0 }
    }
}

// MARK: Question

private struct Ask: View {
    let tab: WebTab
    let question: Question
    @State private var remember = false
    @State private var armed = false // ignores the second half of a double-click meant for the page

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Leave \(shortHost(tab.url))?").font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text("It's trying to send you to \(Text(shortHost(question.url)).foregroundStyle(Color.primary).fontWeight(.semibold)).")
                .font(.system(size: 14)).foregroundStyle(Color.primary.opacity(0.75)).padding(.top, 4).help(question.url.absoluteString)
            Toggle("Remember my choice", isOn: $remember).toggleStyle(.checkbox).font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.75)).padding(.vertical, 15)
            HStack(spacing: 10) {
                Button("Visit") { tab.answer(visit: true, remember: remember) }.buttonStyle(AnswerButton(main: false))
                Button("Stay Here") { tab.answer(visit: false, remember: remember) }.buttonStyle(AnswerButton(main: true)).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, -8).disabled(!armed)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 16)
        .onExitCommand { tab.answer(visit: false, remember: remember) }
        .accessibilityAddTraits(.isModal)
        .task { try? await Task.sleep(for: .milliseconds(400)); armed = true }
    }
}
