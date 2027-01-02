import CoreGraphics
import Foundation

enum BlurHashEncoder {
    
    private static let fallbackHash = "L:F~zBWBofj[_4ayjuj[xvofjtfQ"
    private static let maxThumbnailDimension = 48
    private static let encodeCharacters: [Character] = Array(
        "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~",
    )
    
    static func encode(
        cgImage: CGImage,
        components: (x: Int, y: Int),
    ) -> String {
        guard cgImage.width > 0, cgImage.height > 0,
              components.x >= 1, components.x <= 9,
              components.y >= 1, components.y <= 9
        else {
            return fallbackHash
        }
        let scale = min(
            1.0,
            Double(maxThumbnailDimension) / Double(max(cgImage.width, cgImage.height)),
        )
        let width = max(1, Int(round(Double(cgImage.width) * scale)))
        let height = max(1, Int(round(Double(cgImage.height) * scale)))
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
              )
        else {
            return fallbackHash
        }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        var factors: [(Float, Float, Float)] = []
        factors.reserveCapacity(components.x * components.y)
        let inversePixelCount = 1.0 / Float(width * height)
        
        for yComponent in 0..<components.y {
            for xComponent in 0..<components.x {
                let normalisation: Float = (xComponent == 0 && yComponent == 0) ? 1 : 2
                var r: Float = 0
                var g: Float = 0
                var b: Float = 0
                for y in 0..<height {
                    let cosY = cos(Float.pi * Float(yComponent) * Float(y) / Float(height))
                    let rowOffset = y * bytesPerRow
                    for x in 0..<width {
                        let basis = normalisation * cos(Float.pi * Float(xComponent) * Float(x) / Float(width)) * cosY
                        let offset = rowOffset + x * 4
                        r += basis * sRGBToLinear(pixels[offset])
                        g += basis * sRGBToLinear(pixels[offset + 1])
                        b += basis * sRGBToLinear(pixels[offset + 2])
                    }
                }
                factors.append((r * inversePixelCount, g * inversePixelCount, b * inversePixelCount))
            }
        }
        
        guard let dc = factors.first else {
            return fallbackHash
        }
        let ac = factors.dropFirst()
        var hash = ""
        let sizeFlag = (components.x - 1) + (components.y - 1) * 9
        hash += encode83(sizeFlag, length: 1)
        
        let maximumValue: Float
        if !ac.isEmpty {
            let actualMax = ac.map { max(abs($0.0), abs($0.1), abs($0.2)) }.max() ?? 0
            let quantisedMax = Int(max(0, min(82, floor(actualMax * 166 - 0.5))))
            maximumValue = Float(quantisedMax + 1) / 166
            hash += encode83(quantisedMax, length: 1)
        } else {
            maximumValue = 1
            hash += encode83(0, length: 1)
        }
        
        let dcValue = (linearToSRGB(dc.0) << 16) + (linearToSRGB(dc.1) << 8) + linearToSRGB(dc.2)
        hash += encode83(dcValue, length: 4)
        
        for factor in ac {
            let quantR = Int(max(0, min(18, floor(copysign(pow(abs(factor.0 / maximumValue), 0.5), factor.0) * 9 + 9.5))))
            let quantG = Int(max(0, min(18, floor(copysign(pow(abs(factor.1 / maximumValue), 0.5), factor.1) * 9 + 9.5))))
            let quantB = Int(max(0, min(18, floor(copysign(pow(abs(factor.2 / maximumValue), 0.5), factor.2) * 9 + 9.5))))
            hash += encode83(quantR * 19 * 19 + quantG * 19 + quantB, length: 2)
        }
        
        return hash
    }
    
    private static func sRGBToLinear(_ value: UInt8) -> Float {
        let v = Float(value) / 255
        if v <= 0.04045 {
            return v / 12.92
        } else {
            return pow((v + 0.055) / 1.055, 2.4)
        }
    }
    
    private static func linearToSRGB(_ value: Float) -> Int {
        let v = max(0, min(1, value))
        if v <= 0.0031308 {
            return Int(v * 12.92 * 255 + 0.5)
        } else {
            return Int((1.055 * pow(v, 1 / 2.4) - 0.055) * 255 + 0.5)
        }
    }
    
    private static func encode83(_ value: Int, length: Int) -> String {
        var result = ""
        result.reserveCapacity(length)
        var divisor = 1
        if length > 1 {
            for _ in 1..<length {
                divisor *= 83
            }
        }
        for _ in 0..<length {
            let digit = (value / divisor) % 83
            result.append(encodeCharacters[max(0, min(82, digit))])
            if divisor >= 83 {
                divisor /= 83
            }
        }
        return result
    }
    
}
