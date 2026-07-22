import DiskArbitration
import Darwin
import Foundation
import IOKit

public enum StorageDeviceResolver {
    private final class ProfileBox: NSObject {
        let value: StorageDeviceProfile

        init(_ value: StorageDeviceProfile) {
            self.value = value
        }
    }

    private struct PhysicalDiskDetails {
        let identifier: String
        let mediumType: StorageMediumType
    }

    private struct DiskUtilityDetails {
        let persistentIdentifier: String?
        let mediumType: StorageMediumType
    }

    private static let profileCache = NSCache<NSString, ProfileBox>()
    private static let profileLock = NSLock()

    public static func profile(for url: URL) -> StorageDeviceProfile {
        let standardizedURL = url.standardizedFileURL
        let keys: Set<URLResourceKey> = [
            .volumeIsInternalKey,
            .volumeIsLocalKey,
            .volumeIsRemovableKey,
            .volumeNameKey
        ]
        let values = (try? standardizedURL.resourceValues(forKeys: keys)) ?? URLResourceValues()
        let attributes = try? FileManager.default.attributesOfItem(atPath: standardizedURL.path)
        let device = (attributes?[.systemNumber] as? NSNumber)?.uint64Value ?? 0
        let inode = (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let fileSystemIdentifier = (device == 0 && inode == 0)
            ? "path:\(standardizedURL.path)"
            : "\(device):\(inode)"
        return profile(
            at: standardizedURL,
            values: values,
            fileSystemIdentifier: fileSystemIdentifier
        )
    }

    static func profile(
        at url: URL,
        values: URLResourceValues,
        fileSystemIdentifier: String
    ) -> StorageDeviceProfile {
        let fallback = StorageDeviceProfile.unknown(
            for: url,
            fileSystemIdentifier: fileSystemIdentifier
        )
        if let cached = profileCache.object(forKey: fallback.identifier as NSString) {
            return cached.value
        }

        profileLock.lock()
        defer { profileLock.unlock() }
        if let cached = profileCache.object(forKey: fallback.identifier as NSString) {
            return cached.value
        }

        let kind: StorageDeviceKind
        if values.volumeIsLocal == false {
            kind = .network
        } else if values.volumeIsInternal == true {
            kind = .internalDrive
        } else if values.volumeIsRemovable == true || url.path.hasPrefix("/Volumes/") {
            kind = .externalOrRemovable
        } else {
            kind = .unknown
        }

        let disk = physicalDiskDetails(for: url)
        let profile = StorageDeviceProfile(
            identifier: disk?.identifier ?? fallback.identifier,
            kind: kind,
            displayName: values.volumeName ?? fallback.displayName,
            mediumType: disk?.mediumType ?? .unknown
        )
        profileCache.setObject(ProfileBox(profile), forKey: fallback.identifier as NSString)
        return profile
    }

    private static func physicalDiskDetails(for url: URL) -> PhysicalDiskDetails? {
        guard let mountedBSDName = mountedBSDName(for: url), mountedBSDName.hasPrefix("disk") else {
            return nil
        }
        let wholeBSDName = wholeDiskBSDName(for: mountedBSDName) ?? mountedBSDName
        let utilityDetails = diskUtilityDetails(for: wholeBSDName)
        let registryMedium = registryMediumType(for: wholeBSDName)
        let medium = utilityDetails?.mediumType == .unknown
            ? registryMedium
            : (utilityDetails?.mediumType ?? registryMedium)
        let identifier = utilityDetails?.persistentIdentifier
            ?? registryPersistentIdentifier(for: wholeBSDName)
            ?? "disk:\(wholeBSDName)"
        return PhysicalDiskDetails(identifier: identifier, mediumType: medium)
    }

    private static func wholeDiskBSDName(for bsdName: String) -> String? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, "/dev/\(bsdName)") else {
            return nil
        }
        let wholeDisk = DADiskCopyWholeDisk(disk) ?? disk
        guard let rawName = DADiskGetBSDName(wholeDisk) else { return nil }
        let name = String(cString: rawName)
        return name.isEmpty ? nil : name
    }

    private static func diskUtilityDetails(for bsdName: String) -> DiskUtilityDetails? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = ["info", "-plist", "/dev/\(bsdName)"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(1.5)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        guard !process.isRunning else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard
            let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
            let values = object as? [String: Any]
        else {
            return nil
        }

        let persistentIdentifier = (values["DiskUUID"] as? String)
            ?? (values["MediaUUID"] as? String)
        let solidState = (values["SolidState"] as? NSNumber)?.boolValue
        let medium: StorageMediumType
        if let solidState {
            medium = solidState ? .solidState : .rotational
        } else {
            medium = .unknown
        }
        return DiskUtilityDetails(
            persistentIdentifier: persistentIdentifier.map { "media:\($0.lowercased())" },
            mediumType: medium
        )
    }

    private static func registryMediumType(for bsdName: String) -> StorageMediumType {
        guard let service = registryService(for: bsdName) else { return .unknown }
        defer { IOObjectRelease(service) }

        if let solidState = registryProperty("Solid State", service: service) as? NSNumber {
            return solidState.boolValue ? .solidState : .rotational
        }
        if let mediumType = registryProperty("Medium Type", service: service) as? String {
            let normalized = mediumType.lowercased()
            if normalized.contains("solid") { return .solidState }
            if normalized.contains("rotation") { return .rotational }
        }
        if let rotationRate = registryProperty("Rotation Rate", service: service) as? NSNumber,
           rotationRate.intValue > 0 {
            return .rotational
        }
        return .unknown
    }

    private static func registryPersistentIdentifier(for bsdName: String) -> String? {
        guard let service = registryService(for: bsdName) else { return nil }
        defer { IOObjectRelease(service) }
        guard let uuid = registryProperty("UUID", service: service) as? String, !uuid.isEmpty else {
            return nil
        }
        return "media:\(uuid.lowercased())"
    }

    private static func registryService(for bsdName: String) -> io_service_t? {
        guard let matching = bsdName.withCString({
            IOBSDNameMatching(kIOMainPortDefault, 0, $0)
        }) else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        return service == IO_OBJECT_NULL ? nil : service
    }

    private static func registryProperty(_ key: String, service: io_service_t) -> AnyObject? {
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        return IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            key as CFString,
            kCFAllocatorDefault,
            options
        )
    }

    private static func mountedBSDName(for url: URL) -> String? {
        var fileSystem = statfs()
        let succeeded = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return statfs(path, &fileSystem) == 0
        }
        guard succeeded else { return nil }

        let capacity = MemoryLayout.size(ofValue: fileSystem.f_mntfromname)
        let mountedFrom = withUnsafePointer(to: &fileSystem.f_mntfromname) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
        return mountedFrom.hasPrefix("/dev/") ? String(mountedFrom.dropFirst(5)) : nil
    }
}
