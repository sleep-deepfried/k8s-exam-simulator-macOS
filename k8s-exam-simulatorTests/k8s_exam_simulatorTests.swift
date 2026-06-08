//
//  k8s_exam_simulatorTests.swift
//  k8s-exam-simulatorTests
//

import Testing
import Virtualization
@testable import k8s_exam_simulator

/// App module uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`; tests must run on the main actor to touch CKAD loaders and models.
@MainActor
struct k8s_exam_simulatorTests {

    @Test func labError_descriptionsAreNonEmpty() {
        let cases: [LabError] = [
            .virtualizationUnsupported,
            .missingFile(URL(fileURLWithPath: "/tmp/nope")),
            .labScenariosDirectoryMissing(URL(fileURLWithPath: "/tmp")),
            .configurationValidationFailed("x"),
            .virtualMachineOperationFailed("y"),
        ]
        for error in cases {
            #expect(error.errorDescription?.isEmpty == false)
        }
    }

    @Test func ckadPracticeExamJSON_decodeMinimalFixture() throws {
        let json = """
        {
          "schemaVersion": 1,
          "paper": { "id": "test", "title": "Test" },
          "questions": [
            {
              "order": 1,
              "id": "00000000-0000-4000-8000-000000000001",
              "title": "Sample",
              "domain": "applicationDeployment",
              "primaryNamespace": "ckad",
              "stem": "Create a Deployment",
              "hint": "Use kubectl",
              "verificationScript": "kubectl get deploy -n ckad",
              "docsURL": null,
              "solutionBlocks": [
                { "type": "text", "value": "Step one" },
                { "type": "code", "language": "bash", "value": "kubectl apply -f x.yaml" }
              ]
            }
          ]
        }
        """
        let qs = try CKADExamJSONLoader.decodePaper(from: Data(json.utf8))
        #expect(qs.count == 1)
        #expect(qs[0].title == "Sample")
        #expect(qs[0].namespace == "ckad")
        #expect(qs[0].referenceSolution?.contains("kubectl apply") == true)
    }

    @Test func ckadPracticeExamJSON_bundleLoads21Items() throws {
        let qs = try CKADExamJSONLoader.loadPracticeExamThrowing()
        #expect(qs.count == 21)
        #expect(qs.first?.title == "Deployment with replicas")
        #expect((qs.first?.gradingChecks?.isEmpty == false) == true)
    }

    @Test func ckadExamJSON_decodeGradingChecks() throws {
        let json = """
        {
          "schemaVersion": 1,
          "paper": { "defaultTimeLimitSeconds": 3600 },
          "questions": [
            {
              "order": 1,
              "id": "00000000-0000-4000-8000-000000000099",
              "title": "T",
              "domain": "applicationDeployment",
              "primaryNamespace": "ckad",
              "stem": "Stem",
              "hint": "h",
              "verificationScript": "kubectl get ns",
              "docsURL": null,
              "checks": [
                { "kind": "scriptExit", "command": "kubectl get ns ckad", "expectExitCode": 0, "timeoutSeconds": 12 }
              ],
              "solutionBlocks": []
            }
          ]
        }
        """
        let qs = try CKADExamJSONLoader.decodePaper(from: Data(json.utf8))
        #expect(qs.count == 1)
        #expect(qs[0].gradingChecks?.count == 1)
        #expect(qs[0].gradingChecks?.first?.command == "kubectl get ns ckad")
    }

    @Test
    func ckadExamSession_autoGradeAggregates() {
        let session = CKADExamSession()
        let qid = UUID()
        let c1 = UUID()
        let c2 = UUID()
        let outcome = CKADAutoGradeOutcome(
            checkResults: [
                CKADGradingCheckResult(
                    checkId: c1,
                    command: "true",
                    passed: true,
                    observedExitCode: 0,
                    message: "ok"
                ),
                CKADGradingCheckResult(
                    checkId: c2,
                    command: "false",
                    passed: false,
                    observedExitCode: 1,
                    message: "no"
                ),
            ],
            finishedAt: Date()
        )
        session.recordAutoGrade(questionId: qid, outcome: outcome)
        #expect(session.autoChecksPassedAggregate == 1)
        #expect(session.autoChecksTotalAggregate == 2)
        #expect(session.autoGradedQuestionCount == 1)
    }

    @Test func ckadExamJSON_examDurationSetB() {
        #expect(CKADExamJSONLoader.examDurationSeconds(for: .practiceSetA) == 7200)
        let d = CKADExamJSONLoader.examDurationSeconds(for: .practiceSetB)
        #expect(d == 7200)
    }

    @Test func ckadPracticeExam2JSON_bundleLoads20Items() throws {
        let qs = try CKADExamJSONLoader.loadExamQuestionsThrowing(for: .practiceSet2)
        #expect(qs.count == 20)
        #expect(CKADExamJSONLoader.bundleResourceBaseName(for: .practiceSet2) == "ckad-practice-exam-2")
        #expect(CKADExamJSONLoader.examDurationSeconds(for: .practiceSet2) == 7200)
        #expect(CKADQuestionBank.questionCount(for: .practiceSet2) == 20)
    }

    @Test func ckadExamJSON_urlsForJSONPapers() {
        #expect(CKADExamJSONLoader.examJSONURL(for: .practiceSetA) == nil)
        #expect(CKADExamJSONLoader.examJSONURL(for: .practiceSetB) != nil)
        #expect(CKADExamJSONLoader.examJSONURL(for: .practiceSet2) != nil)
    }

    @Test func ckadExamSession_attemptHasEndedTracksFinishAndReset() {
        let session = CKADExamSession()
        #expect(session.attemptHasEnded == false)
        session.startExam(paper: .practiceSetA)
        #expect(session.attemptHasEnded == false)
        session.finishExam()
        #expect(session.attemptHasEnded == true)
        session.reviewExam()
        #expect(session.attemptHasEnded == true)
        session.resetExam()
        #expect(session.attemptHasEnded == false)
    }

    @Test func ckadExamSession_questionCountWithChecks_setB() throws {
        let session = CKADExamSession()
        session.startExam(paper: .practiceSetB)
        #expect(session.questionCountWithGradingChecks >= 1)
        #expect(session.autoCheckPassRatePercent == nil)
    }

    @Test func ckadExamSession_autoCheckPassRatePercent_computed() {
        let session = CKADExamSession()
        let qid = UUID()
        let outcome = CKADAutoGradeOutcome(
            checkResults: [
                CKADGradingCheckResult(checkId: UUID(), command: "true", passed: true, observedExitCode: 0, message: "ok"),
                CKADGradingCheckResult(checkId: UUID(), command: "false", passed: false, observedExitCode: 1, message: "no"),
            ],
            finishedAt: Date()
        )
        session.recordAutoGrade(questionId: qid, outcome: outcome)
        #expect(session.autoCheckPassRatePercent == 50)
    }

    // MARK: - New VM/cluster layer

    @Test func imageManifest_currentIsGzipAsset() {
        let manifest = ImageManifest.current
        #expect(manifest.version == "v1")
        #expect(manifest.downloadURL.lastPathComponent.hasSuffix(".raw.gz"))
    }

    @Test func vmResources_defaultPathsUnderApplicationSupport() {
        let r = VMResources.default()
        #expect(r.diskImageURL.lastPathComponent == VMResources.writableDiskFileName)
        #expect(r.efiVariableStoreURL.lastPathComponent == VMResources.efiVariableStoreFileName)
    }

    @Test func guestCommandResult_holdsValues() {
        let result = GuestCommandResult(exitCode: 0, stdout: "ok", stderr: "", timedOut: false)
        #expect(result.exitCode == 0)
        #expect(result.stdout == "ok")
        #expect(result.timedOut == false)
    }

    /// The Swift vsock port must match guest-agent/agent.py (VSOCK_PORT = 5252).
    @Test func vmConfiguration_agentVsockPortMatchesGuestAgent() {
        #expect(VMConfiguration.agentVsockPort == 5252)
    }
}
