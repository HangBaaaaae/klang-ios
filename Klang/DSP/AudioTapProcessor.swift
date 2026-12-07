import AVFoundation
import CoreMedia
import Foundation

private final class AudioTapBox {
    let bridge: OndaDSPBridge
    var format = AudioStreamBasicDescription()

    init(bridge: OndaDSPBridge) {
        self.bridge = bridge
    }
}

/// Attaches Klang's C99 64-bit Studio DSP (`OndaDSPBridge`) directly to an `AVPlayerItem`
/// via Apple's CoreMedia `MTAudioProcessingTap`.
enum AudioTapProcessor {
    static func attach(to playerItem: AVPlayerItem, track: AVAssetTrack, bridge: OndaDSPBridge) {
        let box = AudioTapBox(bridge: bridge)
        let clientInfo = Unmanaged.passRetained(box).toOpaque()

        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: clientInfo,
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<AudioTapBox>.fromOpaque(storage).release()
            },
            prepare: { tap, _, processingFormat in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let box = Unmanaged<AudioTapBox>.fromOpaque(storage).takeUnretainedValue()
                box.format = processingFormat.pointee
                box.bridge.updateSampleRate(box.format.mSampleRate)
            },
            unprepare: { _ in },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                var timeRange = CMTimeRange()
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    numberFrames,
                    bufferListInOut,
                    flagsOut,
                    &timeRange,
                    numberFramesOut
                )
                guard status == noErr else { return }

                let frames = Int32(numberFramesOut.pointee)
                guard frames > 0 else { return }

                let storage = MTAudioProcessingTapGetStorage(tap)
                let box = Unmanaged<AudioTapBox>.fromOpaque(storage).takeUnretainedValue()
                let fmt = box.format
                let isFloat = (fmt.mFormatFlags & kAudioFormatFlagIsFloat) != 0
                guard isFloat else { return }

                let isNonInterleaved = (fmt.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)

                if isNonInterleaved {
                    guard buffers.count >= 1, let leftRaw = buffers[0].mData else { return }
                    let leftPtr = leftRaw.assumingMemoryBound(to: Float.self)
                    let rightPtr: UnsafeMutablePointer<Float>? = buffers.count >= 2
                        ? buffers[1].mData?.assumingMemoryBound(to: Float.self)
                        : nil
                    box.bridge.processPlanar(left: leftPtr, right: rightPtr, frames: frames)
                } else if let raw = buffers.first?.mData {
                    let ptr = raw.assumingMemoryBound(to: Float.self)
                    let ch = Int32(max(1, Int(fmt.mChannelsPerFrame)))
                    box.bridge.processInterleaved(data: ptr, frames: frames, channels: ch)
                }
            }
        )

        var tapUnmanaged: Unmanaged<MTAudioProcessingTap>?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tapUnmanaged
        )

        guard status == noErr, let tap = tapUnmanaged?.takeRetainedValue() else {
            // If creation failed, init/finalize won't run, so release the retained box here.
            Unmanaged<AudioTapBox>.fromOpaque(clientInfo).release()
            return
        }

        let inputParams = AVMutableAudioMixInputParameters(track: track)
        inputParams.audioTapProcessor = tap

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = [inputParams]
        playerItem.audioMix = audioMix
    }
}
