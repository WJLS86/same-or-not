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

    @Test("受保护位置中的项目无法进入清理计划")
    func protectedLocationCannotBeTrashed() {
        let protectedRoot = URL(fileURLWithPath: "/tmp/cleanup-plan/protected")
        let protectedFile = protectedRoot.appendingPathComponent("same.dat")
        let normalFile = URL(fileURLWithPath: "/tmp/cleanup-plan/normal/same.dat")
        let group = CleanupPreservationGroup(id: "protected", members: [
            CleanupMember(id: "protected-file", targetURL: protectedFile),
            CleanupMember(id: "normal-file", targetURL: normalFile)
        ])

        do {
            _ = try CleanupPlanner.makePlan(
                selectedMemberIDs: ["protected-file"],
                groups: [group],
                protectedURLs: [protectedRoot]
            )
            Issue.record("受保护项目不应进入清理计划")
        } catch let error as CleanupPlanningError {
            #expect(error == .containsProtectedItems(count: 1))
        } catch {
            Issue.record("收到了未预期的错误：\(error)")
        }
    }

    @Test("自动选择会排除受保护位置并选择普通副本")
    func automaticSelectionExcludesProtectedTargets() throws {
        let protectedRoot = URL(fileURLWithPath: "/tmp/cleanup-plan/protected")
        let protectedFile = protectedRoot.appendingPathComponent("same.dat")
        let normalFile = URL(fileURLWithPath: "/tmp/cleanup-plan/normal/same.dat")
        let group = CleanupPreservationGroup(id: "protected", members: [
            CleanupMember(id: "protected-file", targetURL: protectedFile),
            CleanupMember(id: "normal-file", targetURL: normalFile)
        ])

        let selection = CleanupPlanner.makeSafeSelection(
            preferredSelectedMemberIDs: ["protected-file", "normal-file"],
            groups: [group],
            protectedURLs: [protectedRoot]
        )
        let plan = try CleanupPlanner.makePlan(
            selectedMemberIDs: selection,
            groups: [group],
            protectedURLs: [protectedRoot]
        )

        #expect(selection == ["normal-file"])
        #expect(plan.targets == [normalFile.standardizedFileURL])
    }

    @Test("选择受保护位置的父目录也会被拦截")
    func parentOfProtectedLocationCannotBeTrashed() {
        let parent = URL(fileURLWithPath: "/tmp/cleanup-plan/library")
        let protectedRoot = parent.appendingPathComponent("important")
        let backup = URL(fileURLWithPath: "/tmp/cleanup-plan/backup")
        let group = CleanupPreservationGroup(id: "folder", members: [
            CleanupMember(id: "parent", targetURL: parent),
            CleanupMember(id: "backup", targetURL: backup)
        ])

        do {
            _ = try CleanupPlanner.makePlan(
                selectedMemberIDs: ["parent"],
                groups: [group],
                protectedURLs: [protectedRoot]
            )
            Issue.record("包含保护位置的父目录不应进入清理计划")
        } catch let error as CleanupPlanningError {
            #expect(error == .containsProtectedItems(count: 1))
        } catch {
            Issue.record("收到了未预期的错误：\(error)")
        }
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
