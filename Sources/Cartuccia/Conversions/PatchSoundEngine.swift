import AppKit

/// Suoni della pagina «Applica patch», sintetizzati in memoria (nessun file): foley meccanico misurato, come lo scatto
/// di una cartuccia vera. I WAV si generano una volta sola in sottofondo e si riproducono con `NSSound(data:)`.
/// Suonano solo se macOS ha attivi gli effetti dell'interfaccia, se «Suoni» di Cartuccia è acceso (`toolSounds`)
/// e se l'interruttore della pagina (`patchSounds`) è acceso.
@MainActor
enum PatchSoundEngine {
    enum Sound: CaseIterable { case tick, insertROM, insertPatch, eject, slide }

    static let key = "patchSounds"
    private static var bank: [Sound: Data] = [:]
    private static var playing: [NSSound] = []
    private static var preparing = false

    /// Genera i suoni in sottofondo (chiamato all'apertura della pagina).
    static func prepare() {
        guard bank.isEmpty, !preparing else { return }
        preparing = true
        Task {
            let made = await Task.detached(priority: .utility) { Synth.all() }.value
            bank = made
            preparing = false
        }
    }

    static var enabled: Bool { enabled(patchToggle: true) }

    /// Effetti di macOS e «Suoni» di Cartuccia; `patchToggle` = anche l'interruttore della pagina Applica patch
    /// (gli altri pulsanti tattili, es. «Avvia lo schermo», seguono solo «Suoni»).
    static func enabled(patchToggle: Bool) -> Bool {
        let systemUI = CFPreferencesCopyAppValue("com.apple.sound.uiaudio.enabled" as CFString,
                                                 "com.apple.systemsound" as CFString) as? Int ?? 1
        let d = UserDefaults.standard
        return systemUI != 0 && (d.object(forKey: "toolSounds") as? Bool ?? true)
            && (!patchToggle || d.object(forKey: key) as? Bool ?? true)
    }

    static func play(_ s: Sound, after delay: Double = 0, patchToggle: Bool = true) {
        guard enabled(patchToggle: patchToggle) else { return }
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { play(s, patchToggle: patchToggle) }
            return
        }
        guard let data = bank[s], let sound = NSSound(data: data) else { return }
        sound.volume = 0.6
        playing.removeAll { !$0.isPlaying }
        playing.append(sound)
        sound.play()
    }
}

/// Sintesi: rumore filtrato per i transitori, sinusoidi smorzate per i corpi, inviluppi esponenziali.
private enum Synth {
    static let rate = 44_100.0

    static func all() -> [PatchSoundEngine.Sound: Data] {
        var out: [PatchSoundEngine.Sound: Data] = [:]
        for s in PatchSoundEngine.Sound.allCases {
            let samples: [Double]
            switch s {
            case .tick: samples = tick()
            case .insertROM: samples = clack()
            case .insertPatch: samples = doubleClick()
            case .eject: samples = eject()
            case .slide: samples = slide()
            }
            out[s] = wav(normalize(samples, peak: s == .slide ? 0.32 : 0.55))
        }
        return out
    }

    // MARK: suoni

    /// Micro tick morbido: transitorio di rumore acuto (4 ms) + un filo di corpo a 2,4 kHz.
    static func tick() -> [Double] {
        var b = buffer(0.045)
        addNoise(&b, at: 0, length: 0.004, decay: 0.0012, low: 2_500, high: 9_000, gain: 0.8)
        addTone(&b, at: 0, freq: 2_400, decay: 0.006, gain: 0.35)
        return b
    }

    /// Clack pieno della cartuccia che entra: colpo sordo del guscio + scatto plastico + risonanza corta del vano.
    static func clack() -> [Double] {
        var b = buffer(0.16)
        addTone(&b, at: 0, freq: 150, decay: 0.028, gain: 0.9, sweepTo: 95)
        addNoise(&b, at: 0, length: 0.012, decay: 0.004, low: 700, high: 4_500, gain: 0.9)
        addTone(&b, at: 0.001, freq: 920, decay: 0.018, gain: 0.35)
        addNoise(&b, at: 0.022, length: 0.006, decay: 0.0018, low: 2_000, high: 7_000, gain: 0.5)   // fermo che scatta
        addTone(&b, at: 0.022, freq: 1_650, decay: 0.01, gain: 0.25)
        return b
    }

    /// Doppio scatto più acuto e preciso della tessera della patch.
    static func doubleClick() -> [Double] {
        var b = buffer(0.09)
        addNoise(&b, at: 0, length: 0.005, decay: 0.0014, low: 2_200, high: 8_500, gain: 0.8)
        addTone(&b, at: 0, freq: 2_100, decay: 0.008, gain: 0.35)
        addNoise(&b, at: 0.034, length: 0.005, decay: 0.0014, low: 2_800, high: 9_500, gain: 0.65)
        addTone(&b, at: 0.034, freq: 2_750, decay: 0.007, gain: 0.3)
        return b
    }

    /// Scatto a molla (pop) e poi una breve risonanza armonica calda di conferma.
    static func eject() -> [Double] {
        var b = buffer(0.75)
        addNoise(&b, at: 0, length: 0.008, decay: 0.0025, low: 1_200, high: 6_500, gain: 0.85)
        addTone(&b, at: 0, freq: 260, decay: 0.03, gain: 0.7, sweepTo: 820)        // molla che si scarica
        addTone(&b, at: 0.004, freq: 1_400, decay: 0.012, gain: 0.25)
        // accordo caldo (Sol4 · Re5 · Sol5) con attacco morbido
        for (f, g) in [(392.0, 0.22), (587.3, 0.15), (784.0, 0.1)] {
            addTone(&b, at: 0.07, freq: f, decay: 0.22, gain: g, attack: 0.012)
            addTone(&b, at: 0.07, freq: f * 2.003, decay: 0.12, gain: g * 0.25, attack: 0.012)
        }
        return b
    }

    /// Fruscio di scivolamento: rumore che si apre e si chiude, filtro che scende appena.
    static func slide() -> [Double] {
        let len = 0.3
        var b = buffer(len + 0.02)
        var rng = Rng(seed: 7)
        var lp = 0.0, hp = 0.0, prev = 0.0
        for i in 0..<Int(len * rate) {
            let t = Double(i) / rate, u = t / len
            let env = pow(sin(.pi * u), 1.6)
            let cutoff = 3_200 - 1_800 * u
            let a = alpha(cutoff)
            let n = rng.next()
            lp += a * (n - lp)
            let ah = alpha(300)
            hp += ah * (lp - hp)
            let v = lp - hp
            b[i] += (v * 0.7 + prev * 0.3) * env
            prev = v
        }
        return b
    }

    // MARK: mattoni

    static func buffer(_ seconds: Double) -> [Double] { Array(repeating: 0, count: Int(seconds * rate)) }
    static func alpha(_ cutoff: Double) -> Double { 1 - exp(-2 * .pi * cutoff / rate) }

    static func addTone(_ b: inout [Double], at start: Double, freq: Double, decay: Double, gain: Double,
                        sweepTo: Double? = nil, attack: Double = 0.0005) {
        let s0 = Int(start * rate)
        let n = min(b.count - s0, Int(decay * 8 * rate))
        guard n > 0 else { return }
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / rate
            let f = sweepTo.map { freq + ($0 - freq) * min(1, t / (decay * 1.5)) } ?? freq
            phase += 2 * .pi * f / rate
            let env = min(1, t / attack) * exp(-t / decay)
            b[s0 + i] += sin(phase) * env * gain
        }
    }

    static func addNoise(_ b: inout [Double], at start: Double, length: Double, decay: Double,
                         low: Double, high: Double, gain: Double) {
        let s0 = Int(start * rate)
        let n = min(b.count - s0, Int((length + decay * 6) * rate))
        guard n > 0 else { return }
        var rng = Rng(seed: UInt64(start * 1_000_000) &+ UInt64(low))
        var lp = 0.0, hp = 0.0
        let al = alpha(high), ah = alpha(low)
        for i in 0..<n {
            let t = Double(i) / rate
            lp += al * (rng.next() - lp)
            hp += ah * (lp - hp)
            let env = t < length ? 1 : exp(-(t - length) / decay)
            b[s0 + i] += (lp - hp) * env * gain * 2.5
        }
    }

    static func normalize(_ b: [Double], peak: Double) -> [Double] {
        let m = b.map(abs).max() ?? 0
        guard m > 0 else { return b }
        // dissolvenza di 3 ms alla fine: niente scatti digitali
        let fade = Int(0.003 * rate)
        return b.enumerated().map { i, v in
            let tail = i > b.count - fade ? Double(b.count - i) / Double(fade) : 1
            return v / m * peak * tail
        }
    }

    /// PCM 16 bit mono.
    static func wav(_ samples: [Double]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for s in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, s)) * 32_000))) }
        return d
    }

    struct Rng {
        var state: UInt64
        init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(Int64(bitPattern: (state >> 11) << 11)) / Double(Int64.max)
        }
    }
}
