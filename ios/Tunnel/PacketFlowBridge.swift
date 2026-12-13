import Darwin
import Foundation
import NetworkExtension

final class PacketFlowBridge {
    private let packetFlow: NEPacketTunnelFlow
    private let fileDescriptor: Int32
    private let queue = DispatchQueue(label: "com.openvpn.ios.packet-flow")
    private let stateLock = NSLock()
    private var readSource: DispatchSourceRead?
    private var stopped = false

    init(packetFlow: NEPacketTunnelFlow, fileDescriptor: Int32) {
        self.packetFlow = packetFlow
        self.fileDescriptor = fileDescriptor
        start()
    }

    func stop() {
        stateLock.lock()
        let alreadyStopped = stopped
        stopped = true
        stateLock.unlock()
        guard !alreadyStopped else {
            return
        }
        queue.async { [weak self] in
            self?.readSource?.cancel()
            self?.readSource = nil
        }
    }

    private func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fileDescriptor, queue: queue)
        source.setEventHandler { [weak self] in
            self?.readFromTunnelAdapter()
        }
        source.setCancelHandler { [fileDescriptor = self.fileDescriptor] in
            close(fileDescriptor)
        }
        readSource = source
        source.resume()
        readFromSystem()
    }

    private func readFromSystem() {
        guard !isStopped else {
            return
        }
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self, !self.isStopped else {
                return
            }
            for packet in packets {
                packet.withUnsafeBytes { buffer in
                    guard let baseAddress = buffer.baseAddress else {
                        return
                    }
                    _ = write(self.fileDescriptor, baseAddress, buffer.count)
                }
            }
            self.readFromSystem()
        }
    }

    private func readFromTunnelAdapter() {
        guard !isStopped else {
            return
        }
        var buffer = [UInt8](repeating: 0, count: 65_535)
        let count = buffer.withUnsafeMutableBytes { bytes in
            read(fileDescriptor, bytes.baseAddress, bytes.count)
        }
        if count < 0 {
            let readError = errno
            if readError == EAGAIN || readError == EWOULDBLOCK || readError == EINTR {
                return
            }
            readSource?.cancel()
            readSource = nil
            return
        }
        guard count > 0 else {
            readSource?.cancel()
            readSource = nil
            return
        }
        let packet = Data(buffer.prefix(count))
        let family = protocolFamily(for: packet)
        _ = packetFlow.writePackets([packet], withProtocols: [NSNumber(value: family)])
    }

    private func protocolFamily(for packet: Data) -> Int32 {
        guard let version = packet.first else {
            return AF_INET
        }
        return (version >> 4) == 6 ? AF_INET6 : AF_INET
    }

    private var isStopped: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }
}

func makeTunnelSocketPair() throws -> (Int32, Int32) {
    var descriptors: [Int32] = [-1, -1]
    let result = descriptors.withUnsafeMutableBufferPointer { buffer in
        socketpair(AF_UNIX, SOCK_DGRAM, 0, buffer.baseAddress)
    }
    guard result == 0 else {
        throw openVPNError("创建隧道 socketpair 失败：\(String(cString: strerror(errno)))")
    }
    for descriptor in descriptors {
        let flags = fcntl(descriptor, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        }
    }
    return (descriptors[0], descriptors[1])
}
