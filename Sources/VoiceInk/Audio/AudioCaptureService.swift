@preconcurrency import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation
import os

private let logger = Logger(subsystem: "com.leolehenaff.VoiceInk", category: "AudioCapture")

protocol AudioCaptureDelegate: AnyObject {
    func didCapturePCMChunk(_ data: Data)
}

final class AudioCaptureService: @unchecked Sendable {
    weak var delegate: AudioCaptureDelegate?
    var selectedDeviceID: AudioDeviceID?

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let conversionQueue = DispatchQueue(label: "com.voiceink.audio-conversion")

    // Target: PCM 16-bit signed LE, 16kHz, mono
    private let targetSampleRate: Double = 16000
    private let chunkSamples: Int = 1600 // 100ms at 16kHz
    private let bytesPerSample: Int = 2  // Int16

    // Accumulation buffer (accessed only on conversionQueue)
    private var accumulationBuffer = Data()
    private let maxAccumulationBytes = 1_048_576 // 1MB cap

    // WAV recording buffer (accessed only on conversionQueue)
    private var isRecordingToFile = false
    private var wavBuffer = Data()

    private var isRunning = false

    func start() throws {
        if isRunning { stop() }
        let inputNode = engine.inputNode

        // Route to selected input device (if any)
        if let deviceID = selectedDeviceID, let audioUnit = inputNode.audioUnit {
            var id = deviceID
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &id,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr {
                logger.warning("Failed to set input device (error \(status)), using default")
            }
        }

        let inputFormat = inputNode.inputFormat(forBus: 0)

        logger.info("Audio input ready (\(Int(inputFormat.sampleRate))Hz, \(inputFormat.channelCount)ch)")

        guard inputFormat.sampleRate > 0 else {
            throw AudioCaptureError.noInputDevice
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: true
        ) else {
            throw AudioCaptureError.formatError
        }

        guard let audioConverter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.converterError
        }
        audioConverter.sampleRateConverterQuality = AVAudioQuality.medium.rawValue
        converter = audioConverter

        // Buffer size: ~100ms at input sample rate
        let bufferSize = AVAudioFrameCount(inputFormat.sampleRate * 0.1)

        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: inputFormat) {
            [weak self] buffer, _ in
            // Copy raw data off the audio RT thread immediately
            guard let floatData = buffer.floatChannelData else { return }
            let frameCount = Int(buffer.frameLength)
            let channelCount = Int(buffer.format.channelCount)

            // Copy interleaved float samples
            var rawData = Data(count: frameCount * channelCount * MemoryLayout<Float>.size)
            rawData.withUnsafeMutableBytes { rawPtr in
                let dst = rawPtr.bindMemory(to: Float.self)
                for frame in 0..<frameCount {
                    for ch in 0..<channelCount {
                        dst[frame * channelCount + ch] = floatData[ch][frame]
                    }
                }
            }

            let chunk = AudioChunk(
                rawData: rawData,
                frameCount: frameCount,
                channelCount: buffer.format.channelCount,
                sampleRate: buffer.format.sampleRate
            )

            self?.conversionQueue.async { [weak self, chunk] in
                self?.convertAndAccumulate(chunk)
            }
        }

        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()

        conversionQueue.sync {
            flushRemainingBuffer()
        }
        converter = nil
    }

    func setRecordingToFile(_ value: Bool) {
        conversionQueue.sync {
            isRecordingToFile = value
        }
    }

    func saveToWAV(url: URL) throws {
        let pcmData = conversionQueue.sync { wavBuffer }
        guard !pcmData.isEmpty else { return }

        var wav = Data()
        let dataSize = UInt32(pcmData.count)
        let sampleRate = UInt32(targetSampleRate)
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)

        // RIFF header
        wav.append(contentsOf: "RIFF".utf8)
        wav.append(littleEndian: 36 + dataSize)
        wav.append(contentsOf: "WAVE".utf8)
        // fmt chunk
        wav.append(contentsOf: "fmt ".utf8)
        wav.append(littleEndian: UInt32(16))       // chunk size
        wav.append(littleEndian: UInt16(1))        // PCM format
        wav.append(littleEndian: channels)
        wav.append(littleEndian: sampleRate)
        wav.append(littleEndian: byteRate)
        wav.append(littleEndian: blockAlign)
        wav.append(littleEndian: bitsPerSample)
        // data chunk
        wav.append(contentsOf: "data".utf8)
        wav.append(littleEndian: dataSize)
        wav.append(pcmData)

        try wav.write(to: url)
        logger.info("Saved WAV: \(url.lastPathComponent) (\(pcmData.count) bytes PCM)")
    }

    func clearWAVBuffer() {
        conversionQueue.sync { wavBuffer = Data() }
    }

    // Called on conversionQueue — all heavy work off the audio RT thread
    private func convertAndAccumulate(_ chunk: AudioChunk) {
        dispatchPrecondition(condition: .onQueue(conversionQueue))

        guard let converter else { return }
        guard let inputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: chunk.sampleRate,
            channels: chunk.channelCount,
            interleaved: false
        ) else { return }

        // Rebuild an AVAudioPCMBuffer from the copied data
        guard let inputBuffer = AVAudioPCMBuffer(
            pcmFormat: inputFormat,
            frameCapacity: AVAudioFrameCount(chunk.frameCount)
        ) else { return }
        inputBuffer.frameLength = AVAudioFrameCount(chunk.frameCount)

        let channelCount = Int(chunk.channelCount)
        chunk.rawData.withUnsafeBytes { rawPtr in
            let src = rawPtr.bindMemory(to: Float.self)
            for frame in 0..<chunk.frameCount {
                for ch in 0..<channelCount {
                    inputBuffer.floatChannelData![ch][frame] = src[frame * channelCount + ch]
                }
            }
        }

        let ratio = targetSampleRate / chunk.sampleRate
        let outputFrameCount = AVAudioFrameCount(Double(chunk.frameCount) * ratio) + 1

        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: converter.outputFormat,
            frameCapacity: outputFrameCount
        ) else { return }

        var error: NSError?
        let inputSource = SingleUseInputBuffer(inputBuffer)
        converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            guard let buffer = inputSource.take() else {
                outStatus.pointee = .noDataNow
                return nil
            }
            outStatus.pointee = .haveData
            return buffer
        }

        if let error {
            logger.error("Conversion error: \(error.localizedDescription)")
            return
        }

        guard outputBuffer.frameLength > 0,
              let int16Data = outputBuffer.int16ChannelData else { return }

        let data = Data(
            bytes: int16Data[0],
            count: Int(outputBuffer.frameLength) * bytesPerSample
        )

        if isRecordingToFile {
            wavBuffer.append(data)
        }
        accumulateAndFlush(data)
    }

    private func accumulateAndFlush(_ data: Data) {
        accumulationBuffer.append(data)

        // Cap buffer to prevent OOM if conversion queue falls behind
        if accumulationBuffer.count > maxAccumulationBytes {
            let excess = accumulationBuffer.count - maxAccumulationBytes
            accumulationBuffer = accumulationBuffer.dropFirst(excess).asData
            logger.warning("Accumulation buffer capped, dropped \(excess) bytes")
        }

        let chunkBytes = chunkSamples * bytesPerSample
        while accumulationBuffer.count >= chunkBytes {
            let chunk = accumulationBuffer.prefix(chunkBytes)
            accumulationBuffer = accumulationBuffer.dropFirst(chunkBytes).asData
            delegate?.didCapturePCMChunk(Data(chunk))
        }
    }

    private func flushRemainingBuffer() {
        guard !accumulationBuffer.isEmpty else { return }
        delegate?.didCapturePCMChunk(accumulationBuffer)
        accumulationBuffer = Data()
    }
}

enum AudioCaptureError: LocalizedError {
    case noInputDevice
    case formatError
    case converterError

    var errorDescription: String? {
        switch self {
        case .noInputDevice: "No audio input device found"
        case .formatError: "Failed to create target audio format"
        case .converterError: "Failed to create audio converter"
        }
    }
}

private extension Data.SubSequence {
    var asData: Data { Data(self) }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}

private struct AudioChunk: Sendable {
    let rawData: Data
    let frameCount: Int
    let channelCount: AVAudioChannelCount
    let sampleRate: Double
}

private final class SingleUseInputBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioPCMBuffer? {
        let current = buffer
        buffer = nil
        return current
    }
}
