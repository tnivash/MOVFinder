import Foundation

public enum DLNADiscovery {
    public static func scan(timeout: TimeInterval = 4) async -> [CastDevice] {
        let locations = await SSDP.search(timeout: timeout)
        return await withTaskGroup(of: CastDevice?.self) { group in
            for location in locations {
                group.addTask { try? await DeviceDescription.fetch(location) }
            }
            var devices: [String: CastDevice] = [:]
            for await device in group {
                if let device { devices[device.id] = device }
            }
            return devices.values.sorted { $0.name < $1.name }
        }
    }
}
