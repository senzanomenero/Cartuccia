import Testing
import Foundation
@testable import ADBKit
@testable import Cartuccia

extension AllFakeThorTests {
/// Eventi della conchiglia: righe consegnate una per una; `cancel()` sblocca subito il thread anche con il comando
/// ancora aperto (la sessione deve poter finire in qualsiasi momento).
@Suite("Comandi shell aperti", .serialized)
struct ShellStreamTests {
    final class Lines: @unchecked Sendable {
        let lock = NSLock(); var all: [String] = []
        func add(_ l: String) { lock.withLock { all.append(l) } }
    }

    @Test func linesArriveOneByOne() throws {
        let t = try FakeThor(); defer { t.close() }
        let got = Lines()
        ShellStream().run(serial: t.serial, command: "printf 'EV_SW SW_LID 00000001\\nEV_SYN SYN_REPORT 0\\nEV_SW SW_LID 00000000\\n'") { got.add($0) }
        #expect(got.all.count == 3)
        #expect(got.all.compactMap(ThorLid.parseLidEvent) == [true, false])
    }

    @Test func cancelUnblocksAnOpenCommand() throws {
        let t = try FakeThor(); defer { t.close() }
        let s = ShellStream()
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { s.run(serial: t.serial, command: "sleep 20") { _ in }; done.signal() }
        Thread.sleep(forTimeInterval: 0.4)
        let t0 = Date()
        s.cancel()
        #expect(done.wait(timeout: .now() + 3) == .success)
        #expect(Date().timeIntervalSince(t0) < 3)
    }

    /// Stdin lasciato aperto: il comando parte solo quando arriva la riga di `finish`, che poi chiude tutto.
    @Test func finishSendsALineAndCloses() throws {
        let t = try FakeThor(); defer { t.close() }
        let s = ShellStream(), got = Lines(), done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { s.run(serial: t.serial, command: "echo partito", keepStdinOpen: true) { got.add($0) }; done.signal() }
        Thread.sleep(forTimeInterval: 0.4)
        #expect(got.all.isEmpty)
        s.finish("end\n")
        #expect(done.wait(timeout: .now() + 3) == .success)
        #expect(got.all == ["partito"])
    }
}
}
