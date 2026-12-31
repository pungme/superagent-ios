import Photos
import SwiftUI

/// A picture you can pinch to zoom, double-tap to zoom in or reset, and pan
/// once zoomed — the one gesture set every "look closer at this" surface
/// reuses (a file's own image view, the full-screen viewer below).
struct ZoomableImage: View {
    let image: UIImage
    /// Told whether the picture is zoomed in, so a viewer can hold back its
    /// swipe-down-to-close while you pan around a zoomed picture.
    var onZoomChange: ((Bool) -> Void)? = nil
    /// A single tap beside the picture, not on it. The full-screen viewer
    /// closes on it; nil leaves that space inert.
    var onTapOutside: (() -> Void)? = nil

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private let maxScale: CGFloat = 5
    private let doubleTapScale: CGFloat = 2.5

    var body: some View {
        ZStack {
            if let onTapOutside {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { if scale <= 1 { onTapOutside() } }
                    .accessibilityHidden(true)
            }
            picture
        }
        .onChange(of: scale > 1) { _, zoomed in onZoomChange?(zoomed) }
    }

    private var picture: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            // Hold and drag it into another app: Photos, Mail, Notes, Files.
            .draggable(Image(uiImage: image))
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = max(1, min(lastScale * value, maxScale))
                    }
                    .onEnded { _ in
                        lastScale = scale
                        if scale <= 1 { reset() }
                    }
            )
            .simultaneousGesture(
                DragGesture()
                    .onChanged { value in
                        guard scale > 1 else { return }
                        offset = CGSize(width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height)
                    }
                    .onEnded { _ in lastOffset = offset },
                // Only once zoomed in. At rest a horizontal drag belongs to the
                // viewer's paging, and a pan gesture here took it: the swipe to
                // the next picture never came.
                including: scale > 1 ? .all : .none
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.3)) {
                    if scale > 1 {
                        reset()
                    } else {
                        scale = doubleTapScale
                        lastScale = doubleTapScale
                    }
                }
            }
            .animation(.interactiveSpring(), value: scale)
    }

    private func reset() {
        withAnimation(.spring(response: 0.3)) {
            scale = 1
            lastScale = 1
            offset = .zero
            lastOffset = .zero
        }
    }
}

/// Opens pictures full screen.
///
/// Presented by UIKit from whatever is on top of the key window, not by a
/// `.fullScreenCover` on the row that holds the thumbnail. That row is not a
/// stable owner: the transcript is lazy, a running agent re-renders it, the
/// Conductor's rows refresh while agents work, and a foldable rebuilds the
/// whole screen when it folds or unfolds (phone tabs become two columns). A
/// cover whose presenter is gone is orphaned, and its Done reaches nothing.
/// A controller presented here belongs to the window, and closes itself.
@MainActor
enum ImageViewer {
    static func present(_ images: [UIImage], at index: Int = 0,
                        gallery: ChatGallery? = nil, sources: [ChatImageSource] = []) {
        guard !images.isEmpty else { return }
        show { close in
            ImageViewerSheet(images: images, index: min(max(index, 0), images.count - 1),
                             gallery: gallery, sources: sources, close: close)
        }
    }

    /// One picture that has still to be fetched: the viewer opens at once,
    /// with a spinner until it arrives.
    static func present(loading load: @escaping @MainActor () async -> UIImage?) {
        show { close in ImageViewerSheet(loading: load, close: close) }
    }

    private static func show(_ make: (@escaping () -> Void) -> ImageViewerSheet) {
        guard let top = topController() else { return }
        let owner = Owner()
        let host = UIHostingController(rootView: make {
            guard let c = owner.controller, !c.isBeingDismissed else { return }
            c.presentingViewController?.dismiss(animated: true)
        })
        owner.controller = host
        host.modalPresentationStyle = .overFullScreen
        host.modalTransitionStyle = .crossDissolve
        host.view.backgroundColor = .clear
        host.overrideUserInterfaceStyle = .dark
        top.present(host, animated: true)
    }

    private final class Owner { weak var controller: UIViewController? }

    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// Full-screen viewer for one or more pictures — swipe between them, pinch
/// any one of them, save or share the one in view. What tapping a picture in
/// a chat or on the Conductor opens (through `ImageViewer`).
///
/// Always closable, whatever the picture or the posture: the × in the
/// top-leading corner (inside the safe area, so never under the status bar
/// or a foldable's rail on the trailing edge, and drawn above the picture so
/// zooming cannot cover it), a swipe down, a tap beside the picture, Escape
/// on a keyboard, and VoiceOver's scrub. Save and Share sit at the bottom,
/// out of the corner the rail takes.
///
/// Given the conversation's gallery and what the pictures it was handed are
/// (`sources`), the swipe goes through every picture in the conversation, not
/// only the ones beside it: the others are fetched as they come into view.
struct ImageViewerSheet: View {
    let images: [UIImage]
    @State var index: Int
    private let gallery: ChatGallery?
    /// Every page, in gallery mode.
    private let pages: [ChatImageSource]
    @State private var loaded: [ChatImageSource: UIImage]
    /// A single picture still to be fetched (the Conductor's agent pictures).
    private let pending: (@MainActor () async -> UIImage?)?
    @State private var fetched: UIImage?
    @State private var fetchFailed = false
    private let close: () -> Void
    /// What Save said, shown for a moment over the picture.
    @State private var saved: String?
    @State private var zoomed = false
    @State private var drag: CGFloat = 0

    /// How far a swipe has to go before letting go closes the viewer.
    private let closeDistance: CGFloat = 110

    init(images: [UIImage], index: Int, gallery: ChatGallery? = nil, sources: [ChatImageSource] = [],
         close: @escaping () -> Void) {
        self.images = images
        self.close = close
        self.pending = nil
        if let gallery, sources.count == images.count, images.indices.contains(index),
           let start = gallery.sources.firstIndex(of: sources[index]),
           sources.allSatisfy({ gallery.sources.contains($0) }) {
            self.gallery = gallery
            self.pages = gallery.sources
            _index = State(initialValue: start)
            _loaded = State(initialValue: Dictionary(zip(sources, images), uniquingKeysWith: { a, _ in a }))
        } else {
            self.gallery = nil
            self.pages = []
            _index = State(initialValue: index)
            _loaded = State(initialValue: [:])
        }
    }

    init(loading load: @escaping @MainActor () async -> UIImage?, close: @escaping () -> Void) {
        self.images = []
        self.gallery = nil
        self.pages = []
        self.pending = load
        self.close = close
        _index = State(initialValue: 0)
        _loaded = State(initialValue: [:])
    }

    private var count: Int { gallery == nil ? (pending == nil ? images.count : 1) : pages.count }

    private var current: UIImage? {
        if pending != nil { return fetched }
        if gallery != nil { return pages.indices.contains(index) ? loaded[pages[index]] : nil }
        return images.indices.contains(index) ? images[index] : nil
    }

    var body: some View {
        ZStack {
            Color.black
                .opacity(1 - min(abs(drag) / 400, 0.6))
                .ignoresSafeArea()
            pagesView
                .offset(y: drag)
                .simultaneousGesture(dismissDrag)
        }
        .overlay(alignment: .top) { topBar }
        .overlay(alignment: .bottom) { bottomBar }
        .accessibilityAction(.escape, close)
        .task {
            guard let pending, fetched == nil else { return }
            if let img = await pending() { fetched = img } else { fetchFailed = true }
        }
    }

    @ViewBuilder private var pagesView: some View {
        if pending != nil {
            Group {
                if let fetched {
                    page(fetched)
                } else if fetchFailed {
                    Label("Couldn't load this picture", systemImage: "exclamationmark.triangle")
                        .superFont(14).foregroundStyle(.white.opacity(0.7))
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { if fetched == nil { close() } }
        } else {
            TabView(selection: $index) {
                if let gallery {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, source in
                        GalleryPage(source: source, gallery: gallery, image: loaded[source],
                                    onZoomChange: { zoomed = $0 }, onTapOutside: close) { loaded[source] = $0 }
                            .tag(i)
                    }
                } else {
                    ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                        page(img).tag(i)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }

    private func page(_ image: UIImage) -> some View {
        ZoomableImage(image: image, onZoomChange: { zoomed = $0 }, onTapOutside: close)
    }

    private var topBar: some View {
        ZStack(alignment: .top) {
            HStack {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(.black.opacity(0.6)))
                        .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("image-viewer-close")
                Spacer()
            }
            // Where you are in them: a long conversation has hundreds of dots' worth.
            if count > 1 {
                Text("\(index + 1) of \(count)")
                    .superFont(12, weight: .semibold).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(.top, 12)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .opacity(1 - min(abs(drag) / 200, 1))
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            if let saved {
                Label(saved, systemImage: saved == "Saved to Photos" ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .superFont(14, weight: .semibold)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            // Keep it: straight into Photos, or anywhere else through the
            // share sheet (Copy, AirDrop, Files).
            if let image = current {
                HStack(spacing: 28) {
                    Button { save(image) } label: {
                        Image(systemName: "square.and.arrow.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Save to Photos")
                    ShareLink(item: Image(uiImage: image), preview: SharePreview("Image", image: Image(uiImage: image))) {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Share")
                }
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .background(.black.opacity(0.45), in: Capsule())
            }
        }
        .padding(.bottom, 12)
        .opacity(1 - min(abs(drag) / 200, 1))
    }

    /// Down (or up) to close, the way Photos does — only while the picture is
    /// at its normal size, where a vertical drag means nothing else. Zoomed
    /// in, the same drag pans the picture, and the × is still there.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard !zoomed, abs(value.translation.height) > abs(value.translation.width) else { return }
                drag = value.translation.height
            }
            .onEnded { value in
                guard !zoomed, drag != 0 else { return }
                if abs(drag) > closeDistance || abs(value.predictedEndTranslation.height) > closeDistance * 2.5 {
                    close()
                } else {
                    withAnimation(.spring(response: 0.3)) { drag = 0 }
                }
            }
    }

    private func save(_ image: UIImage) {
        PhotoSaver.save(image) { ok in
            withAnimation(AppMotion.animation(.change)) { saved = ok ? "Saved to Photos" : "Allow Photos access in Settings to save" }
            if ok { Haptics.tap() }
            Task {
                try? await Task.sleep(for: .seconds(1.8))
                withAnimation(AppMotion.animation(.change)) { saved = nil }
            }
        }
    }
}

/// One page of the gallery: the picture if it is here, otherwise fetched now.
private struct GalleryPage: View {
    let source: ChatImageSource
    let gallery: ChatGallery
    let image: UIImage?
    var onZoomChange: ((Bool) -> Void)? = nil
    var onTapOutside: (() -> Void)? = nil
    let loaded: (UIImage) -> Void
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                ZoomableImage(image: image, onZoomChange: onZoomChange, onTapOutside: onTapOutside)
            } else if failed {
                Label("Couldn't load this picture", systemImage: "exclamationmark.triangle")
                    .superFont(14).foregroundStyle(.white.opacity(0.7))
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: source) {
            guard image == nil else { return }
            if let img = await gallery.load(source) { loaded(img) } else { failed = true }
        }
    }
}

/// Writes a picture into Photos (add-only access: it can save, not read).
enum PhotoSaver {
    static func save(_ image: UIImage, done: @escaping @MainActor (Bool) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in done(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { ok, _ in
                Task { @MainActor in done(ok) }
            }
        }
    }
}
