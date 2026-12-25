import AVFoundation
import AppKit
import Metal
// film.swift ART OUT: films the first moments of each opening, as the app draws them, to go round and round without a seam.
setvbuf(stdout, nil, _IOLBF, 0)
let art = CommandLine.arguments[1], out = CommandLine.arguments[2], device = MTLCreateSystemDefaultDevice()!
func picture(_ n: String) throws -> CGImage { guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil) else { throw FireRenderer.Unfit.graphics(n) }; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
let W = 1920, H = 1080, LOOP = 300, OVER = 45, bytes = W * H * 4
let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false); d.usage = .renderTarget; d.storageMode = .private
let to = device.makeTexture(descriptor: d)!, bufs = (0..<2).map { _ in device.makeBuffer(length: bytes, options: .storageModeShared)! }
for n in 0..<3 {
    let t = Date(), show = FireShow(seed: UInt64(n))
    let fire = try FireRenderer(device: device, shaders: URL(fileURLWithPath: art + "/fire-shaders.json"), compiled: URL(fileURLWithPath: art + "/fire-mac.metallib"), widest: 1920, start: FireDetail.all[2], picture: picture)
    try fire.kindle(show, frames: 24)
    func shoot(_ b: MTLBuffer?) -> MTLCommandBuffer { let c = fire.queue.makeCommandBuffer()!; fire.draw(show, dt: 1.0 / 60, wall: 0, to: to, c)
        if let b { let e = c.makeBlitCommandEncoder()!; e.copy(from: to, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: W, height: H, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: W * 4, destinationBytesPerImage: bytes); e.endEncoding() }
        c.commit(); return c }
    for _ in 0..<240 { shoot(nil).waitUntilCompleted() }
    print("opening \(n): strength \(fire.strength), burnt up after \(Date().timeIntervalSince(t)) s")
    let url = URL(fileURLWithPath: "\(out)/film-\(n).mp4"); try? FileManager.default.removeItem(at: url)
    let w = try AVAssetWriter(outputURL: url, fileType: .mp4); w.shouldOptimizeForNetworkUse = true
    let colour = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H, AVVideoColorPropertiesKey: colour,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 11_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoExpectedSourceFrameRateKey: 60, AVVideoMaxKeyFrameIntervalKey: 60, AVVideoAllowFrameReorderingKey: true]])
    input.expectsMediaDataInRealTime = false
    let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
    w.add(input); guard w.startWriting() else { print("no writer \(String(describing: w.error))"); exit(1) }; w.startSession(atSourceTime: .zero)
    var written = 0, first: [[UInt8]] = []
    func put(_ p: UnsafeRawPointer) {
        while !input.isReadyForMoreMediaData { usleep(500) }
        var made: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &made); let b = made!
        // The numbers are the screen's own: said to be sRGB, so nothing is matched to anything.
        CVBufferSetAttachment(b, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate); CVBufferSetAttachment(b, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate); CVBufferSetAttachment(b, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVPixelBufferLockBaseAddress(b, []); let q = CVPixelBufferGetBaseAddress(b)!, row = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<H { memcpy(q + y * row, p + y * W * 4, W * 4) }
        CVPixelBufferUnlockBaseAddress(b, [])
        if written == 0 { let c = CGContext(data: UnsafeMutableRawPointer(mutating: p), width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.88])!.write(to: URL(fileURLWithPath: "\(out)/film-\(n).jpg")) }
        feed.append(b, withPresentationTime: CMTime(value: CMTimeValue(written), timescale: 60)); written += 1
    }
    for i in 0..<LOOP + OVER {
        let b = bufs[0]; shoot(b).waitUntilCompleted(); let p = b.contents().assumingMemoryBound(to: UInt8.self)
        if i < OVER { first.append(Array(UnsafeBufferPointer(start: p, count: bytes))) } else if i < LOOP { put(p) } else {
            let k = i - LOOP, share = Int32(256 * (k + 1) / (OVER + 1))
            first[k].withUnsafeBufferPointer { f in for j in 0..<bytes { p[j] = UInt8((Int32(p[j]) * (256 - share) + Int32(f[j]) * share + 128) >> 8) } }
            put(p) }
    }
    input.markAsFinished(); let s = DispatchSemaphore(value: 0); w.finishWriting { s.signal() }; s.wait()
    print("film \(n): \(written) frames, \(w.status == .completed), \(String(describing: w.error)), \(Date().timeIntervalSince(t)) s")
}
