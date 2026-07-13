import Foundation
import SameOrNotCore
import Testing

@Suite("清理计划安全")
struct CleanupPlannerTests {
    @Test("跨结果组勾选不能删掉完全相同组的所有副本")
    func overlappingGroupsKeepOnePhysicalCopy() {
        let a = URL(fileURLWithPath: "/tmp/cleanup-plan/a.jpg")
        let b = URL(fileURLWithPath: "/tmp/cleanup-plan/b.jpg")
        let c = URL(fileURLWithPath: "/tmp/cleanup-plan/c.jpg")
        let groups = [
            CleanupPreservationGroup(id: "exact", members: [
                CleanupMember(id: "a", targetURL: a),
                CleanupMember(id: "b", targetURL: b)
            ]),
            CleanupPreservationGroup(id: "similar", members: [
                CleanupMember(id: "a", targetURL: a),
                CleanupMember(id: "b", targetURL: b),
                CleanupMember(id: "c", targetURL: c)
            ])
        ]

        expectUnsafePlan(selectedIDs: ["a", "b"], groups: groups, expectedUnsafeGroups: 1)
    }

    @Test("同一压缩包内的多个条目按真实压缩包作为一个清理单位")
    func archiveEntriesShareOnePhysicalTarget() {
        let archive = URL(fileURLWithPath: "/tmp/cleanup-plan/archive.zip")
        let group = CleanupPreservationGroup(id: "archive", members: [
            CleanupMember(id: "entry-1", targetURL: archive),
            CleanupMember(id: "entry-2", targetURL: archive)
        ])

        expectUnsafePlan(selectedIDs: ["entry-1"], groups: [group], expectedUnsafeGroups: 1)
    }

    @Test("父文件夹与另一位置子文件的交叉勾选会被拦截")
    func parentAndChildCrossSelectionIsRejected() {
        let rootA = URL(fileURLWithPath: "/tmp/cleanup-plan/root-a")
        let rootB = URL(fileURLWithPath: "/tmp/cleanup-plan/root-b")
        let fileA = rootA.appendingPathComponent("same.dat")
        let fileB = rootB.appendingPathComponent("same.dat")
        let groups = [
            CleanupPreservationGroup(id: "folder", members: [
                CleanupMember(id: "root-a", targetURL: rootA),
                CleanupMember(id: "root-b", targetURL: rootB)
            ]),
            CleanupPreservationGroup(id: "file", members: [
                CleanupMember(id: "file-a", targetURL: fileA),
                CleanupMember(id: "file-b", targetURL: fileB)
            ])
        ]

        expectUnsafePlan(selectedIDs: ["root-a", "file-b"], groups: groups, expectedUnsafeGroups: 1)
    }

    @Test("删除子文件会使需要完整保留的文件夹副本失效")
    func deletingChildrenInvalidatesIntactFolderCopies() {
        let rootA = URL(fileURLWithPath: "/tmp/cleanup-plan/root-a")
        let rootB = URL(fileURLWithPath: "/tmp/cleanup-plan/root-b")
        let fileA = rootA.appendingPathComponent("same.dat")
        let fileB = rootB.appendingPathComponent("same.dat")
        let fileC = URL(fileURLWithPath: "/tmp/cleanup-plan/root-c/same.dat")
        let groups = [
            CleanupPreservationGroup(id: "folder", members: [
                CleanupMember(id: "root-a", targetURL: rootA, requiresIntactContents: true),
                CleanupMember(id: "root-b", targetURL: rootB, requiresIntactContents: true)
            ]),
            CleanupPreservationGroup(id: "file", members: [
                CleanupMember(id: "file-a", targetURL: fileA),
                CleanupMember(id: "file-b", targetURL: fileB),
                CleanupMember(id: "file-c", targetURL: fileC)
            ])
        ]

        expectUnsafePlan(selectedIDs: ["file-a", "file-b"], groups: groups, expectedUnsafeGroups: 1)
    }

    @Test("自动选择会主动取消造成跨组冲突的勾选")
    func automaticSelectionIsPrunedToSafeTargets() throws {
        let a = URL(fileURLWithPath: "/tmp/cleanup-plan/a.jpg")
        let b = URL(fileURLWithPath: "/tmp/cleanup-plan/b.jpg")
        let c = URL(fileURLWithPath: "/tmp/cleanup-plan/c.jpg")
        let groups = [
            CleanupPreservationGroup(id: "exact", members: [
                CleanupMember(id: "a", targetURL: a),
                CleanupMember(id: "b", targetURL: b)
            ]),
            CleanupPreservationGroup(id: "similar", members: [
                CleanupMember(id: "a", targetURL: a),
                CleanupMember(id: "b", targetURL: b),
                CleanupMember(id: "c", targetURL: c)
            ])
        ]

        let selection = CleanupPlanner.makeSafeSelection(
            preferredSelectedMemberIDs: ["a", "b"],
            groups: groups
        )
        let plan = try CleanupPlanner.makePlan(selectedMemberIDs: selection, groups: groups)

        #expect(selection.count == 1)
        #expect(plan.targets.count == 1)
    }

    @Test("安全计划会合并重复目标并折叠父子路径")
    func safePlanCollapsesNestedTargets() throws {
        let rootA = URL(fileURLWithPath: "/tmp/cleanup-plan/root-a")
        let rootB = URL(fileURLWithPath: "/tmp/cleanup-plan/root-b")
        let childB = rootB.appendingPathComponent("child.dat")
        let group = CleanupPreservationGroup(id: "folder", members: [
            CleanupMember(id: "root-a", targetURL: rootA),
            CleanupMember(id: "root-b", targetURL: rootB),
            CleanupMember(id: "child-b", targetURL: childB)
        ])

        let plan = try CleanupPlanner.makePlan(
            selectedMemberIDs: ["root-b", "child-b"],
            groups: [group]
        )

        #expect(plan.targets == [rootB.standardizedFileURL])
    }

    private func expectUnsafePlan(
        selectedIDs: Set<String>,
        groups: [CleanupPreservationGroup],
        expectedUnsafeGroups: Int
    ) {
        do {
            _ = try CleanupPlanner.makePlan(selectedMemberIDs: selectedIDs, groups: groups)
            Issue.record("应拦截会删掉所有真实副本的清理计划")
        } catch let error as CleanupPlanningError {
            #expect(error == .wouldRemoveAllCopies(groupCount: expectedUnsafeGroups))
        } catch {
            Issue.record("收到了未预期的错误：\(error)")
        }
    }
}
