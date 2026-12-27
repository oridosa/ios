import Foundation

/// 최근에 연결한 덕캐스트 PC 주소를 기기에 저장해 둔다(UserDefaults).
final class RecentConnectionsStore: ObservableObject {
    @Published private(set) var items: [DuckConnection] = []

    private let storageKey = "duckcast.recent.connections"
    private let maxItems = 10

    init() {
        load()
    }

    func add(_ connection: DuckConnection) {
        var item = connection
        item.id = UUID()
        item.lastUsed = Date()
        items.removeAll {
            $0.host.caseInsensitiveCompare(item.host) == .orderedSame &&
            $0.port == item.port &&
            $0.pin == item.pin
        }
        items.insert(item, at: 0)
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        save()
    }

    func remove(_ connection: DuckConnection) {
        items.removeAll { $0.id == connection.id }
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let list = try? JSONDecoder().decode([DuckConnection].self, from: data) else {
            return
        }
        items = list
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
