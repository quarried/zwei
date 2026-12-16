import AppKit
import CoreAudio
import CoreWLAN
import IOBluetooth
import IOKit
import Network

enum Events {
    private static var started: Set<String> = []
    private static var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private static var path: NWPathMonitor?
    private static var audioBlock: AudioObjectPropertyListenerBlock?
    private static var usbPort: IONotificationPortRef?
    private static var usbIters: [io_iterator_t] = []
    private static var bt: [IOBluetoothUserNotification] = []
    private static var wifi: WiFi?

    final class WiFi: NSObject, CWEventDelegate {
        func ssidDidChangeForWiFiInterface(withName name: String) {
            let d = CWWiFiClient.shared().interface().map { i -> [String: Any] in
                var d: [String: Any] = ["on": i.powerOn(), "device": i.interfaceName ?? ""]
                if let s = i.ssid() { d["ssid"] = s }
                if i.powerOn() { d["rssi"] = i.rssiValue() }
                return d
            }
            DispatchQueue.main.async { Host.emit("wifi.change", d) }
        }
        func powerStateDidChangeForWiFiInterface(withName name: String) {
            ssidDidChangeForWiFiInterface(withName: name)
        }
    }

    final class BT: NSObject {
        @objc func connected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
            Host.emit("bt.change", describe(device, true))
            Events.bt.append(
                device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:))))
        }
        @objc func disconnected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
            n.unregister()
            Events.bt.removeAll { $0 === n }
            Host.emit("bt.change", describe(device, false))
        }
        func describe(_ d: IOBluetoothDevice, _ on: Bool) -> [String: Any] {
            ["connected": on, "name": d.name ?? "", "address": d.addressString ?? ""]
        }
    }
    private static let btTarget = BT()

    static func reset() {
        tokens.forEach { $0.0.removeObserver($0.1) }
        tokens = []
        path?.cancel()
        path = nil
        if let b = audioBlock {
            for sel in [
                kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice,
                kAudioHardwarePropertyDevices,
            ] {
                var addr = AudioObjectPropertyAddress(
                    mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, b)
            }
        }
        audioBlock = nil
        usbIters.forEach { IOObjectRelease($0) }
        usbIters = []
        if let p = usbPort { IONotificationPortDestroy(p) }
        usbPort = nil
        bt.forEach { $0.unregister() }
        bt = []
        if wifi != nil { try? CWWiFiClient.shared().stopMonitoringAllEvents() }
        wifi = nil
        started = []
    }

    static func start(_ name: String) -> Bool {
        guard !started.contains(name) else { return true }
        let ws = NSWorkspace.shared.notificationCenter
        func observe(_ c: NotificationCenter, _ n: Notification.Name, _ data: @escaping (Notification) -> Any?) {
            tokens.append((c, c.addObserver(forName: n, object: nil, queue: .main) { Host.emit(name, data($0)) }))
        }
        func app(_ n: Notification) -> Any? {
            (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication).map(Host.describe)
        }
        func vol(_ n: Notification) -> Any? {
            let u = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            return [
                "path": u?.path ?? "", "name": n.userInfo?[NSWorkspace.localizedVolumeNameUserInfoKey] as? String ?? "",
            ]
        }
        switch name {
        case "app.hide": observe(ws, NSWorkspace.didHideApplicationNotification, app)
        case "app.show": observe(ws, NSWorkspace.didUnhideApplicationNotification, app)
        case "app.blur": observe(ws, NSWorkspace.didDeactivateApplicationNotification, app)
        case "disk.mount": observe(ws, NSWorkspace.didMountNotification, vol)
        case "disk.unmount": observe(ws, NSWorkspace.didUnmountNotification, vol)
        case "display.sleep": observe(ws, NSWorkspace.screensDidSleepNotification) { _ in nil }
        case "display.wake": observe(ws, NSWorkspace.screensDidWakeNotification) { _ in nil }
        case "sys.clock":
            observe(.default, .NSSystemClockDidChange) { _ in nil }
            observe(.default, .NSSystemTimeZoneDidChange) { _ in nil }
        case "sys.session":
            observe(ws, NSWorkspace.sessionDidBecomeActiveNotification) { _ in true }
            observe(ws, NSWorkspace.sessionDidResignActiveNotification) { _ in false }
        case "thermal.change":
            observe(NotificationCenter.default, ProcessInfo.thermalStateDidChangeNotification) { _ in
                ["nominal", "fair", "serious", "critical"][min(3, ProcessInfo.processInfo.thermalState.rawValue)]
            }
        case "net.change":
            let m = NWPathMonitor()
            var last = ""
            m.pathUpdateHandler = { p in
                let d: [String: Any] = [
                    "online": p.status == .satisfied, "wifi": p.usesInterfaceType(.wifi),
                    "wired": p.usesInterfaceType(.wiredEthernet),
                    "expensive": p.isExpensive, "constrained": p.isConstrained,
                    "interfaces": p.availableInterfaces.map(\.name),
                ]
                let sig = JSON.string(d, sorted: true) ?? ""
                guard sig != last else { return }
                last = sig
                DispatchQueue.main.async { Host.emit("net.change", d) }
            }
            m.start(queue: DispatchQueue(label: "zwei.net", qos: .utility))
            path = m
        case "wifi.change":
            let w = WiFi()
            let c = CWWiFiClient.shared()
            c.delegate = w
            try? c.startMonitoringEvent(with: .ssidDidChange)
            try? c.startMonitoringEvent(with: .powerDidChange)
            wifi = w
        case "audio.change":
            let b: AudioObjectPropertyListenerBlock = { _, _ in
                let out = AudioDevices.list(output: true).first { $0.bool("current") }?["name"] ?? ""
                let inp = AudioDevices.list(output: false).first { $0.bool("current") }?["name"] ?? ""
                Host.emit("audio.change", ["output": out, "input": inp])
            }
            for sel in [
                kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice,
                kAudioHardwarePropertyDevices,
            ] {
                var addr = AudioObjectPropertyAddress(
                    mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, b)
            }
            audioBlock = b
        case "usb.change":
            guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return false }
            IONotificationPortSetDispatchQueue(port, .main)
            usbPort = port
            for (type, added) in [(kIOFirstMatchNotification, true), (kIOTerminatedNotification, false)] {
                var it: io_iterator_t = 0
                let cb: IOServiceMatchingCallback = { ctx, it in Events.drain(it, ctx != nil) }
                let ctx = added ? UnsafeMutableRawPointer(bitPattern: 1) : nil
                IOServiceAddMatchingNotification(port, type, IOServiceMatching("IOUSBHostDevice"), cb, ctx, &it)
                drain(it, nil)
                usbIters.append(it)
            }
        case "bt.change":
            if let n = IOBluetoothDevice.register(
                forConnectNotifications: btTarget, selector: #selector(BT.connected(_:device:)))
            {
                bt.append(n)
            }
        default: return false
        }
        started.insert(name)
        return true
    }

    static func drain(_ it: io_iterator_t, _ added: Bool?) {
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            guard let added else { continue }
            func prop(_ k: String) -> Any? {
                IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(s, &name)
            Host.emit(
                "usb.change",
                [
                    "added": added, "name": prop("USB Product Name") as? String ?? String(cString: name),
                    "vendor": prop("USB Vendor Name") as? String ?? "", "vid": prop("idVendor") as? Int ?? 0,
                    "pid": prop("idProduct") as? Int ?? 0,
                ])
        }
    }
}
