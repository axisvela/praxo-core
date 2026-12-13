import Foundation

struct PortableSharedExtensionPlan: Equatable {
    var id: String
    var version: String
    var digest: String
    var permissions: [String]

    init(id: String,
         version: String = "",
         digest: String = "",
         permissions: [String] = []) {
        self.id = id
        self.version = version
        self.digest = digest
        self.permissions = permissions
    }
}

protocol PortableSharedExtensionInstaller {
    func plan(id: String, config: [String: Any]) throws -> PortableSharedExtensionPlan
    func install(_ plan: PortableSharedExtensionPlan) throws -> Any
    func activate(_ installed: Any) throws
    func cleanup(_ plan: PortableSharedExtensionPlan) throws
}

extension PortableSharedExtensionInstaller {
    func cleanup(_ plan: PortableSharedExtensionPlan) throws {
    }
}
