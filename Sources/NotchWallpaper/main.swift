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

enum ScreenSelectionMode {
    case automatic
    case index(Int)
    case name(String)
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

func printUsage() {
    print("""
    Usage: notchwall <input_image> [options]

    Options:
        -o, --output <path>     输出路径 (默认: input_notched.jpg)
        -h, --height <pixels>   手动指定黑色区域高度
        --auto                  自动检测屏幕安全区高度 (默认)
        --menu                  使用目标屏幕真实菜单栏高度
        --fullscreen            全屏模式高度 (0, 不添加黑边)
        --fade                  开启全宽绚彩渐变效果（以刘海中心向两侧变化）
        --fade-speed <0~1>      渐变速度: 0=最开始慢速, 1=快速（默认: 0.5）
        --screen-index <n>      指定目标屏幕序号（从 1 开始）
        --screen-name <text>    按屏幕名称模糊匹配目标屏幕
        --list-screens          列出可用屏幕并退出
        --no-fade               关闭绚彩渐变效果 (默认)

    Examples:
        notchwall wallpaper.jpg
        notchwall wallpaper.jpg --auto
        notchwall wallpaper.jpg --fade
        notchwall wallpaper.jpg --fade --fade-speed 0.3
        notchwall wallpaper.jpg -h 38 -o ~/Desktop/wall_dark.jpg
        notchwall wallpaper.jpg --menu
        notchwall wallpaper.jpg --screen-index 2 --fade
        notchwall wallpaper.jpg --list-screens
    """)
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

func listAvailableScreens() {
    let screens = NSScreen.screens
    if screens.isEmpty {
        print("No screens found.")
        return
    }

    for (index, screen) in screens.enumerated() {
        let frame = screen.frame
        let scale = screen.backingScaleFactor
        let menuBarHeight = Int(resolveMenuBarHeightPixels(screen: screen, outputHeight: Int(round(frame.height * max(scale, 1)))))
        let safeTop: Int
        if #available(macOS 12.0, *) {
            safeTop = Int(round(screen.safeAreaInsets.top))
        } else {
            safeTop = 0
        }
        print("[\(index + 1)] \(screenLabel(screen, fallback: index)) frame=\(Int(frame.width))x\(Int(frame.height)) scale=\(String(format: "%.2f", scale)) menuBar=\(menuBarHeight)px safeTop=\(safeTop)pt")
    }
}

func resolveTargetScreen(selection: ScreenSelectionMode) -> NSScreen? {
    let screens = NSScreen.screens
    guard !screens.isEmpty else {
        return nil
    }

    switch selection {
    case .automatic:
        if let main = NSScreen.main {
            return main
        }
        if let menuBarScreen = screens.enumerated().first(where: { resolveMenuBarHeightPixels(screen: $0.element, outputHeight: Int(round($0.element.frame.height * max($0.element.backingScaleFactor, 1)))) > 0 })?.element {
            return menuBarScreen
        }
        return screens.first
    case .index(let requestedIndex):
        let resolvedIndex = requestedIndex - 1
        guard screens.indices.contains(resolvedIndex) else {
            print("Error: 屏幕序号超出范围，共 \(screens.count) 个屏幕")
            exit(1)
        }
        return screens[resolvedIndex]
    case .name(let query):
        let lowered = query.lowercased()
        if let matched = screens.enumerated().first(where: { screenLabel($0.element, fallback: $0.offset).lowercased().contains(lowered) })?.element {
            return matched
        }
        print("Error: 未找到名称包含 \"\(query)\" 的屏幕")
        exit(1)
    }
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

func processImage(inputPath: String, outputPath: String, notchHeightMode: NotchHeightMode, useFade: Bool, fadeSpeed: CGFloat, screenSelection: ScreenSelectionMode) {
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
        print("Error: 无法读取图片: \(inputPath)")
        exit(1)
    }

    let inputWidth = cgImage.width
    let inputHeight = cgImage.height
    let screen = resolveTargetScreen(selection: screenSelection)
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
        print("Error: 无法创建图形上下文")
        exit(1)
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
        print("Error: 无法生成输出图片")
        exit(1)
    }

    // 保存图片
    let outputURL = URL(fileURLWithPath: outputPath)

    guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, outputImageFormat.type, 1, nil) else {
        print("Error: 无法创建输出文件")
        exit(1)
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

    if CGImageDestinationFinalize(destination) {
        print("✅ 完成: \(outputPath)")
    } else {
        print("Error: 保存失败")
        exit(1)
    }
}

// MARK: - Main

let arguments = CommandLine.arguments

if arguments.count < 2 || arguments.contains("-help") || arguments.contains("--help") {
    printUsage()
    exit(0)
}

let inputPath = arguments[1]
var outputPath: String?
var notchHeightMode: NotchHeightMode = .auto
var useFade = false
var fadeSpeed: CGFloat = 0.5
var screenSelection: ScreenSelectionMode = .automatic

// 解析参数
var i = 2
while i < arguments.count {
    let arg = arguments[i]
    switch arg {
    case "-o", "--output":
        if i + 1 < arguments.count {
            outputPath = arguments[i + 1]
            i += 1
        }
    case "-h", "--height":
        if i + 1 < arguments.count, let h = Double(arguments[i + 1]) {
            notchHeightMode = .manual(CGFloat(h))
            i += 1
        }
    case "--auto":
        notchHeightMode = .auto
    case "--menu":
        notchHeightMode = .menuBar
    case "--fullscreen":
        notchHeightMode = .manual(0)
    case "--fade":
        useFade = true
    case "--fade-speed":
        if i + 1 < arguments.count, let v = Double(arguments[i + 1]) {
            fadeSpeed = clamp01(CGFloat(v))
            i += 1
        }
    case "--screen-index":
        if i + 1 < arguments.count, let v = Int(arguments[i + 1]), v > 0 {
            screenSelection = .index(v)
            i += 1
        }
    case "--screen-name":
        if i + 1 < arguments.count {
            screenSelection = .name(arguments[i + 1])
            i += 1
        }
    case "--list-screens":
        listAvailableScreens()
        exit(0)
    case "--no-fade":
        useFade = false
    default:
        break
    }
    i += 1
}

// 默认输出路径
if outputPath == nil {
    let url = URL(fileURLWithPath: inputPath)
    let filename = url.deletingPathExtension().lastPathComponent
    let ext = url.pathExtension
    outputPath = "\(filename)_notched.\(ext)"
}

processImage(
    inputPath: inputPath,
    outputPath: outputPath!,
    notchHeightMode: notchHeightMode,
    useFade: useFade,
    fadeSpeed: fadeSpeed,
    screenSelection: screenSelection
)
