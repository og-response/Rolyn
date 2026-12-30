// Prints the emoji catalog as JSON — the input for
// Tools/build_emoji_keywords.py, and the allowed-value list for the
// on-device model.
// Emoji only: suggestions stay colourful, and SF Symbols are never suggested.
//
//   swiftc -parse-as-library Rolyn/Domain/IconCatalog.swift Tools/dump_icons.swift -o /tmp/dump_icons
//   /tmp/dump_icons > Tools/emoji-catalog.json
import Foundation

@main
enum DumpIcons {
    static func main() throws {
        let emoji = IconCatalog.allIcons.filter(IconCatalog.isEmoji).sorted()
        let data = try JSONSerialization.data(withJSONObject: emoji, options: [.prettyPrinted])
        FileHandle.standardOutput.write(data)
    }
}
