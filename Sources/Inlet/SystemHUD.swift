import AppKit
import CoreAudio
import AudioToolbox
import ApplicationServices

// MARK: - Volume (CoreAudio)

enum SystemVolume {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static var defaultOutputDevice: AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    /// False for outputs like HDMI that have no software volume.
    static var isAdjustable: Bool {
        guard let dev = defaultOutputDevice else { return false }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectHasProperty(dev, &addr) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr && settable.boolValue
    }

    static var volume: Float {
        get {
            guard let dev = defaultOutputDevice else { return 0 }
            var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            var v = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v)
            return v
        }
        set {
            guard let dev = defaultOutputDevice else { return }
            var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            var v = Float32(min(max(newValue, 0), 1))
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        }
    }

    static var isMuted: Bool {
        get {
            guard let dev = defaultOutputDevice else { return false }
            var addr = address(kAudioDevicePropertyMute)
            guard AudioObjectHasProperty(dev, &addr) else { return false }
            var m = UInt32(0)
            var size = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &m)
            return m != 0
        }
        set {
            guard let dev = defaultOutputDevice else { return }
            var addr = address(kAudioDevicePropertyMute)
            guard AudioObjectHasProperty(dev, &addr) else { return }
            var m = UInt32(newValue ? 1 : 0)
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
        }
    }

    /// Calls `onChange` on the main queue whenever volume/mute changes or the output device switches.
    final class Listener {
        private var device: AudioDeviceID?
        private let onChange: () -> Void
        private lazy var block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange() }
        private lazy var deviceBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rebind() }

        init(onChange: @escaping () -> Void) {
            self.onChange = onChange
            var addr = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, deviceBlock)
            rebind()
        }

        private func rebind() {
            if let old = device {
                for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                    var addr = address(sel)
                    AudioObjectRemovePropertyListenerBlock(old, &addr, .main, block)
                }
            }
            device = defaultOutputDevice
            guard let dev = device else { return }
            for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                var addr = address(sel)
                if AudioObjectHasProperty(dev, &addr) {
                    AudioObjectAddPropertyListenerBlock(dev, &addr, .main, block)
                }
            }
        }
    }
}

// MARK: - Brightness (DisplayServices, private but stable since 10.12)

enum DisplayBrightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getFn: GetFn? = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: GetFn.self) }
    private static let setFn: SetFn? = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: SetFn.self) }

    static var builtInDisplay: CGDirectDisplayID? {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return ids.first { CGDisplayIsBuiltin($0) != 0 }
    }

    static var isAvailable: Bool { getFn != nil && setFn != nil && builtInDisplay != nil }

    static var brightness: Float {
        get {
            guard let getFn, let d = builtInDisplay else { return 0 }
            var v: Float = 0
            _ = getFn(d, &v)
            return v
        }
        set {
            guard let setFn, let d = builtInDisplay else { return }
            _ = setFn(d, min(max(newValue, 0), 1))
        }
    }
}

// MARK: - Media key interception

/// Intercepts the volume and brightness keys so the system HUD never appears.
/// Requires Accessibility permission; without it, keys pass through untouched.
final class MediaKeyTap {
    enum Key: Int { case soundUp = 0, soundDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7 }

    /// Return true to swallow the event. Called on the main thread for key-down, repeats and key-up.
    var handler: ((Key, NSEvent.ModifierFlags, _ isDown: Bool) -> Bool)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << 14) // NX_SYSDEFINED
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<MediaKeyTap>.fromOpaque(refcon).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == 14,
              let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        let data1 = ns.data1
        let code = (data1 & 0xFFFF0000) >> 16
        let keyState = (data1 & 0x0000FF00) >> 8
        guard let key = Key(rawValue: code) else { return Unmanaged.passUnretained(event) }
        let isDown = keyState == 0x0A

        let swallow = handler?(key, ns.modifierFlags.intersection(.deviceIndependentFlagsMask), isDown) ?? false
        return swallow ? nil : Unmanaged.passUnretained(event)
    }
}

// MARK: - Coordinator

@MainActor
final class SystemHUDService {
    enum Kind: Equatable { case volume, brightness }

    static let replaceKey = "replaceSystemHUD"

    /// (kind, level 0...1, muted)
    var onChange: ((Kind, Float, Bool) -> Void)?

    private let tap = MediaKeyTap()
    private var volumeListener: SystemVolume.Listener?
    private var accessibilityObserver: NSObjectProtocol?

    var replaceSystemHUD: Bool {
        get { UserDefaults.standard.object(forKey: Self.replaceKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.replaceKey)
            newValue ? enable(prompt: true) : disable()
        }
    }

    var hasAccessibility: Bool { AXIsProcessTrusted() }

    func start() {
        tap.handler = { [weak self] key, flags, isDown in
            MainActor.assumeIsolated { self?.handleKey(key, flags: flags, isDown: isDown) ?? false }
        }
        // No prompt at launch: the welcome guide and Settings ask with context.
        if replaceSystemHUD { enable(prompt: false) }
    }

    private func enable(prompt: Bool) {
        // Volume changes from Control Center, other apps etc. still get our HUD.
        if volumeListener == nil {
            volumeListener = SystemVolume.Listener { [weak self] in
                MainActor.assumeIsolated {
                    self?.onChange?(.volume, SystemVolume.volume, SystemVolume.isMuted)
                }
            }
        }
        if tap.start() { return }
        if prompt { PermissionsService.promptForAccessibility() }
        // Start the tap as soon as Accessibility is granted. No polling:
        // AccessibilityWatcher relays the system's change broadcast.
        guard accessibilityObserver == nil else { return }
        accessibilityObserver = NotificationCenter.default.addObserver(
            forName: .accessibilityMayHaveChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.tap.start(), let token = self.accessibilityObserver else { return }
                NotificationCenter.default.removeObserver(token)
                self.accessibilityObserver = nil
            }
        }
    }

    private func disable() {
        if let token = accessibilityObserver { NotificationCenter.default.removeObserver(token) }
        accessibilityObserver = nil
        tap.stop()
        volumeListener = nil
    }

    /// Returns whether to swallow the event; acts only on key-down and auto-repeat.
    private func handleKey(_ key: MediaKeyTap.Key, flags: NSEvent.ModifierFlags, isDown: Bool) -> Bool {
        // Option alone keeps the system shortcut (opens Sound/Displays settings).
        if flags.contains(.option) && !flags.contains(.shift) { return false }
        let fine = flags.contains(.option) && flags.contains(.shift)
        let step: Float = fine ? 1.0 / 64 : 1.0 / 16

        switch key {
        case .soundUp, .soundDown, .mute:
            guard SystemVolume.isAdjustable else { return false }
            guard isDown else { return true }
            switch key {
            case .mute:
                SystemVolume.isMuted.toggle()
            default:
                let delta = key == .soundUp ? step : -step
                if SystemVolume.isMuted && key == .soundUp { SystemVolume.isMuted = false }
                SystemVolume.volume = quantize(SystemVolume.volume + delta, step: step)
            }
            onChange?(.volume, SystemVolume.volume, SystemVolume.isMuted)
            return true
        case .brightnessUp, .brightnessDown:
            guard DisplayBrightness.isAvailable else { return false }
            guard isDown else { return true }
            let delta = key == .brightnessUp ? step : -step
            DisplayBrightness.brightness = quantize(DisplayBrightness.brightness + delta, step: step)
            onChange?(.brightness, DisplayBrightness.brightness, false)
            return true
        }
    }

    private func quantize(_ v: Float, step: Float) -> Float {
        min(max((v / step).rounded() * step, 0), 1)
    }
}
