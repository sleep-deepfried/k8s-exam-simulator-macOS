# CKAD auto-grading roadmap

Ordered work to move from “learner marks complete” to **system-verified** answers, building on the existing serial `bash -lc` MVP (`CKADSerialGradingRunner`, JSON `checks[]`, `CKADExamSession.questionAutoGrades`).

## 1. Authoring (highest impact)

- Add **`checks`** to every question that should be machine-scored in `Resources/Exams/ckad-practice-exam.json` (and Set 2 / Swift bank as needed).
- Each check: `scriptExit`, `command`, `expectExitCode`, `timeoutSeconds`; commands must succeed on a **solved** cluster and fail on an empty/wrong one.
- Prefer **idempotent** `kubectl get` / `kubectl describe` patterns; avoid flaky timing (use reasonable `timeoutSeconds`).

## 2. Orchestration (partially done)

- **Per question:** “Run auto-checks” in `CKADQuestionDetailView` (while VM runs).
- **Batch:** “Run all auto-checks” on **Exam Complete** (`CKADResultsView`) runs checks for all questions that define `gradingChecks`, in deck order.
- **Optional next:** optional “Run checks before finishing exam” confirmation; or auto-start batch when `finishExam()` if VM is running (needs UX + timeout budget).

## 3. Scoring & UX

- **Today:** domain-weighted **practice score** from marked-complete + separate **% checks passed** once checks run.
- **Decide product rule:** e.g. show only auto % when `autoChecksTotalAggregate > 0`, or blend; update results copy accordingly.
- Surface **per-question** pass/fail in review (dots or icons keyed off `questionAutoGrades`).

## 4. Reliability

- Serial console is **fragile** (prompts, concurrent typing). Mitigations: disable serial input while grading, longer timeouts, one runner at a time (already `isSerialGradingBusy`).
- **Upgrade path:** SSH or small in-guest agent + golden image changes for stable stdout/exit codes (see `CLAUDE.md` / `scripts/build-golden-disk.sh`).

## 5. Quality

- Unit tests: JSON decode of `checks[]`, aggregation, batch runner ordering (mock `LabManager` if added).
- Manual QA: VM running → Run all auto-checks on results → confirm aggregates and guest console.
