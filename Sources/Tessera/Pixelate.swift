import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers

enum PixelStyle: String, CaseIterable, Identifiable {
    case sharp = "Sharp"        // every screen pixel used
    case chunky = "Chunky"      // 80×64 blocks, doubled
    case line = "Line art"      // thin bright strokes on a dark ground
    var id: String { rawValue }
}

enum FitMode: String, CaseIterable, Identifiable {
    case fill = "Fill"          // crop to cover the screen
    case fit = "Fit"            // whole picture, black bars
    var id: String { rawValue }
}

struct PixelSettings: Equatable {
    var style: PixelStyle = .sharp
    var fit: FitMode = .fill
    var colors: Double = 48
    var focus: Double = 0.35    // where the crop sits along the axis that overflows (0 = top/left)
    var vivid: Double = 1.2
}

enum Pixelator {
    static let width = 160, height = 128
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let context = CIContext(options: [.workingColorSpace: srgb])

    static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 2048]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func load(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Turns any picture into a 160×128 screen image.
    static func render(_ source: CGImage, _ s: PixelSettings) -> CGImage? {
        let tw = s.style == .chunky ? width / 2 : width
        let th = s.style == .chunky ? height / 2 : height
        var img = CIImage(cgImage: source)
        let sw = img.extent.width, sh = img.extent.height
        guard sw > 0, sh > 0 else { return nil }

        if s.style == .line {
            // grow hairline strokes before shrinking, so they survive the downscale
            let mono = CIFilter.colorControls(); mono.inputImage = img; mono.saturation = 0; mono.contrast = 1; mono.brightness = 0
            let grow = CIFilter.morphologyMaximum(); grow.inputImage = mono.outputImage; grow.radius = Float(max(1, min(sw, sh) / 700))
            img = (grow.outputImage ?? img).cropped(to: CGRect(x: 0, y: 0, width: sw, height: sh))
        }

        let scale = s.fit == .fill ? max(CGFloat(tw) / sw, CGFloat(th) / sh) : min(CGFloat(tw) / sw, CGFloat(th) / sh)
        let lanczos = CIFilter.lanczosScaleTransform(); lanczos.inputImage = img; lanczos.scale = Float(scale); lanczos.aspectRatio = 1
        img = lanczos.outputImage ?? img
        let e = img.extent
        let overX = e.width - CGFloat(tw), overY = e.height - CGFloat(th)
        let fx = (s.fit == .fill && overX > 0.5) ? s.focus : 0.5
        let fy = (s.fit == .fill && overY > 0.5) ? s.focus : 0.5
        img = img.transformed(by: CGAffineTransform(translationX: (-overX * fx - e.minX).rounded(), y: (-overY * (1 - fy) - e.minY).rounded()))
        let frame = CGRect(x: 0, y: 0, width: tw, height: th)
        img = img.composited(over: CIImage(color: .black).cropped(to: frame)).cropped(to: frame)

        switch s.style {
        case .line:
            let lift = CIFilter.exposureAdjust(); lift.inputImage = img; lift.ev = 0.6
            // pull the black point down first, so lifting faint strokes doesn't also lift background noise
            let floor = CIFilter.colorMatrix(); floor.inputImage = lift.outputImage; floor.biasVector = CIVector(x: -0.05, y: -0.05, z: -0.05, w: 0)
            let gamma = CIFilter.gammaAdjust(); gamma.inputImage = floor.outputImage; gamma.power = 0.6
            img = (gamma.outputImage ?? img).cropped(to: frame)
        case .sharp, .chunky:
            if s.style == .sharp {
                let sharpen = CIFilter.unsharpMask(); sharpen.inputImage = img; sharpen.radius = 1; sharpen.intensity = 0.9
                img = (sharpen.outputImage ?? img).cropped(to: frame)
            }
            let tone = CIFilter.colorControls(); tone.inputImage = img; tone.saturation = Float(s.vivid); tone.contrast = 1.08; tone.brightness = 0
            img = (tone.outputImage ?? img).cropped(to: frame)
        }

        var px = [UInt8](repeating: 0, count: tw * th * 4)
        context.render(img, toBitmap: &px, rowBytes: tw * 4, bounds: frame, format: .RGBA8, colorSpace: srgb)
        let limit = s.style == .line ? min(Int(s.colors), 16) : Int(s.colors)
        quantize(&px, count: tw * th, colors: max(2, limit))

        if s.style == .chunky {
            var big = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let si = ((y / 2) * tw + x / 2) * 4, di = (y * width + x) * 4
                    big[di] = px[si]; big[di + 1] = px[si + 1]; big[di + 2] = px[si + 2]
                }
            }
            px = big
        }
        return image(from: px, width: width, height: height)
    }

    /// Median-cut palette reduction, in place. Flat colour areas are what make it read as pixel art.
    static func quantize(_ px: inout [UInt8], count: Int, colors: Int) {
        var idx = Array(0..<count)
        var boxes: [(lo: Int, hi: Int)] = [(0, count)]
        func widest(_ b: (lo: Int, hi: Int)) -> (channel: Int, span: Int) {
            var lo = [255, 255, 255], hi = [0, 0, 0]
            for i in b.lo..<b.hi {
                let p = idx[i] * 4
                for c in 0..<3 { let v = Int(px[p + c]); if v < lo[c] { lo[c] = v }; if v > hi[c] { hi[c] = v } }
            }
            let spans = [hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]]
            let ch = spans[0] >= spans[1] && spans[0] >= spans[2] ? 0 : (spans[1] >= spans[2] ? 1 : 2)
            return (ch, spans[ch])
        }
        while boxes.count < colors {
            var best = -1, bestScore = 0.0, bestChannel = 0
            for (n, b) in boxes.enumerated() where b.hi - b.lo > 1 {
                let w = widest(b)
                let score = Double(w.span) * Double(b.hi - b.lo).squareRoot()
                if w.span > 0, score > bestScore { best = n; bestScore = score; bestChannel = w.channel }
            }
            guard best >= 0 else { break }
            let b = boxes[best]
            idx[b.lo..<b.hi].sort { px[$0 * 4 + bestChannel] < px[$1 * 4 + bestChannel] }
            let mid = (b.lo + b.hi) / 2
            boxes[best] = (b.lo, mid)
            boxes.append((mid, b.hi))
        }
        for b in boxes {
            var sum = [0, 0, 0]
            for i in b.lo..<b.hi { let p = idx[i] * 4; sum[0] += Int(px[p]); sum[1] += Int(px[p + 1]); sum[2] += Int(px[p + 2]) }
            let n = max(1, b.hi - b.lo)
            let mean = [UInt8(sum[0] / n), UInt8(sum[1] / n), UInt8(sum[2] / n)]
            for i in b.lo..<b.hi { let p = idx[i] * 4; px[p] = mean[0]; px[p + 1] = mean[1]; px[p + 2] = mean[2]; px[p + 3] = 255 }
        }
    }

    private static func image(from px: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: srgb,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    static func jpeg(_ image: CGImage, quality: Double = 0.95) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}

/// The MiniToo's picture format: `23 <frames> <ms per frame, u16 BE> 08 0a`, then per frame `01 <length, u32 BE> <JPEG>`.
enum Blob {
    static func make(frames: [CGImage], ms: Int = 500, quality: Double = 0.95) -> Data? {
        guard !frames.isEmpty, frames.count <= 255 else { return nil }
        var d = Data([0x23, UInt8(frames.count), UInt8((ms >> 8) & 0xff), UInt8(ms & 0xff), 0x08, 0x0a])
        for f in frames {
            guard let j = Pixelator.jpeg(f, quality: quality) else { return nil }
            let n = UInt32(j.count)
            d.append(contentsOf: [0x01, UInt8(n >> 24), UInt8((n >> 16) & 0xff), UInt8((n >> 8) & 0xff), UInt8(n & 0xff)])
            d.append(j)
        }
        return d
    }

    static func parse(_ data: Data) -> (frames: [CGImage], ms: Int)? {
        let b = [UInt8](data)
        guard b.count > 6, b[0] == 0x23 else { return nil }
        let count = Int(b[1]), ms = Int(b[2]) << 8 | Int(b[3])
        var frames = [CGImage](), p = 6
        for _ in 0..<count {
            guard p + 5 <= b.count, b[p] == 0x01 else { break }
            let n = Int(b[p + 1]) << 24 | Int(b[p + 2]) << 16 | Int(b[p + 3]) << 8 | Int(b[p + 4])
            p += 5
            guard n > 0, p + n <= b.count else { break }
            if let img = Pixelator.load(Data(b[p..<p + n])) { frames.append(img) }
            p += n
        }
        return frames.isEmpty ? nil : (frames, ms)
    }
}
