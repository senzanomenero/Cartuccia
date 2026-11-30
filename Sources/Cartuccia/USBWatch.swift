import Foundation
import IOKit

/// Cosa c'è sul cavo, letto dal registro USB del Mac (solo lettura, senza adb).
/// Con il Debug USB spento adb non vede nulla, ma il Mac sì: produttore «AYN» senza l'interfaccia ADB
/// (classe 255, sottoclasse 66, protocollo 1). Verificato sul Thor: a debug spento resta solo MTP.
enum USBWatch {
    /// Una console Ayn è sul cavo ma non espone ADB (Debug USB spento).
    static func aynWithoutDebug() -> Bool {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(it) }
        var found = false
        while case let dev = IOIteratorNext(it), dev != 0 {
            defer { IOObjectRelease(dev) }
            guard (property(dev, "USB Vendor Name") as? String)?.uppercased() == "AYN" else { continue }
            let interfaces = childInterfaces(dev)
            // nessuna interfaccia letta = il dispositivo si sta ancora presentando: non si può dire nulla
            if interfaces.isEmpty { continue }
            if interfaces.contains(where: { $0 == [255, 66, 1] }) { return false }
            found = true
        }
        return found
    }

    private static func property(_ e: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func childInterfaces(_ dev: io_registry_entry_t) -> [[Int]] {
        var it: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(dev, kIOServicePlane, &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [[Int]] = []
        while case let c = IOIteratorNext(it), c != 0 {
            defer { IOObjectRelease(c) }
            let v = ["bInterfaceClass", "bInterfaceSubClass", "bInterfaceProtocol"].compactMap { property(c, $0) as? Int }
            if v.count == 3 { out.append(v) }
        }
        return out
    }
}
