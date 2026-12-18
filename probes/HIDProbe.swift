import Foundation
import IOKit.hid

struct ProbeError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

final class Probe {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    let input = UnsafeMutablePointer<UInt8>.allocate(capacity: 128)
    var device: IOHIDDevice?
    var reply: [UInt8]?
    var sequence: UInt8 = 1
    var expected: (UInt8, UInt8) = (0, 0)
    var reportSize = 64
    let pid: Int

    init(pid: Int) { self.pid = pid; input.initialize(repeating: 0, count: 128) }
    deinit { close(); input.deallocate() }

    func open() throws {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x373B, kIOHIDProductIDKey: pid, kIOHIDPrimaryUsagePageKey: 0xFF60, kIOHIDPrimaryUsageKey: 0x61] as CFDictionary)
        guard IOHIDManagerOpen(manager, 0) == kIOReturnSuccess else { throw ProbeError("Manager open failed") }
        guard let selected = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first else { throw ProbeError("Vendor HID interface absent") }
        guard IOHIDDeviceOpen(selected, 0) == kIOReturnSuccess else { throw ProbeError("Device open failed") }
        device = selected
        reportSize = (IOHIDDeviceGetProperty(selected, kIOHIDMaxOutputReportSizeKey as CFString) as? NSNumber)?.intValue ?? 0
        guard reportSize == (pid == 0x119B ? 64 : 32) else { throw ProbeError("Unexpected output report size: \(reportSize)") }
        IOHIDDeviceRegisterInputReportCallback(selected, input, 128, { context, _, _, _, _, bytes, count in
            guard let context else { return }
            let probe = Unmanaged<Probe>.fromOpaque(context).takeUnretainedValue()
            var data = Array(UnsafeBufferPointer(start: bytes, count: count))
            if data.count >= 9 && data[0] != 0xAA && data[1] == 0xAA { data.removeFirst() }
            if data.count >= 8 && data[0] == 0xAA && data[1] == probe.expected.0 && data[5] == probe.expected.1 { probe.reply = data }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(selected, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        print("OPEN pid=\(String(pid, radix:16)) output=\(reportSize)")
    }
    func close() {
        if let device {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(device, 0)
            self.device = nil
        }
        IOHIDManagerClose(manager, 0)
    }
    @discardableResult func request(_ command: UInt8, offset: Int = 0, length: Int = 0, data: [UInt8] = []) throws -> [UInt8] {
        guard let device, length <= reportSize - 8, data.count <= reportSize - 8 else { throw ProbeError("Invalid request") }
        var packet = [UInt8](repeating: 0, count: reportSize)
        packet[0] = 0xAA; packet[1] = command; packet[2] = UInt8(truncatingIfNeeded: offset); packet[3] = UInt8(truncatingIfNeeded: offset >> 8); packet[4] = UInt8(length); packet[5] = sequence
        packet.replaceSubrange(8..<(8 + data.count), with: data)
        expected = (command, sequence); sequence &+= 1; reply = nil
        let result = packet.withUnsafeBufferPointer { IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count) }
        guard result == kIOReturnSuccess else { throw ProbeError("HID write failure \(result)") }
        let deadline = Date().addingTimeInterval(0.8)
        while reply == nil && Date() < deadline { CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.01, true) }
        guard let reply else { throw ProbeError(String(format:"Timeout command 0x%02x",command)) }
        print(String(format:"RX command=%02x offset=%d len=%d status=%02x ",command,offset,length,reply[7]) + reply.map{String(format:"%02x",$0)}.joined())
        guard reply[7] == 0x55 else { throw ProbeError("Device rejected command") }
        return Array(reply.dropFirst(8))
    }
    func read(_ command:UInt8, count:Int) throws -> [UInt8] {
        var bytes:[UInt8] = []
        for offset in stride(from:0,to:count,by:reportSize-8) { let n = min(reportSize-8,count-offset); let response = try request(command, offset:offset,length:n); guard response.count >= n else { throw ProbeError("Short response") }; bytes += response.prefix(n) }
        return bytes
    }
    func frame(_ command: UInt8, data: [UInt8]) throws {
        for offset in stride(from:0,to:data.count,by:reportSize-8) { let chunk=Array(data[offset..<min(data.count,offset+reportSize-8)]); try request(command,offset:offset,length:chunk.count,data:chunk) }
    }
}

let args = CommandLine.arguments
let probe = Probe(pid: args.contains("--wireless") ? 0x11FF : 0x119B)
do {
    try probe.open()
    try probe.request(0x10)
    let info = try probe.read(0x12,count:39)
    let config = try probe.read(0x14,count:probe.reportSize == 64 ? 56 : 64)
    print("INFO \(info.map{String(format:"%02x",$0)}.joined())")
    print("CONFIG \(config.map{String(format:"%02x",$0)}.joined())")
    if args.contains("--matrix") {
        guard probe.pid == 0x119B else { throw ProbeError("Wireless key matrix layout not yet verified") }
        let base = try probe.read(0x1A, count: 7 * 56)
        let fn = try probe.read(0x1C, count: 7 * 56)
        print("BASE_MATRIX \(base.map{String(format:"%02x",$0)}.joined())")
        print("FN_MATRIX \(fn.map{String(format:"%02x",$0)}.joined())")
    }
    func restoreConfiguration(_ expected: [UInt8]) throws {
        let current = try probe.read(0x14, count: expected.count)
        if current == expected { print("CONFIG_UNCHANGED true"); return }
        guard probe.pid == 0x119B, expected.count == 56,
            zip(current, expected).enumerated().allSatisfy({ index, pair in
                pair.0 == pair.1 || index == 2 || index == 30
            }) else { throw ProbeError("Unexpected unrelated changes; no restoration write performed") }
        try probe.request(0x15, offset: 0, length: 56, data: expected)
        try probe.request(0x15, offset: 56, length: 8, data: Array(repeating: 0, count: 8))
        var verified = try probe.read(0x14, count: 56)
        let deadline = Date().addingTimeInterval(1.5)
        while verified != expected && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            verified = try probe.read(0x14, count: 56)
        }
        print("RESTORE_VERIFIED \(verified == expected)")
        guard verified == expected else { throw ProbeError("Restoration did not verify") }
    }
    if args.contains("--restore-terminal-pixel") {
        guard probe.pid == 0x119B, config.count == 56 else { throw ProbeError("Use wired mode to restore terminal preset") }
        var restored = config
        restored[30] = 5
        try restoreConfiguration(restored)
    }
    let pixelTest = args.contains("--pixel") || args.contains("--dual")
    let dualTest = args.contains("--dual")
    if pixelTest {
        guard !dualTest || probe.pid == 0x119B else { throw ProbeError("Dual test requires verified wired restoration") }
        var testError: Error?
        do {
            let pixels: [UInt8] = (0..<36).flatMap { i -> [UInt8] in
                let on = i / 6 == i % 6 || i / 6 + i % 6 == 5
                return on ? [0xe0, 0x07] : [0,0]
            }
            try probe.frame(0x3C, data: pixels)
            if dualTest {
                // The official controller emits 84 key entries plus a sentinel at index 255.
                let backlight: [UInt8] = (0..<85).flatMap { i -> [UInt8] in
                    i < 84 ? (i % 2 == 0 ? [0x00, 0xf8] : [0x1f, 0x00]) : [0, 0]
                }
                try probe.frame(0x2E, data: backlight)
            }
            Thread.sleep(forTimeInterval: 3)
        } catch { testError = error }
        if dualTest { do { try probe.request(0x2F) } catch { testError = testError ?? error } }
        do { try probe.request(0x3D) } catch { testError = testError ?? error }
        try restoreConfiguration(config)
        if let testError { throw testError }
    }
    try probe.request(0x11)
} catch {
    if probe.device != nil { _ = try? probe.request(0x11) }
    probe.close()
    fputs("ERROR \(error)\n",stderr); exit(1)
}
