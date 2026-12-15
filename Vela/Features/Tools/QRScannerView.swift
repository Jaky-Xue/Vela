//
//  QRScannerView.swift
//  Vela
//
//  The 扫一扫 surface: serialised AVCaptureSession lifecycle, pure white
//  viewfinder & sweep beam, torch toggle, Photos barcode recognition,
//  multi-symbology support, and inline result actions.
//

import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI
import UIKit
import Vision

// MARK: - Camera capture bridge

private struct CameraScanner: UIViewControllerRepresentable {
    var scanSessionToken: Int
    var torchEnabled: Bool
    var onRecognize: (String) -> Void
    var onStatus: (ScannerStatus) -> Void
    var onTorchAvailability: (Bool) -> Void

    enum ScannerStatus {
        case running, denied, unavailable
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onRecognize = onRecognize
        controller.onStatus = onStatus
        controller.onTorchAvailability = onTorchAvailability
        context.coordinator.lastToken = scanSessionToken
        context.coordinator.lastTorch = torchEnabled
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {
        controller.onRecognize = onRecognize
        controller.onStatus = onStatus
        controller.onTorchAvailability = onTorchAvailability

        if context.coordinator.lastToken != scanSessionToken {
            context.coordinator.lastToken = scanSessionToken
            controller.resumeScanning()
        }
        if context.coordinator.lastTorch != torchEnabled {
            context.coordinator.lastTorch = torchEnabled
            controller.setTorch(enabled: torchEnabled)
        }
    }

    static func dismantleUIViewController(_ controller: ScannerController, coordinator: Coordinator) {
        controller.tearDown()
    }

    final class Coordinator {
        var lastToken = 0
        var lastTorch = false
    }

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onRecognize: ((String) -> Void)?
        var onStatus: ((ScannerStatus) -> Void)?
        var onTorchAvailability: ((Bool) -> Void)?

        private let session = AVCaptureSession()
        private let sessionQueue = DispatchQueue(label: "org.vela.qr.capture-session", qos: .userInitiated)
        private weak var captureDevice: AVCaptureDevice?
        private var metadataOutput: AVCaptureMetadataOutput?
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var sessionConfigured = false
        private var isTornDown = false
        private var isPausedForResult = false

        private static let supportedCodeTypes: [AVMetadataObject.ObjectType] = [
            .qr, .ean13, .ean8, .code128, .code39, .pdf417, .aztec, .dataMatrix
        ]

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black

            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = view.bounds
            view.layer.insertSublayer(preview, at: 0)
            previewLayer = preview

            startIfPossible()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
            updateVideoOrientation()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            resumeIfAlreadyConfigured()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            stopSessionAsync()
        }

        /// Never call `session.stopRunning()` synchronously on the main thread
        /// during SwiftUI teardown: if the capture queue is starting or shutting
        /// down the hardware, synchronous teardown deadlocks the UI thread.
        deinit {
            let session = self.session
            let queue = self.sessionQueue
            let device = self.captureDevice
            queue.async {
                if let device, device.hasTorch, device.torchMode != .off {
                    try? device.lockForConfiguration()
                    device.torchMode = .off
                    device.unlockForConfiguration()
                }
                if session.isRunning {
                    session.stopRunning()
                }
            }
        }

        func tearDown() {
            isTornDown = true
            onRecognize = nil
            onStatus = nil
            onTorchAvailability = nil
            let session = self.session
            let output = self.metadataOutput
            let device = self.captureDevice
            sessionQueue.async {
                output?.setMetadataObjectsDelegate(nil, queue: nil)
                if let device, device.hasTorch, device.torchMode != .off {
                    try? device.lockForConfiguration()
                    device.torchMode = .off
                    device.unlockForConfiguration()
                }
                if session.isRunning {
                    session.stopRunning()
                }
            }
        }

        func resumeScanning() {
            guard !isTornDown else { return }
            let session = self.session
            sessionQueue.async { [weak self] in
                guard let self, !self.isTornDown, self.sessionConfigured else { return }
                self.isPausedForResult = false
                if !session.isRunning {
                    session.startRunning()
                }
            }
        }

        func setTorch(enabled: Bool) {
            sessionQueue.async { [weak self] in
                guard let self, !self.isTornDown, let device = self.captureDevice, device.hasTorch else { return }
                do {
                    try device.lockForConfiguration()
                    device.torchMode = enabled ? .on : .off
                    device.unlockForConfiguration()
                } catch {}
            }
        }

        private func updateVideoOrientation() {
            guard let connection = previewLayer?.connection else { return }
            let orientation = view.window?.windowScene?.interfaceOrientation ?? .portrait
            let angle: CGFloat
            switch orientation {
            case .portrait: angle = 90
            case .portraitUpsideDown: angle = 270
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            default: angle = 90
            }
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }

        private func stopSessionAsync() {
            let session = self.session
            let device = self.captureDevice
            sessionQueue.async { [weak self] in
                guard let self, self.sessionConfigured else { return }
                if let device, device.hasTorch, device.torchMode != .off {
                    try? device.lockForConfiguration()
                    device.torchMode = .off
                    device.unlockForConfiguration()
                }
                if session.isRunning {
                    session.stopRunning()
                }
            }
        }

        private func resumeIfAlreadyConfigured() {
            let session = self.session
            sessionQueue.async { [weak self] in
                guard let self, !self.isTornDown, self.sessionConfigured, !self.isPausedForResult else { return }
                if !session.isRunning {
                    session.startRunning()
                }
            }
        }

        private func startIfPossible() {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                configureAndRun()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    Task { @MainActor in
                        guard let self, !self.isTornDown else { return }
                        if granted {
                            self.configureAndRun()
                        } else {
                            self.onTorchAvailability?(false)
                            self.onStatus?(.denied)
                        }
                    }
                }
            default:
                onTorchAvailability?(false)
                onStatus?(.denied)
            }
        }

        private func configureAndRun() {
            let session = self.session
            let queue = self.sessionQueue
            sessionQueue.async { [weak self] in
                guard let self, !self.isTornDown else { return }
                if self.sessionConfigured {
                    if !self.isPausedForResult, !session.isRunning {
                        session.startRunning()
                    }
                    return
                }

                guard let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      session.canAddInput(input) else {
                    Task { @MainActor [weak self] in
                        self?.onTorchAvailability?(false)
                        self?.onStatus?(.unavailable)
                    }
                    return
                }

                session.beginConfiguration()
                session.addInput(input)
                let output = AVCaptureMetadataOutput()
                guard session.canAddOutput(output) else {
                    session.commitConfiguration()
                    Task { @MainActor [weak self] in
                        self?.onTorchAvailability?(false)
                        self?.onStatus?(.unavailable)
                    }
                    return
                }

                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: queue)
                let available = Set(output.availableMetadataObjectTypes)
                let wanted = Self.supportedCodeTypes.filter { available.contains($0) }
                if !wanted.isEmpty {
                    output.metadataObjectTypes = wanted
                }
                session.commitConfiguration()

                self.captureDevice = device
                self.metadataOutput = output
                self.sessionConfigured = true
                self.isPausedForResult = false

                let supportsTorch = device.hasTorch
                Task { @MainActor [weak self] in
                    guard let self, !self.isTornDown else { return }
                    self.updateVideoOrientation()
                    self.onTorchAvailability?(supportsTorch)
                    self.onStatus?(.running)
                }

                session.startRunning()
            }
        }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !isTornDown, !isPausedForResult else { return }
            for object in metadataObjects {
                if let code = object as? AVMetadataMachineReadableCodeObject,
                   let payload = code.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !payload.isEmpty {
                    isPausedForResult = true
                    if session.isRunning {
                        session.stopRunning()
                    }
                    Task { @MainActor [weak self] in
                        guard let self, !self.isTornDown else { return }
                        self.onRecognize?(payload)
                    }
                    return
                }
            }
        }
    }
}

// MARK: - QRScannerView

/// The 扫一扫 layer: live camera, pure white viewfinder & beam, torch toggle,
/// Photos picker recognition, and inline result actions for non-URL payloads.
struct QRScannerView: View {
    /// Called when the user confirms opening a URL or searching a scanned text.
    var onOpenURL: (URL) -> Void
    var onSearchText: (String) -> Void
    var onClose: () -> Void

    @State private var status: CameraScanner.ScannerStatus = .running
    @State private var torchEnabled = false
    @State private var torchAvailable = false
    @State private var scanSessionToken = 0
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isProcessingPhoto = false
    @State private var scannedTextResult: String?
    @State private var copiedFeedback = false
    @State private var photoNotice: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch status {
            case .running:
                CameraScanner(
                    scanSessionToken: scanSessionToken,
                    torchEnabled: torchEnabled,
                    onRecognize: handleRecognizedPayload,
                    onStatus: { status = $0 },
                    onTorchAvailability: { torchAvailable = $0 }
                )
                .ignoresSafeArea()

                ScannerDimmingMask()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

            case .denied:
                permissionMessage(
                    systemImage: "lock.camera",
                    text: "相机权限未开启。请在系统设置 ▸ Vela 中允许访问相机，或从右上角相册识别二维码。",
                    showsSettingsButton: true
                )

            case .unavailable:
                permissionMessage(
                    systemImage: "camera.on.rectangle",
                    text: "此设备无法使用相机扫描，你仍可从右上角选择相册图片识别二维码。",
                    showsSettingsButton: false
                )
            }

            VStack {
                topBar

                Spacer()

                if status == .running {
                    ScannerViewfinder()
                }

                Spacer()

                bottomArea
            }
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            selectedPhotoItem = nil
            recognizeFromPhoto(item)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                torchEnabled = false
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.18), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭扫码")

            Spacer()

            if status == .running, torchAvailable {
                Button {
                    BrowserHaptics.selection()
                    torchEnabled.toggle()
                } label: {
                    Image(systemName: torchEnabled ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(torchEnabled ? .black : .white)
                        .frame(width: 38, height: 38)
                        .background(
                            torchEnabled ? Color.white : Color.white.opacity(0.18),
                            in: Circle()
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(torchEnabled ? String(localized: "关闭手电筒", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "打开手电筒", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
            }

            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                HStack(spacing: 6) {
                    if isProcessingPhoto {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                    } else {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text("相册")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(.white.opacity(0.18), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isProcessingPhoto)
            .accessibilityLabel("从相册识别二维码")
        }
        .padding(.horizontal, BrowserSpacing.regular)
        .padding(.top, BrowserSpacing.compact)
    }

    @ViewBuilder
    private var bottomArea: some View {
        if let text = scannedTextResult {
            resultActionCard(for: text)
                .padding(.horizontal, BrowserSpacing.regular)
                .padding(.bottom, 34)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            VStack(spacing: 10) {
                if let photoNotice {
                    Text(photoNotice)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.68), in: Capsule())
                }

                if status == .running {
                    Text("将二维码或条形码对准取景框")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.52), in: Capsule())
                }
            }
            .padding(.bottom, 54)
        }
    }

    private func resultActionCard(for text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text("识别到文本内容")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    resumeScanning()
                } label: {
                    Text("继续扫描")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Text(text)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = text
                    BrowserHaptics.selection()
                    copiedFeedback = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copiedFeedback = false
                    }
                } label: {
                    Label(copiedFeedback ? String(localized: "已复制", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "复制内容", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    torchEnabled = false
                    onSearchText(text)
                } label: {
                    Label("搜索内容", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
    }

    private func permissionMessage(systemImage: String, text: String, showsSettingsButton: Bool) -> some View {
        VStack(spacing: BrowserSpacing.regular) {
            Image(systemName: systemImage)
                .font(.system(size: 36))
                .foregroundStyle(.white.opacity(0.75))
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.88))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            if showsSettingsButton {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("前往系统设置")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(.white, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func handleRecognizedPayload(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            resumeScanning()
            return
        }

        BrowserHaptics.lightImpact()
        photoNotice = nil

        if let url = Self.directURL(from: text) {
            torchEnabled = false
            onOpenURL(url)
            return
        }

        withAnimation(.easeOut(duration: 0.2)) {
            scannedTextResult = text
            copiedFeedback = false
        }
    }

    private func resumeScanning() {
        withAnimation(.easeOut(duration: 0.18)) {
            scannedTextResult = nil
            copiedFeedback = false
            photoNotice = nil
        }
        scanSessionToken &+= 1
    }

    private func recognizeFromPhoto(_ item: PhotosPickerItem) {
        isProcessingPhoto = true
        photoNotice = nil
        Task {
            defer {
                Task { @MainActor in isProcessingPhoto = false }
            }
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                await MainActor.run {
                    showTransientPhotoNotice(String(localized: "无法读取所选图片", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                }
                return
            }

            let payload = await Task.detached(priority: .userInitiated) {
                Self.detectBarcodePayload(in: image)
            }.value

            await MainActor.run {
                if let payload {
                    handleRecognizedPayload(payload)
                } else {
                    showTransientPhotoNotice(String(localized: "图片中未检测到二维码或条形码", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                }
            }
        }
    }

    private func showTransientPhotoNotice(_ message: String) {
        photoNotice = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if photoNotice == message {
                photoNotice = nil
            }
        }
    }

    private static func directURL(from text: String) -> URL? {
        if text.contains("://") {
            guard let url = URL(string: text),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  url.host?.isEmpty == false else {
                return nil
            }
            return url
        }

        let looksLikeBareDomain = !text.contains(" ")
            && text.contains(".")
            && text.allSatisfy(\.isASCII)
            && URL(string: "https://\(text)")?.host?.isEmpty == false

        guard looksLikeBareDomain else { return nil }
        return BrowserUrlResolver.storedUrl(text)
    }

    nonisolated private static func detectBarcodePayload(in image: UIImage) -> String? {
        guard let cgImage = image.cgImage else { return nil }

        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        if let payload = request.results?
            .compactMap({ $0.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) {
            return payload
        }

        let ciImage = CIImage(cgImage: cgImage)
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let features = detector?.features(in: ciImage) as? [CIQRCodeFeature]
        return features?
            .compactMap { $0.messageString?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
    }
}

// MARK: - Pure white viewfinder & dimming mask

private struct ScannerDimmingMask: View {
    private let side: CGFloat = 250
    private let corner: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let rect = geo.frame(in: .local)
            let hole = CGRect(
                x: (rect.width - side) / 2,
                y: (rect.height - side) / 2,
                width: side,
                height: side
            )
            Path { path in
                path.addRect(rect)
                path.addRoundedRect(in: hole, cornerSize: CGSize(width: corner, height: corner))
            }
            .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
        }
    }
}

/// Pure white corner brackets and pure white sweeping scan beam.
private struct ScannerViewfinder: View {
    @State private var beamIsDown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let side: CGFloat = 250
    private let corner: CGFloat = 18
    private let beamHeight: CGFloat = 3

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .stroke(.white.opacity(0.32), lineWidth: 1)

            ScannerCornerBrackets(cornerLength: 24, cornerRadius: corner)
                .stroke(.white, style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
                .shadow(color: .white.opacity(0.45), radius: 4)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            .white.opacity(0),
                            .white.opacity(0.88),
                            .white,
                            .white.opacity(0.88),
                            .white.opacity(0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: beamHeight)
                .shadow(color: .white.opacity(0.8), radius: 8)
                .offset(y: reduceMotion ? 0 : (beamIsDown ? side / 2 - 14 : 14 - side / 2))
                .animation(
                    BrowserMotion.scannerSweep(reduceMotion),
                    value: beamIsDown
                )
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .onAppear { beamIsDown = true }
        .accessibilityHidden(true)
    }
}

private struct ScannerCornerBrackets: Shape {
    var cornerLength: CGFloat
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(cornerRadius, min(rect.width, rect.height) / 4)
        let l = cornerLength

        // Top-left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + r + l))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + r + l, y: rect.minY))

        // Top-right
        path.move(to: CGPoint(x: rect.maxX - r - l, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + r + l))

        // Bottom-right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - r - l))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - r - l, y: rect.maxY))

        // Bottom-left
        path.move(to: CGPoint(x: rect.minX + r + l, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r - l))

        return path
    }
}
