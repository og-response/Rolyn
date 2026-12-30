import Foundation

enum UniqueID {
    static func first<Row: Identifiable>(_ rows: some Sequence<Row>) -> [Row] {
        var seen = Set<Row.ID>()
        return rows.filter { seen.insert($0.id).inserted }
    }
}

extension Dictionary {
    init(first rows: some Sequence<Value>) where Value: Identifiable, Key == Value.ID {
        self.init()
        for row in rows where self[row.id] == nil {
            self[row.id] = row
        }
    }

    init<S: Sequence>(keepingFirst keysAndValues: S) where S.Element == (Key, Value) {
        self.init()
        for (key, value) in keysAndValues where self[key] == nil {
            self[key] = value
        }
    }
}
