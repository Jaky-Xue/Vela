//
//  DownloadLiveChrome.swift
//  Vela
//
//  Real-time download progress animations for the browser shell and list:
//  - Animated circular progress ring (determinate fill + indeterminate orbit
//    + start bounce + completion checkmark burst)
//  - Animated linear progress bar with live sheen
//  - Floating live download capsule in the browser shell with one-tap open
//    and jump to the downloads list.
//

import SwiftUI
import UIKit

// MARK: - Circular Progress Ring

struct DownloadProgressRingView: View {
    var progress: Double?
    var isActive: Bool
    var isCompleted: Bool = false
    var size: CGFloat = 24
    var lineWidth: CGFloat = 2.2
    var ink: Color? = nil
    var pulseToken: Int = 0

    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinAngle: Double = 0
    @State private var arrowDropOffset: CGFloat = 0
    @State private var bounceScale: CGFloat = 1.0

    private var strokeTint: Color {
        if isCompleted { return Color(uiColor: .systemGreen) }
        return palette.accent
    }

    private var foregroundInk: Color {
        if isCompleted { return Color(uiColor: .systemGreen) }
        if isActive { return palette.accent }
        return ink ?? palette.primaryText
    }

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(
                    (isActive || isCompleted ? strokeTint : foregroundInk).opacity(isActive ? 0.20 : 0.26),
                    lineWidth: lineWidth
                )

            if isCompleted {
                Circle()
                    .strokeBorder(strokeTint, lineWidth: lineWidth)
                    .transition(.opacity)
            } else if isActive {
                if let progress {
                    Circle()
                        .trim(from: 0, to: CGFloat(min(max(progress, 0.04), 1.0)))
                        .stroke(
                            strokeTint,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: progress)
                } else {
                    Circle()
                        .trim(from: 0, to: 0.32)
                        .stroke(
                            strokeTint,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(spinAngle))
                        .onAppear { startOrbitIfNeeded() }
                }
            }

            Image(systemName: isCompleted ? "checkmark" : "arrow.down")
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(foregroundInk)
                .offset(y: isActive && !isCompleted ? arrowDropOffset : 0)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .scaleEffect(bounceScale)
        .onAppear {
            if isActive && progress == nil {
                startOrbitIfNeeded()
            }
            if isActive {
                startArrowPulseIfNeeded()
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                startOrbitIfNeeded()
                startArrowPulseIfNeeded()
            } else {
                arrowDropOffset = 0
                spinAngle = 0
            }
        }
        .onChange(of: progress == nil) { _, indeterminate in
            if isActive && indeterminate {
                startOrbitIfNeeded()
            }
        }
        .onChange(of: pulseToken) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) {
                bounceScale = 1.18
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.65)) {
                    bounceScale = 1.0
                }
            }
        }
    }

    private func startOrbitIfNeeded() {
        guard !reduceMotion, isActive, progress == nil else { return }
        spinAngle = 0
        withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
            spinAngle = 360
        }
    }

    private func startArrowPulseIfNeeded() {
        guard !reduceMotion, isActive else { return }
        arrowDropOffset = -1.2
        withAnimation(.easeInOut(duration: 0.72).repeatForever(autoreverses: true)) {
            arrowDropOffset = 1.4
        }
    }
}

// MARK: - Animated Linear Progress Bar

struct DownloadLinearProgressBar: View {
    var progress: Double?
    var isRunning: Bool
    var tint: Color? = nil
    var height: CGFloat = 4

    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweepPhase: CGFloat = -0.35

    private var fillTint: Color { tint ?? palette.accent }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.controlFill)

                if let progress {
                    let barWidth = max(height, width * CGFloat(min(max(progress, 0), 1)))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [fillTint.opacity(0.85), fillTint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: barWidth)
                        .overlay {
                            if isRunning && !reduceMotion {
                                LinearGradient(
                                    colors: [.clear, .white.opacity(0.45), .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: max(28, barWidth * 0.38))
                                .offset(x: sweepPhase * (barWidth + 40))
                            }
                        }
                        .clipShape(Capsule())
                        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88), value: progress)
                } else if isRunning {
                    let pillWidth = max(36, width * 0.32)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [fillTint.opacity(0.35), fillTint, fillTint.opacity(0.35)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: pillWidth)
                        .offset(x: reduceMotion ? (width - pillWidth) / 2 : sweepPhase * (width + pillWidth) - pillWidth * 0.5)
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .onAppear { startSweepIfNeeded() }
        .onChange(of: isRunning) { _, running in
            if running { startSweepIfNeeded() }
        }
    }

    private func startSweepIfNeeded() {
        guard isRunning, !reduceMotion else { return }
        sweepPhase = -0.35
        withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) {
            sweepPhase = 1.15
        }
    }
}

// MARK: - Animated Chrome Download Button

struct DownloadToolbarButton: View {
    var progress: Double?
    var isActive: Bool
    var isRecentlyCompleted: Bool
    var activeCount: Int
    var pulseToken: Int
    var ink: Color
    var action: () -> Void

    @Environment(\.browserPalette) private var palette

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                DownloadProgressRingView(
                    progress: progress,
                    isActive: isActive,
                    isCompleted: !isActive && isRecentlyCompleted,
                    size: 23,
                    lineWidth: 2.0,
                    ink: ink,
                    pulseToken: pulseToken
                )

                if isActive && activeCount > 1 {
                    Text("\(min(activeCount, 9))")
                        .font(.system(size: 9, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 14, height: 14)
                        .background(palette.accent, in: Circle())
                        .offset(x: 5, y: -4)
                }
            }
            .frame(width: BrowserControlSize.chromeSlot, height: BrowserControlSize.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromeButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityLabel(
            isActive
                ? "下载中，\(activeCount) 个任务"
                : (isRecentlyCompleted ? "下载已完成，查看下载列表" : "下载")
        )
    }
}

// MARK: - Floating Real-Time Download Banner

struct DownloadLiveBanner: View {
    var activeTasks: [DownloadTask]
    var aggregateProgress: Double?
    var aggregateSpeed: Int64
    var latestActivity: DownloadActivityEvent?
    var transferMetrics: [String: DownloadTransferMetrics]
    var pulseToken: Int
    var onOpenList: () -> Void
    var onOpenFile: (URL) -> Void
    var onDismiss: () -> Void

    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDownloading: Bool { !activeTasks.isEmpty }
    private var primaryTask: DownloadTask? { activeTasks.first }

    private var isCompletedEvent: Bool {
        !isDownloading && latestActivity?.kind == .completed
    }

    private var isFailedEvent: Bool {
        !isDownloading && latestActivity?.kind == .failed
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                leadingIcon

                VStack(alignment: .leading, spacing: 2) {
                    Text(headlineText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(subtitleText)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(isFailedEvent ? Color(uiColor: .systemRed) : palette.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailingControls
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if isDownloading {
                DownloadLinearProgressBar(
                    progress: aggregateProgress,
                    isRunning: true,
                    height: 3
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: 460)
        .browserFloatingChrome(
            radius: 18,
            material: .regularMaterial,
            tintStrength: 0.36,
            elevation: .floating,
            interactive: false
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture {
            onOpenList()
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var leadingIcon: some View {
        if isDownloading {
            DownloadProgressRingView(
                progress: aggregateProgress,
                isActive: true,
                isCompleted: false,
                size: 30,
                lineWidth: 2.6,
                pulseToken: pulseToken
            )
        } else if isCompletedEvent {
            DownloadProgressRingView(
                progress: 1,
                isActive: false,
                isCompleted: true,
                size: 30,
                lineWidth: 2.6,
                pulseToken: pulseToken
            )
        } else {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color(uiColor: .systemRed), in: Circle())
        }
    }

    @ViewBuilder
    private var trailingControls: some View {
        HStack(spacing: 6) {
            if isCompletedEvent, let url = latestActivity?.destinationUrl,
               FileManager.default.fileExists(atPath: url.path) {
                Button {
                    onOpenFile(url)
                } label: {
                    Text("打开")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(JellyPressButtonStyle())
            } else {
                Button {
                    onOpenList()
                } label: {
                    Text("查看")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(JellyPressButtonStyle())
            }

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(palette.controlFill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("隐藏下载提示")
        }
    }

    private var headlineText: String {
        if let primary = primaryTask {
            if activeTasks.count > 1 {
                return "正在下载 \(activeTasks.count) 个文件 · \(primary.displayName)"
            }
            return primary.displayName
        }
        if isCompletedEvent {
            return latestActivity?.fileName ?? "下载完成"
        }
        return latestActivity?.fileName ?? "下载失败"
    }

    private var subtitleText: String {
        if let primary = primaryTask {
            var parts: [String] = []
            if let pct = aggregateProgress {
                parts.append("\(Int((pct * 100).rounded()))%")
            } else {
                parts.append("下载中")
            }
            if activeTasks.count == 1 && primary.receivedBytes > 0 {
                parts.append(primary.displaySize)
            }
            if aggregateSpeed > 0 {
                parts.append(ByteCountFormatter.string(fromByteCount: aggregateSpeed, countStyle: .file) + "/s")
            }
            if activeTasks.count == 1, let eta = transferMetrics[primary.guid]?.formattedETA {
                parts.append(eta)
            }
            return parts.joined(separator: " · ")
        }
        if isCompletedEvent {
            return "下载完成 · 点击打开或查看下载列表"
        }
        return latestActivity?.message ?? "下载未完成 · 点击查看详情"
    }
}
