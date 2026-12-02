#if os(macOS)
import Foundation

/// A Codable value kept in UserDefaults as JSON: read when the owner is created, written again
/// after every change. Falls back to the initial value when nothing (or nothing readable) is stored.
@propertyWrapper
struct StoredInDefaults<Value: Codable> {
    private let key: String

    var wrappedValue: Value {
        didSet {
            if let data = try? JSONEncoder().encode(wrappedValue) { UserDefaults.standard.set(data, forKey: key) }
        }
    }

    init(wrappedValue initial: Value, _ key: String) {
        self.key = key
        if let data = UserDefaults.standard.data(forKey: key),
           let stored = try? JSONDecoder().decode(Value.self, from: data) {
            wrappedValue = stored
        } else {
            wrappedValue = initial
        }
    }
}
#endif
