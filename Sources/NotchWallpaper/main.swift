import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let MENU_BAR_FALLBACK_HEIGHT: CGFloat = 38
let AUTO_FALLBACK_HEIGHT: CGFloat = MENU_BAR_FALLBACK_HEIGHT

enum NotchHeightMode {
    case auto
    case menuBar
    case manual(CGFloat)
}

enum TopBandMode {
    case notched
    case menuBarOnly
}

struct NotchRegionPixels {
    let left: CGFloat
    let right: CGFloat
}

struct VibrantGradientStyle {
    let leftHueBase: CGFloat
    let rightHueBase: CGFloat
    let waveFreq: CGFloat
    let waveAmp: CGFloat
}

struct RenderTarget {
    let width: Int
    let height: Int
    let screen: NSScreen?
}

func clamp01(_ value: CGFloat) -> CGFloat {
    return max(0, min(1, value))
}

func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
    return a + (b - a) * clamp01(t)
}

func screenLabel(_ screen: NSScreen, fallback index: Int) -> String {
    if #available(macOS 10.15, *) {
        let name = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            return name
        }
    }
    return "Display \(index + 1)"
}

func resolveTargetScreenAutomatically() -> NSScreen? {
    let screens = NSScreen.screens
    if screens.isEmpty {
        return nil
    }

    if let main = NSScreen.main {
        return main
    }

    if let menuBarScreen = screens.enumerated().first(where: { resolveMenuBarHeightPixels(screen: $0.element, outputHeight: Int(round($0.element.frame.height * max($0.element.backingScaleFactor, 1)))) > 0 })?.element {
        return menuBarScreen
    }

    return screens.first
}

func resolveMenuBarHeightPixels(screen: NSScreen, outputHeight: Int) -> CGFloat {
    let topInsetPoints = screen.frame.maxY - screen.visibleFrame.maxY
    if topInsetPoints > 0 {
        let pixelsPerPoint = CGFloat(outputHeight) / max(screen.frame.height, 1)
        let resolvedHeight = round(topInsetPoints * pixelsPerPoint)
        if resolvedHeight > 0 {
            return resolvedHeight
        }
    }

    let scale = max(screen.backingScaleFactor, 1)
    return round(MENU_BAR_FALLBACK_HEIGHT * scale)
}

func resolveAutoTopBand(screen: NSScreen?, imageHeight: Int) -> (height: CGFloat, mode: TopBandMode) {
    guard let screen else {
        print("Warning: 无法获取屏幕信息，回退到 \(Int(AUTO_FALLBACK_HEIGHT))px")
        return (AUTO_FALLBACK_HEIGHT, .notched)
    }

    let menuBarHeight = resolveMenuBarHeightPixels(screen: screen, outputHeight: imageHeight)

    let topSafeInset: CGFloat
    if #available(macOS 12.0, *) {
        topSafeInset = screen.safeAreaInsets.top
    } else {
        print("Warning: 当前系统低于 macOS 12，无法读取 safe area，回退到 \(Int(AUTO_FALLBACK_HEIGHT))px")
        return (AUTO_FALLBACK_HEIGHT, .notched)
    }
    if topSafeInset <= 0 {
        print("检测到当前屏幕无刘海影响，使用菜单栏高度: \(Int(menuBarHeight))px")
        return (menuBarHeight, .menuBarOnly)
    }

    let screenHeightPoints = screen.frame.height
    guard screenHeightPoints > 0 else {
        print("Warning: 屏幕高度异常，回退到 \(Int(AUTO_FALLBACK_HEIGHT))px")
        return (AUTO_FALLBACK_HEIGHT, .notched)
    }

    // 将屏幕点坐标的 safe area 映射到输出图片像素高度
    let pixelsPerPoint = CGFloat(imageHeight) / screenHeightPoints
    let resolvedHeight = round(topSafeInset * pixelsPerPoint)

    if resolvedHeight <= 0 {
        print("Warning: 自动计算结果异常，回退到 \(Int(AUTO_FALLBACK_HEIGHT))px")
        return (AUTO_FALLBACK_HEIGHT, .notched)
    }

    let finalHeight = max(menuBarHeight, resolvedHeight)
    print("自动检测安全区: \(Int(topSafeInset))pt -> \(Int(resolvedHeight))px，菜单栏高度: \(Int(menuBarHeight))px，最终使用高度: \(Int(finalHeight))px")
    return (finalHeight, .notched)
}

func resolveNotchRegionPixels(imageWidth: Int, screen: NSScreen) -> NotchRegionPixels? {
    if #available(macOS 12.0, *) {
        guard let leftArea = screen.auxiliaryTopLeftArea,
              let rightArea = screen.auxiliaryTopRightArea else {
            return nil
        }

        let frame = screen.frame
        guard frame.width > 0 else {
            return nil
        }

        var notchLeftPt = leftArea.maxX - frame.minX
        var notchRightPt = rightArea.minX - frame.minX

        if notchRightPt <= notchLeftPt {
            let notchWidthPt = frame.width - leftArea.width - rightArea.width
            guard notchWidthPt > 0 else {
                return nil
            }
            notchLeftPt = (frame.width - notchWidthPt) / 2
            notchRightPt = notchLeftPt + notchWidthPt
        }

        let scaleX = CGFloat(imageWidth) / frame.width
        let leftPx = max(0, min(CGFloat(imageWidth), round(notchLeftPt * scaleX)))
        let rightPx = max(0, min(CGFloat(imageWidth), round(notchRightPt * scaleX)))

        guard rightPx > leftPx else {
            return nil
        }

        return NotchRegionPixels(left: leftPx, right: rightPx)
    }

    return nil
}

func smoothstep(_ t: CGFloat) -> CGFloat {
    let x = max(0, min(1, t))
    return x * x * (3 - 2 * x)
}

func makeRandomVibrantGradientStyle() -> VibrantGradientStyle {
    // 每次运行随机一套配色，保证两侧颜色不同
    let leftHueBase = CGFloat.random(in: 0...1)
    var rightHueBase = CGFloat.random(in: 0...1)
    if abs(rightHueBase - leftHueBase) < 0.15 {
        rightHueBase = (rightHueBase + 0.33).truncatingRemainder(dividingBy: 1)
    }

    return VibrantGradientStyle(
        leftHueBase: leftHueBase,
        rightHueBase: rightHueBase,
        waveFreq: CGFloat.random(in: 4...9),
        waveAmp: CGFloat.random(in: 0.06...0.14)
    )
}

func resolveRenderTarget(inputWidth: Int, inputHeight: Int, screen: NSScreen?) -> RenderTarget {
    guard let screen else {
        return RenderTarget(width: inputWidth, height: inputHeight, screen: nil)
    }

    let scale = max(screen.backingScaleFactor, 1)
    let targetWidth = max(1, Int(round(screen.frame.width * scale)))
    let targetHeight = max(1, Int(round(screen.frame.height * scale)))
    return RenderTarget(width: targetWidth, height: targetHeight, screen: screen)
}

func aspectFillRect(sourceWidth: Int, sourceHeight: Int, targetWidth: Int, targetHeight: Int) -> CGRect {
    let sourceSize = CGSize(width: max(1, sourceWidth), height: max(1, sourceHeight))
    let targetSize = CGSize(width: max(1, targetWidth), height: max(1, targetHeight))
    let scale = max(targetSize.width / sourceSize.width, targetSize.height / sourceSize.height)
    let drawWidth = sourceSize.width * scale
    let drawHeight = sourceSize.height * scale
    let originX = (targetSize.width - drawWidth) / 2
    let originY = (targetSize.height - drawHeight) / 2
    return CGRect(x: originX, y: originY, width: drawWidth, height: drawHeight)
}

func outputFormat(for outputPath: String) -> (type: CFString, orientation: UInt32) {
    let ext = URL(fileURLWithPath: outputPath).pathExtension.lowercased()
    switch ext {
    case "png":
        return (UTType.png.identifier as CFString, 1)
    case "jpg", "jpeg", "":
        return (UTType.jpeg.identifier as CFString, 1)
    default:
        print("Warning: 不支持的输出扩展名 .\(ext)，将按 JPEG 保存")
        return (UTType.jpeg.identifier as CFString, 1)
    }
}

func drawTopBandWithVibrantGradient(
    context: CGContext,
    imageWidth: Int,
    imageHeight: Int,
    notchHeight: CGFloat,
    notchRegion: NotchRegionPixels,
    style: VibrantGradientStyle,
    fadeSpeed: CGFloat
) {
    let width = CGFloat(imageWidth)
    let topY = CGFloat(imageHeight) - notchHeight
    guard width > 0 else {
        return
    }

    let blackLeft = max(0, min(width, notchRegion.left))
    let blackRight = max(0, min(width, notchRegion.right))
    guard blackRight > blackLeft else {
        return
    }

    // 中间刘海区域保持纯黑，确保遮挡
    context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: blackLeft, y: topY, width: blackRight - blackLeft, height: notchHeight))

    let leftSpan = max(1, blackLeft)
    let rightSpan = max(1, width - blackRight)

    // 0=最开始慢速，1=快速版
    let speed = clamp01(fadeSpeed)
    let progressExp = lerp(1.0, 0.42, speed)
    let hueProgressWeight = lerp(0.32, 0.40, speed)
    let saturationScale = lerp(0.96, 0.98, speed)
    let brightnessScale = lerp(0.96, 0.98, speed)
    let saturationExp = lerp(0.85, 0.21, speed)
    let brightnessExp = lerp(1.0, 0.3024, speed)

    // 从黑色中心向两侧连续渐变到绚彩
    let start = 0
    let end = Int(ceil(width))
    for x in start..<end {
        let fx = CGFloat(x) + 0.5
        if fx >= blackLeft && fx <= blackRight {
            continue
        }

        let t: CGFloat
        if fx < blackLeft {
            t = smoothstep((blackLeft - fx) / leftSpan) // 0(黑边缘) -> 1(最左)
        } else {
            t = smoothstep((fx - blackRight) / rightSpan) // 0(黑边缘) -> 1(最右)
        }
        let tBlend = pow(t, progressExp)

        let linear = fx / max(width, 1) // 0(左) -> 1(右)
        let sideHueBase = fx < blackLeft ? style.leftHueBase : style.rightHueBase

        // hue 由侧边基色 + 渐变进度 + 横向波动共同驱动
        var hue = sideHueBase
            + hueProgressWeight * tBlend
            + 0.12 * linear
            + style.waveAmp * sin((linear * style.waveFreq + tBlend * (style.waveFreq - 1)) * .pi)
        hue = hue - floor(hue)

        // t=0 贴着黑色区域时保持纯黑；速度参数控制拉满快慢
        let saturation = min(1, saturationScale * pow(t, saturationExp))
        let brightness = min(1, brightnessScale * pow(t, brightnessExp))
        let alpha = 1.0

        let color = NSColor(
            calibratedHue: hue,
            saturation: min(1, max(0, saturation)),
            brightness: min(1, max(0, brightness)),
            alpha: min(1, max(0, alpha))
        )
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: CGFloat(x), y: topY, width: 1, height: notchHeight))
    }
}

func drawFullWidthVibrantGradient(
    context: CGContext,
    imageWidth: Int,
    imageHeight: Int,
    bandHeight: CGFloat,
    style: VibrantGradientStyle,
    fadeSpeed: CGFloat
) {
    let width = CGFloat(imageWidth)
    let topY = CGFloat(imageHeight) - bandHeight
    guard width > 0 else {
        return
    }

    let speed = clamp01(fadeSpeed)
    let hueSweep = lerp(0.18, 0.36, speed)
    let hueMix = lerp(0.45, 0.75, speed)
    let waveStrength = lerp(0.06, 0.16, speed)
    let saturationFloor = lerp(0.78, 0.88, speed)
    let brightnessFloor = lerp(0.84, 0.92, speed)

    let start = 0
    let end = Int(ceil(width))
    for x in start..<end {
        let fx = CGFloat(x) + 0.5
        let linear = fx / max(width, 1)
        let blend = smoothstep(linear)

        var hue = style.leftHueBase
            + hueSweep * linear
            + hueMix * blend * (style.rightHueBase - style.leftHueBase)
            + waveStrength * sin((linear * style.waveFreq + blend * (style.waveFreq - 1)) * .pi)
        hue = hue - floor(hue)

        let saturation = min(1, saturationFloor + 0.18 * sin((linear * (style.waveFreq + 1.3)) * .pi))
        let brightness = min(1, brightnessFloor + 0.12 * cos((linear * (style.waveFreq - 0.7)) * .pi))

        let color = NSColor(
            calibratedHue: hue,
            saturation: max(0, saturation),
            brightness: max(0, brightness),
            alpha: 1
        )
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: CGFloat(x), y: topY, width: 1, height: bandHeight))
    }
}

enum WallpaperProcessingError: Error, LocalizedError {
    case invalidInput(path: String)
    case contextCreationFailed(width: Int, height: Int)
    case missingOutputImage
    case destinationCreationFailed
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .invalidInput(let path):
            return "无法读取图片：\(path)"
        case .contextCreationFailed(let width, let height):
            return "无法创建位图上下文（\(width)x\(height)）"
        case .missingOutputImage:
            return "处理完成但未生成输出图像"
        case .destinationCreationFailed:
            return "无法创建输出文件"
        case .saveFailed:
            return "输出保存失败"
        }
    }
}

func processImage(inputPath: String, outputPath: String, notchHeightMode: NotchHeightMode, useFade: Bool, fadeSpeed: CGFloat) throws {
    // 读取输入图片
    let inputURL: URL
    if inputPath.hasPrefix("/") {
        inputURL = URL(fileURLWithPath: inputPath)
    } else {
        inputURL = URL(fileURLWithPath: inputPath, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)).standardizedFileURL
    }

    guard
          let imageSource = CGImageSourceCreateWithURL(inputURL as CFURL, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
        throw WallpaperProcessingError.invalidInput(path: inputPath)
    }

    let inputWidth = cgImage.width
    let inputHeight = cgImage.height
    let screen = resolveTargetScreenAutomatically()
    let renderTarget = resolveRenderTarget(inputWidth: inputWidth, inputHeight: inputHeight, screen: screen)
    let width = renderTarget.width
    let height = renderTarget.height

    let notchHeight: CGFloat
    let topBandMode: TopBandMode
    switch notchHeightMode {
    case .auto:
        let resolved = resolveAutoTopBand(screen: screen, imageHeight: height)
        notchHeight = resolved.height
        topBandMode = resolved.mode
    case .menuBar:
        if let screen {
            notchHeight = resolveMenuBarHeightPixels(screen: screen, outputHeight: height)
        } else {
            notchHeight = AUTO_FALLBACK_HEIGHT
        }
        topBandMode = .menuBarOnly
    case .manual(let manualHeight):
        notchHeight = manualHeight
        topBandMode = manualHeight > 0 ? .notched : .menuBarOnly
    }

    // 获取图片属性
    let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any]
    let inputOrientation = properties?[kCGImagePropertyOrientation as String] as? UInt32 ?? 1
    let outputImageFormat = outputFormat(for: outputPath)

    print("原图尺寸: \(inputWidth)x\(inputHeight)")
    print("输出尺寸: \(width)x\(height)")
    if let screen, let index = NSScreen.screens.firstIndex(of: screen) {
        print("目标屏幕: [\(index + 1)] \(screenLabel(screen, fallback: index))")
    }
    print("刘海高度: \(Int(notchHeight))px")
    print("渐变模式: \(useFade ? "开启" : "关闭")")
    print("输出格式: \(outputImageFormat.type == UTType.png.identifier as CFString ? "PNG" : "JPEG")")
    if useFade {
        print("渐变速度: \(String(format: "%.2f", clamp01(fadeSpeed)))")
    }

    // 创建位图上下文
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw WallpaperProcessingError.contextCreationFailed(width: width, height: height)
    }

    // 绘制原图
    let drawRect = aspectFillRect(
        sourceWidth: inputWidth,
        sourceHeight: inputHeight,
        targetWidth: width,
        targetHeight: height
    )
    context.interpolationQuality = .high
    context.draw(cgImage, in: drawRect)

    // 在顶部绘制黑色矩形
    if notchHeight > 0 {
        if useFade {
            let gradientStyle = makeRandomVibrantGradientStyle()
            if topBandMode == .menuBarOnly {
                drawFullWidthVibrantGradient(
                    context: context,
                    imageWidth: width,
                    imageHeight: height,
                    bandHeight: notchHeight,
                    style: gradientStyle,
                    fadeSpeed: fadeSpeed
                )
            } else {
                let notchRegion: NotchRegionPixels
                if let screen, let resolved = resolveNotchRegionPixels(imageWidth: width, screen: screen) {
                    notchRegion = resolved
                } else {
                    // 回退：无法读到刘海横向区域时，按居中估算黑色遮挡区域
                    let fallbackWidth = min(CGFloat(width) * 0.18, max(120, notchHeight * 6))
                    let center = CGFloat(width) / 2
                    notchRegion = NotchRegionPixels(left: center - fallbackWidth / 2, right: center + fallbackWidth / 2)
                    print("Warning: 无法读取刘海横向区域，使用居中估算黑色区域")
                }

                drawTopBandWithVibrantGradient(
                    context: context,
                    imageWidth: width,
                    imageHeight: height,
                    notchHeight: notchHeight,
                    notchRegion: notchRegion,
                    style: gradientStyle,
                    fadeSpeed: fadeSpeed
                )
            }
            print("绚彩配色: left=\(String(format: "%.3f", gradientStyle.leftHueBase)), right=\(String(format: "%.3f", gradientStyle.rightHueBase))")
        } else {
            let notchRect = CGRect(x: 0, y: CGFloat(height) - notchHeight, width: CGFloat(width), height: notchHeight)
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(notchRect)
        }
    }

    // 获取处理后的图片
    guard let outputImage = context.makeImage() else {
        throw WallpaperProcessingError.missingOutputImage
    }

    // 保存图片
    let outputURL = URL(fileURLWithPath: outputPath)

    guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, outputImageFormat.type, 1, nil) else {
        throw WallpaperProcessingError.destinationCreationFailed
    }

    // 复制原图的元数据
    var finalProperties: [String: Any] = [
        kCGImagePropertyOrientation as String: outputImageFormat.orientation
    ]
    if outputImageFormat.type == UTType.jpeg.identifier as CFString {
        finalProperties[kCGImageDestinationLossyCompressionQuality as String] = 0.95
    }

    // 图片已经按最终朝向重新绘制，避免把原图 orientation 原样带到输出里导致重复旋转。
    _ = inputOrientation

    CGImageDestinationAddImage(destination, outputImage, finalProperties as CFDictionary)

    if !CGImageDestinationFinalize(destination) {
        throw WallpaperProcessingError.saveFailed
    }
}

enum MenuBarAppError: Error, LocalizedError {
    case downloadFailed

    var errorDescription: String? {
        switch self {
        case .downloadFailed:
            return "下载随机壁纸失败"
        }
    }
}

final class WallpaperMenuBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var isProcessing = false
    private let workDirectory: URL = {
        let picturesURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures")
        return picturesURL.appendingPathComponent("NoNotchWallpaper", isDirectory: true)
    }()

    override init() {
        super.init()
        guard let button = statusItem.button else { return }

        button.title = "NW"
        button.toolTip = "左键：随机换壁纸  右键：菜单"
        if let image = NSImage(systemSymbolName: "photo", accessibilityDescription: "No Notch Wallpaper") {
            image.isTemplate = true
            button.image = image
            button.title = ""
        }
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            refreshWallpaper()
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            refreshWallpaper()
        }
    }

    @objc private func refreshFromMenu() {
        refreshWallpaper()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "随机更新壁纸", action: #selector(refreshFromMenu), keyEquivalent: "r"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func setBusy(_ busy: Bool) {
        isProcessing = busy
        guard let button = statusItem.button else { return }

        if busy {
            button.toolTip = "正在下载并处理随机壁纸..."
            button.alphaValue = 0.6
        } else {
            button.toolTip = "左键：随机换壁纸  右键：菜单"
            button.alphaValue = 1.0
        }
    }

    private func refreshWallpaper() {
        guard !isProcessing else { return }
        setBusy(true)

        do {
            try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        } catch {
            setBusy(false)
            print("Error: 创建目录失败: \(error.localizedDescription)")
            NSSound.beep()
            return
        }

        let renderTarget = resolveRenderTarget(inputWidth: 3024, inputHeight: 1964, screen: resolveTargetScreenAutomatically())
        let width = max(1200, renderTarget.width)
        let height = max(800, renderTarget.height)

        let timestamp = Int(Date().timeIntervalSince1970)
        let sourceURL = workDirectory.appendingPathComponent("wallpaper_source_\(timestamp).jpg")
        let outputURL = workDirectory.appendingPathComponent("wallpaper_notch_\(timestamp).jpg")

        downloadRandomWallpaper(width: width, height: height, destination: sourceURL) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.setBusy(false)
                print("Error: \(error.localizedDescription)")
                NSSound.beep()
            case .success:
                self.processAndApplyWallpaper(inputURL: sourceURL, outputURL: outputURL) { processResult in
                    self.setBusy(false)
                    switch processResult {
                    case .failure(let error):
                        print("Error: \(error.localizedDescription)")
                        NSSound.beep()
                    case .success:
                        self.cleanupOldOutputs(keeping: sourceURL, outputURL: outputURL)
                    }
                }
            }
        }
    }

    private func downloadRandomWallpaper(width: Int, height: Int, destination: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        let randomToken = UUID().uuidString
        guard let url = URL(string: "https://picsum.photos/\(width)/\(height).jpg?random=\(randomToken)") else {
            completion(.failure(MenuBarAppError.downloadFailed))
            return
        }

        let task = URLSession.shared.downloadTask(with: url) { tempURL, _, error in
            if let error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let tempURL else {
                DispatchQueue.main.async { completion(.failure(MenuBarAppError.downloadFailed)) }
                return
            }
            do {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: tempURL, to: destination)
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
        task.resume()
    }

    private func processAndApplyWallpaper(inputURL: URL, outputURL: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try processImage(
                    inputPath: inputURL.path,
                    outputPath: outputURL.path,
                    notchHeightMode: .auto,
                    useFade: true,
                    fadeSpeed: 0.3
                )
                DispatchQueue.main.async {
                    do {
                        try self.applyWallpaper(from: outputURL)
                        completion(.success(()))
                    } catch {
                        completion(.failure(error))
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
    }

    private func applyWallpaper(from url: URL) throws {
        for screen in NSScreen.screens {
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
        }
    }

    private func cleanupOldOutputs(keeping sourceURL: URL, outputURL: URL) {
        guard let items = try? FileManager.default.contentsOfDirectory(at: workDirectory, includingPropertiesForKeys: nil) else {
            return
        }

        for fileURL in items {
            let name = fileURL.lastPathComponent
            if name.hasPrefix("wallpaper_source_") || name.hasPrefix("wallpaper_notch_") {
                if fileURL != sourceURL && fileURL != outputURL {
                    try? FileManager.default.removeItem(at: fileURL)
                }
            }
        }
    }
}

final class WallpaperMenuBarAppDelegate: NSObject, NSApplicationDelegate {
    private var controller: WallpaperMenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = WallpaperMenuBarController()
    }
}

var menuBarAppDelegateHolder: WallpaperMenuBarAppDelegate?

func runMenuBarApp() {
    let app = NSApplication.shared
    let delegate = WallpaperMenuBarAppDelegate()
    menuBarAppDelegateHolder = delegate
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}

runMenuBarApp()
