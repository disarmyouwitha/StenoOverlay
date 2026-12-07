import CryptoKit
import Foundation
import IOKit.hid

@MainActor
final class WriterHIDFeed {
    struct Options: Equatable {
        let ploverHID: Bool
        let javelin: Bool
        let telemetry: Bool
        let lapwing: Bool
    }

    struct Status: Equatable {
        var hidWriters = 0
        var javelinWriters = 0
        var waitingJavelin = 0
        var telemetryWriters = 0
        var telemetryOverUSB = false
        var unavailableJavelin = 0
        var accessFailed = false

        var directWriters: Int { hidWriters + javelinWriters + telemetryWriters }
    }

    private enum Interface {
        case ploverHID
        case javelin

        static let descriptors: [(Interface, Int, Int)] = [
            (.ploverHID, 0xff50, 0x4c56),
            (.javelin, 0xff31, 0x74),
            (.javelin, 0x4c4a, 1),
        ]

        static func detect(_ device: IOHIDDevice) -> Interface? {
            let page = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? Int
            let usage = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? Int
            return descriptors.first { $0.1 == page && $0.2 == usage }?.0
        }
    }

    private final class Writer {
        enum Subscription { case pending, active, unavailable }

        let device: IOHIDDevice
        let telemetryTransport: String?
        let timingContext: WriterTimingContext?
        var hid: PloverHIDDecoder?
        var console: JavelinConsoleDecoder?
        var subscription = Subscription.pending
        var telemetryStream: UInt32?
        var telemetryDecoder: StenoSquidTelemetryDecoder?
        var lastTelemetryResponse: TimeInterval = 0
        var awaitingTelemetrySince: TimeInterval?
        var telemetryPolling: Task<Void, Never>?

        private static func timingContext(for device: IOHIDDevice, transport: String) -> WriterTimingContext {
            let model = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "StenoSquid"
            let serial = IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String
            let vendor = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int
            let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int
            let revision = IOHIDDeviceGetProperty(device, kIOHIDVersionNumberKey as CFString) as? Int
            var identity: String?
            if let serial, !serial.isEmpty, let vendor, let product {
                let bytes = Data("\(vendor):\(product):\(serial)".utf8)
                identity = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            }
            return WriterTimingContext(model: model, transport: transport,
                                              deviceID: identity, reportedRevision: revision)
        }

        func renewTelemetry(at time: TimeInterval) {
            let stream = UInt32.random(in: 1...UInt32.max)
            telemetryStream = stream
            telemetryDecoder = StenoSquidTelemetryDecoder(stream: stream)
            lastTelemetryResponse = time
            awaitingTelemetrySince = nil
            subscription = .pending
        }

        init(device: IOHIDDevice, interface: Interface, lapwing: Bool, telemetryTransport: String?) {
            self.device = device
            self.telemetryTransport = telemetryTransport
            timingContext = telemetryTransport.map { Self.timingContext(for: device, transport: $0) }
            if interface == .ploverHID {
                hid = PloverHIDDecoder(lapwing: lapwing)
            } else if telemetryTransport != nil {
                renewTelemetry(at: ProcessInfo.processInfo.systemUptime)
            } else {
                console = JavelinConsoleDecoder(channel: String(format: "c%02d", Int.random(in: 10...98)))
            }
        }

        @discardableResult func send(_ command: String) -> Bool {
            guard let console,
                  let length = IOHIDDeviceGetProperty(device, kIOHIDMaxOutputReportSizeKey as CFString) as? Int,
                  let bytes = JavelinConsoleDecoder.report(for: command, channel: console.channel, length: length)
            else { return false }
            return sendReport(bytes)
        }

        @discardableResult func sendReport(_ bytes: [UInt8]) -> Bool {
            bytes.withUnsafeBufferPointer {
                IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count) == kIOReturnSuccess
            }
        }

        func stopTelemetry() {
            telemetryPolling?.cancel()
            telemetryPolling = nil
            if let telemetryStream {
                sendReport(StenoSquidTelemetryDecoder.request(stream: telemetryStream, stop: true))
            }
        }
    }

    var onStroke: ((StenoStroke, InputOrigin, String?, WriterChordTrace?) -> Void)?
    var onStatus: ((Status) -> Void)?
    private var manager: IOHIDManager?
    private var options: Options?
    private var writers: [ObjectIdentifier: Writer] = [:]

    func start(_ options: Options?) {
        guard options != self.options else { return }
        stop()
        guard let options else { return }
        self.options = options

        let matching = Interface.descriptors.compactMap { kind, page, usage -> [String: Int]? in
            guard kind == .ploverHID ? options.ploverHID : (options.javelin || options.telemetry) else { return nil }
            return [kIOHIDDeviceUsagePageKey: page, kIOHIDDeviceUsageKey: usage]
        }
        guard !matching.isEmpty else { return }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, _, device in
            guard let context, result == kIOReturnSuccess else { return }
            MainActor.assumeIsolated {
                Unmanaged<WriterHIDFeed>.fromOpaque(context).takeUnretainedValue().attach(device)
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<WriterHIDFeed>.fromOpaque(context).takeUnretainedValue().detach(device)
            }
        }, context)
        IOHIDManagerRegisterInputReportCallback(manager, { context, result, sender, _, reportID, report, size in
            guard let context, let sender, size > 0, result == kIOReturnSuccess else { return }
            MainActor.assumeIsolated {
                let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
                let feed = Unmanaged<WriterHIDFeed>.fromOpaque(context).takeUnretainedValue()
                feed.receive(device, reportID: reportID, bytes: Array(UnsafeBufferPointer(start: report, count: size)))
            }
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        if IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) != kIOReturnSuccess {
            stop()
            onStatus?(Status(accessFailed: true))
        }
    }

    func stop() {
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            for writer in writers.values { writer.stopTelemetry() }
            for writer in writers.values where writer.console != nil && writer.subscription != .unavailable {
                writer.send("disable_events paper_tape")
            }
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        options = nil
        writers.removeAll()
        onStatus?(Status())
    }

    static func telemetryTransport(named product: String?, transport: String?, reportBytes: Int?,
                                   explicit: Bool) -> String? {
        guard reportBytes == StenoSquidTelemetryDecoder.reportBytes else { return nil }
        let name = product?.lowercased().filter { !$0.isWhitespace }
        switch transport?.lowercased() {
        case "usb" where explicit || name == "stenosquid":
            return "USB"
        case "bluetooth", "bluetooth low energy":
            // Existing Boardsource pairings can retain the original BLECORNE name.
            return explicit || name == "stenosquid" || name == "blecorne" ? "Bluetooth" : nil
        default:
            return nil
        }
    }

    private func attach(_ device: IOHIDDevice) {
        guard let options, let interface = Interface.detect(device) else { return }
        guard interface == .ploverHID ? options.ploverHID : (options.javelin || options.telemetry) else { return }
        let telemetryTransport = interface == .javelin ? Self.telemetryTransport(
            named: IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String,
            transport: IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String,
            reportBytes: IOHIDDeviceGetProperty(device, kIOHIDMaxOutputReportSizeKey as CFString) as? Int,
            explicit: options.telemetry
        ) : nil
        if options.telemetry && telemetryTransport == nil { return }
        let id = ObjectIdentifier(device)
        guard writers[id] == nil else { return }
        let writer = Writer(device: device, interface: interface, lapwing: options.lapwing, telemetryTransport: telemetryTransport)
        writers[id] = writer
        if telemetryTransport != nil {
            writer.telemetryPolling = Task { [weak self, weak writer] in
                while !Task.isCancelled {
                    guard let writer else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - writer.lastTelemetryResponse >= 0.8 {
                        writer.renewTelemetry(at: now)
                        self?.publishStatus()
                    }
                    if let stream = writer.telemetryStream,
                       writer.awaitingTelemetrySince.map({ now - $0 >= 0.2 }) ?? true {
                        // Keep the shared HID console free for other traffic if replies stall.
                        writer.awaitingTelemetrySince = now
                        writer.sendReport(StenoSquidTelemetryDecoder.request(stream: stream))
                    }
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
        } else if interface == .javelin && !writer.send("enable_events paper_tape") {
            writer.subscription = .unavailable
        }
        publishStatus()
    }

    private func detach(_ device: IOHIDDevice) {
        writers.removeValue(forKey: ObjectIdentifier(device))?.telemetryPolling?.cancel()
        publishStatus()
    }

    private func receive(_ device: IOHIDDevice, reportID: UInt32, bytes: [UInt8]) {
        guard let writer = writers[ObjectIdentifier(device)] else { return }
        let profile = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
        if writer.hid != nil {
            if let stroke = writer.hid?.receive(reportID: reportID, bytes: bytes) { onStroke?(stroke, .ploverHID, profile, nil) }
            return
        }
        guard reportID == 0 else { return }
        if writer.telemetryDecoder != nil {
            guard let chords = writer.telemetryDecoder?.receive(bytes) else { return }
            writer.lastTelemetryResponse = ProcessInfo.processInfo.systemUptime
            writer.awaitingTelemetrySince = nil
            if writer.subscription != .active {
                writer.subscription = .active
                publishStatus()
            }
            for chord in chords {
                let keys = StenoPhysicalKey.allCases.filter { chord.mask & $0.bit != 0 }
                guard !keys.isEmpty else { continue }
                let stroke = Stroke(keys: keys)
                var trace = chord.trace
                trace.timingContext = writer.timingContext
                onStroke?(StenoStroke(outline: stroke.notation(), keys: Set(keys.map(\.rawValue))),
                          .stenoSquidTelemetry, profile ?? "StenoSquid", trace)
            }
            return
        }
        for event in writer.console?.receive(bytes) ?? [] {
            switch event {
            case .subscribed:
                writer.subscription = .active
                publishStatus()
            case .unavailable:
                writer.subscription = .unavailable
                publishStatus()
            case .stroke(let stroke):
                if writer.subscription == .active { onStroke?(stroke, .javelinTape, profile, nil) }
            }
        }
    }

    private func publishStatus() {
        var status = Status()
        for writer in writers.values {
            if writer.hid != nil {
                status.hidWriters += 1
            } else if writer.telemetryDecoder != nil {
                if writer.subscription == .active {
                    status.telemetryWriters += 1
                    status.telemetryOverUSB = status.telemetryOverUSB || writer.telemetryTransport == "USB"
                }
            } else {
                switch writer.subscription {
                case .pending: status.waitingJavelin += 1
                case .active: status.javelinWriters += 1
                case .unavailable: status.unavailableJavelin += 1
                }
            }
        }
        onStatus?(status)
    }
}
