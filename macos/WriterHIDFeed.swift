import Foundation
import IOKit.hid

@MainActor
final class WriterHIDFeed {
    struct Options: Equatable {
        let ploverHID: Bool
        let javelin: Bool
        let lapwing: Bool
    }

    struct Status: Equatable {
        var hidWriters = 0
        var javelinWriters = 0
        var waitingJavelin = 0
        var unavailableJavelin = 0
        var accessFailed = false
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
        var hid: PloverHIDDecoder?
        var console: JavelinConsoleDecoder?
        var subscription = Subscription.pending

        init(device: IOHIDDevice, interface: Interface, lapwing: Bool) {
            self.device = device
            if interface == .ploverHID {
                hid = PloverHIDDecoder(lapwing: lapwing)
            } else {
                console = JavelinConsoleDecoder(channel: String(format: "c%02d", Int.random(in: 10...98)))
            }
        }

        @discardableResult func send(_ command: String) -> Bool {
            guard let console,
                  let length = IOHIDDeviceGetProperty(device, kIOHIDMaxOutputReportSizeKey as CFString) as? Int,
                  let bytes = JavelinConsoleDecoder.report(for: command, channel: console.channel, length: length)
            else { return false }
            return bytes.withUnsafeBufferPointer {
                IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count) == kIOReturnSuccess
            }
        }
    }

    var onStroke: ((StenoStroke, InputOrigin, String?) -> Void)?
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
            guard kind == .ploverHID ? options.ploverHID : options.javelin else { return nil }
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

    private func attach(_ device: IOHIDDevice) {
        guard let options, let interface = Interface.detect(device) else { return }
        guard interface == .ploverHID ? options.ploverHID : options.javelin else { return }
        let id = ObjectIdentifier(device)
        guard writers[id] == nil else { return }
        let writer = Writer(device: device, interface: interface, lapwing: options.lapwing)
        writers[id] = writer
        if interface == .javelin && !writer.send("enable_events paper_tape") {
            writer.subscription = .unavailable
        }
        publishStatus()
    }

    private func detach(_ device: IOHIDDevice) {
        writers.removeValue(forKey: ObjectIdentifier(device))
        publishStatus()
    }

    private func receive(_ device: IOHIDDevice, reportID: UInt32, bytes: [UInt8]) {
        guard let writer = writers[ObjectIdentifier(device)] else { return }
        let profile = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
        if writer.hid != nil {
            if let stroke = writer.hid?.receive(reportID: reportID, bytes: bytes) { onStroke?(stroke, .ploverHID, profile) }
            return
        }
        guard reportID == 0 else { return }
        for event in writer.console?.receive(bytes) ?? [] {
            switch event {
            case .subscribed:
                writer.subscription = .active
                publishStatus()
            case .unavailable:
                writer.subscription = .unavailable
                publishStatus()
            case .stroke(let stroke):
                if writer.subscription == .active { onStroke?(stroke, .javelinTape, profile) }
            }
        }
    }

    private func publishStatus() {
        var status = Status()
        for writer in writers.values {
            if writer.hid != nil {
                status.hidWriters += 1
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
