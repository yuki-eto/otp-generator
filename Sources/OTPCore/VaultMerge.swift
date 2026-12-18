import Foundation

public enum VaultMerge {
    public static func merge(_ base: VaultPayload, _ others: [VaultPayload]) -> VaultPayload {
        let all = [base] + others
        var deleted: [UUID] = []
        var deletedSet = Set<UUID>()
        for id in all.flatMap(\.deletedIDs) where deletedSet.insert(id).inserted {
            deleted.append(id)
        }
        var seen = Set<UUID>()
        var entries: [OTPEntry] = []
        for e in all.flatMap(\.entries) where seen.insert(e.id).inserted && !deletedSet.contains(e.id) {
            entries.append(e)
        }
        return VaultPayload(entries: entries, updatedAt: Date(), deletedIDs: deleted)
    }

    public static func sameContent(_ a: VaultPayload, _ b: VaultPayload) -> Bool {
        a.entries == b.entries && Set(a.deletedIDs) == Set(b.deletedIDs)
    }
}
