import Foundation
import CHarbor

/// Use the shared `group` object type, including groups with no hosts.
/// Legacy host.group values remain discoverable without creating fake hosts.
public enum HostGroups {
    public enum CreateResult: Equatable {
        case created(String), existing(String), empty, failed
    }

    public static func names(in vault: OpaquePointer, includeLegacy: Bool = true) -> [String]? {
        var names: [String] = []
        var seen = Set<String>()
        for type in includeLegacy ? ["group", "host"] : ["group"] {
            var objects: UnsafeMutablePointer<OpaquePointer?>?
            var count = 0
            guard hb_vault_list(vault, type, &objects, &count) == HB_OK else { return nil }
            let records = (0..<count).compactMap { objects?[$0] }
            let sorted = records.sorted {
                hb_obj_get_int($0, "order", 0) < hb_obj_get_int($1, "order", 0)
            }
            for object in sorted {
                let field = type == "group" ? "name" : "group"
                let name = hb_obj_get_str(object, field).map { String(cString: $0) } ?? ""
                if !name.isEmpty, seen.insert(name).inserted { names.append(name) }
            }
            records.forEach { hb_obj_free($0) }
            free(objects)
        }
        return names
    }

    public static func create(_ input: String, in vault: OpaquePointer) -> CreateResult {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .empty }
        guard let names = names(in: vault, includeLegacy: false) else { return .failed }
        guard !names.contains(name) else { return .existing(name) }
        guard let object = hb_obj_new("group") else { return .failed }
        defer { hb_obj_free(object) }
        hb_obj_set_str(object, "name", name)
        hb_obj_set_int(object, "order", Int64(Date().timeIntervalSince1970 * 1000))
        return hb_vault_put(vault, object) == HB_OK ? .created(name) : .failed
    }
}
