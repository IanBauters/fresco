// Fresco — shared clock over UDP.
//
// The node sends [seq UInt32][t1 Double][0 Double] every 100 ms.
// The conductor answers [seq][t1][t2] with t2 = its host clock on receipt.
// offset = t2 - (t1 + t3) / 2, using the low-RTT samples only.
import Foundation
import Network

final class ClockServer {
    private let queue = DispatchQueue(label: "fresco.clock.server", qos: .userInteractive)
    private var listener: NWListener?
    private let failureText = Locked<String?>(nil)

    /// Why the clock server could not start, or nil.
    var failure: String? { failureText.get() }

    func start() {
        do {
            let params = NWParameters.udp
            params.serviceClass = .interactiveVoice
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Fresco.clockPort)!)
            l.newConnectionHandler = { [weak self] c in
                guard let self else { return }
                c.start(queue: self.queue)
                self.serve(c)
            }
            l.stateUpdateHandler = { [weak self] state in
                if case .failed(let e) = state { self?.failureText.set("Clock port \(Fresco.clockPort) is not available: \(e)") }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            failureText.set("Clock: \(error)")
        }
    }

    private func serve(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            let t2 = hostNow()
            if let data, data.count == 20 {
                var reply = Data(data.prefix(12))
                reply.appendRaw(t2)
                c.send(content: reply, completion: .idempotent)
            }
            if error == nil {
                self?.serve(c)
            } else {
                c.cancel()
            }
        }
    }
}

final class ClockClient {
    private let queue = DispatchQueue(label: "fresco.clock.client", qos: .userInteractive)
    private let lock = NSLock()
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var host: NWEndpoint.Host?
    private var port: UInt16 = 0
    private var seq: UInt32 = 0
    private var samples: [(rtt: Double, offset: Double)] = []

    private var _offset = 0.0
    private var _rtt = 0.0
    private var _jitter = 0.0
    private var _synced = false
    private var _lastReply = -1000.0

    /// conductor clock = local host clock + offset
    var offset: Double { lock.lock(); defer { lock.unlock() }; return _offset }
    var rtt: Double { lock.lock(); defer { lock.unlock() }; return _rtt }
    var jitter: Double { lock.lock(); defer { lock.unlock() }; return _jitter }
    var synced: Bool {
        lock.lock(); defer { lock.unlock() }
        return _synced && hostNow() - _lastReply < 5
    }
    var hasEverSynced: Bool { lock.lock(); defer { lock.unlock() }; return _synced }

    func sharedNow() -> Double { hostNow() + offset }

    func start(host: NWEndpoint.Host, port: UInt16) {
        queue.async {
            if self.host == host && self.port == port && self.timer != nil { return }
            self.host = host
            self.port = port
            self.samples.removeAll()
            self.lock.lock(); self._synced = false; self.lock.unlock()
            self.connection?.cancel()
            self.connection = nil
            if self.timer == nil {
                let t = DispatchSource.makeTimerSource(queue: self.queue)
                t.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(2))
                t.setEventHandler { [weak self] in self?.ping() }
                t.resume()
                self.timer = t
            }
        }
    }

    private func makeConnection() {
        guard let host, let p = NWEndpoint.Port(rawValue: port) else { return }
        let params = NWParameters.udp
        params.serviceClass = .interactiveVoice
        let c = NWConnection(host: host, port: p, using: params)
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            switch state {
            case .failed, .cancelled:
                if self.connection === c { self.connection = nil }
            default: break
            }
        }
        connection = c
        c.start(queue: queue)
        receive(on: c)
    }

    private func ping() {
        if connection == nil { makeConnection() }
        guard let c = connection else { return }
        seq &+= 1
        var d = Data(capacity: 20)
        d.appendRaw(seq)
        d.appendRaw(hostNow())
        d.appendRaw(Double(0))
        c.send(content: d, completion: .idempotent)
    }

    private func receive(on c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            let t3 = hostNow()
            guard let self else { return }
            if let data, data.count >= 20 { self.process(data, t3: t3) }
            guard self.connection === c else { return }
            if error == nil {
                self.receive(on: c)
            } else {
                c.cancel()
            }
        }
    }

    private func process(_ d: Data, t3: Double) {
        let t1 = d.readRaw(Double.self, at: 4)
        let t2 = d.readRaw(Double.self, at: 12)
        let rtt = t3 - t1
        guard rtt >= 0, rtt < 0.5 else { return }
        samples.append((rtt: rtt, offset: t2 - (t1 + t3) / 2))
        if samples.count > 60 { samples.removeFirst(samples.count - 60) }

        let best = samples.sorted { $0.rtt < $1.rtt }.prefix(max(3, samples.count / 4))
        let offs = best.map { $0.offset }.sorted()
        let median = offs[offs.count / 2]
        let mean = offs.reduce(0, +) / Double(offs.count)
        let sd = (offs.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(offs.count)).squareRoot()

        lock.lock()
        _offset = median
        _rtt = best.first?.rtt ?? rtt
        _jitter = sd
        _lastReply = t3
        if samples.count >= 8 { _synced = true }
        lock.unlock()
    }
}
