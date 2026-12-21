import Foundation
import AVFoundation

/// Bir ses dosyasının ortalama (RMS) seviyesini dBFS olarak ölçer.
enum LoudnessAnalyzer {
    static func rmsDB(url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = tracks.first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 22050
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var sumSquares = 0.0
        var count = 0.0
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length >= 2 else { continue }
            var data = Data(count: length)
            let status: OSStatus = data.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            data.withUnsafeBytes { raw in
                let samples = raw.bindMemory(to: Int16.self)
                for sample in samples {
                    let v = Double(sample)
                    sumSquares += v * v
                }
                count += Double(samples.count)
            }
        }
        guard count > 0 else { return nil }
        let rms = (sumSquares / count).squareRoot() / 32768.0
        guard rms > 0.00001 else { return -90 }
        return 20 * log10(rms)
    }
}
