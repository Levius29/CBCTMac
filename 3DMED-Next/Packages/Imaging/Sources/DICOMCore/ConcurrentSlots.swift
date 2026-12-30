import Foundation

// Gli attrezzi minimi per dividere un lavoro fra i processori e raccoglierlo in ordine.

/// Una casella per lavoro. Ogni lavoro scrive la propria e nessun'altra.
final class ConcurrentSlots<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value?]

    init(count: Int) { values = Array(repeating: nil, count: count) }

    subscript(index: Int) -> Value? {
        get { lock.withLock { values[index] } }
        set { lock.withLock { values[index] = newValue } }
    }

    var all: [Value?] { lock.withLock { values } }
}

/// Un contatore che chiama chi ascolta **dentro** il blocco, così i valori arrivano crescenti.
final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment(_ report: (Int) -> Void) {
        lock.withLock {
            value += 1
            report(value)
        }
    }
}
