#!/usr/bin/env swift
// 440 Hz on device output channels 3–4 (S8 monitor / phones). 0-based map 2,3.
// Does not change macOS defaults.
//   swift scripts/tone_monitor.swift "Traktor S8 + BlackHole"

import AudioToolbox
import CoreAudio
import Foundation

let deviceName = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Traktor Kontrol S8"
let duration: Double = 2.0

func findDevice(_ name: String) throws -> AudioObjectID {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else {
        throw NSError(domain: "ca", code: 1)
    }
    let n = Int(size) / MemoryLayout<AudioObjectID>.size
    var ids = [AudioObjectID](repeating: 0, count: n)
    _ = ids.withUnsafeMutableBufferPointer {
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, $0.baseAddress!)
    }
    for id in ids {
        var a = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cf: CFString = "" as CFString
        var sz = UInt32(MemoryLayout<CFString>.size)
        _ = withUnsafeMutablePointer(to: &cf) { AudioObjectGetPropertyData(id, &a, 0, nil, &sz, $0) }
        if (cf as String) == name { return id }
    }
    throw NSError(domain: "ca", code: 2, userInfo: [NSLocalizedDescriptionKey: "device not found: \(name)"])
}

func deviceUID(_ id: AudioObjectID) throws -> CFString {
    var a = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceUID,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var cf: CFString = "" as CFString
    var sz = UInt32(MemoryLayout<CFString>.size)
    guard withUnsafeMutablePointer(to: &cf, { AudioObjectGetPropertyData(id, &a, 0, nil, &sz, $0) }) == noErr else {
        throw NSError(domain: "ca", code: 3)
    }
    return cf
}

var gPhase: Double = 0
let sr: Double = 48000
let amp: Float = 0.2

let renderCallback: AURenderCallback = { _, _, _, _, inNumberFrames, ioData in
    let abl = UnsafeMutableAudioBufferListPointer(ioData!)
    guard let buf = abl.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
    let frames = Int(inNumberFrames)
    let step = 2.0 * Double.pi * 440.0 / sr
    for i in 0 ..< frames {
        let s = sin(gPhase) * Double(amp)
        buf[i * 2] = Float(s)
        buf[i * 2 + 1] = Float(s)
        gPhase += step
        if gPhase > 2 * Double.pi { gPhase -= 2 * Double.pi }
    }
    return noErr
}

do {
    let dev = try findDevice(deviceName)
    var comp = AudioComponentDescription(
        componentType: kAudioUnitType_Output,
        componentSubType: kAudioUnitSubType_HALOutput,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    )
    guard let ac = AudioComponentFindNext(nil, &comp) else { throw NSError(domain: "au", code: 1) }
    var au: AudioUnit?
    guard AudioComponentInstanceNew(ac, &au) == noErr, let au else { throw NSError(domain: "au", code: 2) }
    defer { AudioComponentInstanceDispose(au) }

    var enableIO: UInt32 = 1
    AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 1, &enableIO, 4)
    enableIO = 0
    AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enableIO, 4)

    var uid = try deviceUID(dev)
    AudioUnitSetProperty(
        au,
        kAudioOutputUnitProperty_CurrentDevice,
        kAudioUnitScope_Global,
        0,
        &uid,
        UInt32(MemoryLayout<CFString>.size)
    )

    var asbd = AudioStreamBasicDescription(
        mSampleRate: sr,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 8,
        mFramesPerPacket: 1,
        mBytesPerFrame: 8,
        mChannelsPerFrame: 2,
        mBitsPerChannel: 32,
        mReserved: 0
    )
    AudioUnitSetProperty(
        au,
        kAudioUnitProperty_StreamFormat,
        kAudioUnitScope_Input,
        0,
        &asbd,
        UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    )

    var channelMap: [Int32] = [2, 3]
    AudioUnitSetProperty(
        au,
        kAudioOutputUnitProperty_ChannelMap,
        kAudioUnitScope_Output,
        0,
        &channelMap,
        UInt32(channelMap.count * MemoryLayout<Int32>.size)
    )

    var cb = AURenderCallbackStruct(inputProc: renderCallback, inputProcRefCon: nil)
    AudioUnitSetProperty(
        au,
        kAudioUnitProperty_SetRenderCallback,
        kAudioUnitScope_Input,
        0,
        &cb,
        UInt32(MemoryLayout<AURenderCallbackStruct>.size)
    )

    guard AudioUnitInitialize(au) == noErr else { throw NSError(domain: "au", code: 3) }
    print("Playing 440 Hz on outs 3–4 (phones) on \(deviceName) for \(duration)s")
    AudioOutputUnitStart(au)
    Thread.sleep(forTimeInterval: duration)
    AudioOutputUnitStop(au)
    print("Tone done")
} catch {
    fputs("Error: \(error)\n", stderr)
    exit(1)
}