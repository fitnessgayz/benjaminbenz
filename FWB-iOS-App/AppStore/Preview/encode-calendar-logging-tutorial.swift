import AppKit
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let slides = (1...9).compactMap { index -> CGImage? in
    let url = folder.appendingPathComponent(String(format: "slide-%02d.png", index))
    return NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}
guard slides.count == 9 else { fatalError("Expected all nine tutorial slides") }

let width = 720, height = 1280, fps = 12
let secondsPerSlide = 5, transitionFrames = 6
let framesPerSlide = fps * secondsPerSlide
let frameCount = slides.count * framesPerSlide
try? FileManager.default.removeItem(at: output)
let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width,
    AVVideoHeightKey: height,
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 2_500_000,
        AVVideoMaxKeyFrameIntervalKey: fps * 2
    ]
])
input.expectsMediaDataInRealTime = false
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
    sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
    ])
guard writer.canAdd(input) else { fatalError("Cannot add video input") }
writer.add(input)
guard writer.startWriting() else { fatalError("Cannot start writer: \(String(describing: writer.error))") }
writer.startSession(atSourceTime: .zero)

for frame in 0..<frameCount {
    while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
    var buffer: CVPixelBuffer?
    let code = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
        [kCVPixelBufferCGImageCompatibilityKey: true,
         kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &buffer)
    guard code == kCVReturnSuccess, let buffer else { fatalError("Could not create frame buffer: \(code)") }
    CVPixelBufferLockBaseAddress(buffer, [])
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width,
        height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else {
        fatalError("Could not create frame context")
    }
    let slideIndex = frame / framesPerSlide
    let within = frame % framesPerSlide
    let area = CGRect(x: 0, y: 0, width: width, height: height)
    context.draw(slides[slideIndex], in: area)
    if within >= framesPerSlide - transitionFrames && slideIndex + 1 < slides.count {
        context.saveGState()
        context.setAlpha(CGFloat(within - (framesPerSlide - transitionFrames) + 1) / CGFloat(transitionFrames + 1))
        context.draw(slides[slideIndex + 1], in: area)
        context.restoreGState()
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
    guard adaptor.append(buffer, withPresentationTime: time) else {
        fatalError("Could not append frame \(frame): \(String(describing: writer.error))")
    }
}

input.markAsFinished()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
guard writer.status == .completed else { fatalError("Video failed: \(String(describing: writer.error))") }
print("Wrote \(output.path) (45 seconds, 720 × 1280, silent captions)")
