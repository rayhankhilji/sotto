import Foundation
import Testing
@testable import SottoKit

private let claudeTerminal = Situation(app: AppContext(bundleId: "com.mitchellh.ghostty", name: "Ghostty", agent: .claudeCode),
                                       cwd: "/Users/a/game", route: .compile(Target(agent: .claudeCode)))
private let notes = Situation(app: AppContext(bundleId: "com.apple.Notes", name: "Notes"), cwd: nil, route: .dictate)
private let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)

private func session() -> DictationSession { DictationSession(idPrefix: "t", now: { fixedDate }) }

/// Drives a session from idle to a compiled card for "light the hallway".
private func toReady(_ s: inout DictationSession) {
    _ = s.handle(.startHold(claudeTerminal))
    _ = s.handle(.finishSpeaking)
    _ = s.handle(.transcribed("light the hallway"))
    _ = s.handle(.compiled(requestId: "t-1", .prompt(Fixtures.prompt)))
}

@Suite struct DictationSessionTests {

    @Test func askFollowUpRecompilesWithTheChangeAndKeepsThePromptForThePager() {
        var s = session()
        toReady(&s)
        #expect(s.handle(.startFollowUp(.hold)) == [.startCapture])
        guard case .listening = s.phase else { Issue.record("not listening"); return }
        #expect(s.handle(.finishSpeaking) == [.stopCapture(transcribe: true)])
        let effects = s.handle(.transcribed("make it warmer"))
        // The card's prompt goes to History as the follow-up compiles, so the pager has it as the page before.
        guard case .record(let entry) = effects.first else { Issue.record("no record: \(effects)"); return }
        #expect(entry.utterance == "light the hallway" && !entry.inserted && entry.requestId == "t-1")
        let words = FollowUp.utterance(original: "light the hallway", followUp: "make it warmer")
        #expect(words == "light the hallway\n\nFollow-up: make it warmer")
        #expect(Array(effects.dropFirst()) == [.compile(requestId: "t-2", utterance: words, target: Target(agent: .claudeCode), mode: .compile,
                                                        answers: [:])])
    }

    @Test func thePreviewOpensTheCardAndTheResultReplacesIt() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        #expect(s.handle(.preview(requestId: "t-1", prompt: "## Goal\nLight the")) == [])
        guard case .compiling(let c) = s.phase else { Issue.record("not compiling: \(s.phase)"); return }
        #expect(c.preview == "## Goal\nLight the")
        _ = s.handle(.preview(requestId: "t-1", prompt: "## Goal\nLight the hallway"))
        guard case .compiling(let later) = s.phase else { Issue.record("not compiling"); return }
        #expect(later.preview == "## Goal\nLight the hallway")
        // Confirm waits for the result: Return on the preview inserts nothing.
        #expect(s.handle(.insert(submit: false)) == [])
        _ = s.handle(.compiled(requestId: "t-1", .prompt(Fixtures.prompt)))
        guard case .ready(let r) = s.phase else { Issue.record("no card"); return }
        #expect(r.text == Fixtures.prompt.prompt)
    }

    @Test func aStalePreviewIsIgnored() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        let compiling = s.phase
        // Another request's preview, and an empty one, change nothing.
        #expect(s.handle(.preview(requestId: "t-0", prompt: "old words")) == [])
        #expect(s.handle(.preview(requestId: "t-1", prompt: "  ")) == [])
        #expect(s.phase == compiling)
        // Once the result is in, a late preview for it changes nothing either.
        _ = s.handle(.compiled(requestId: "t-1", .prompt(Fixtures.prompt)))
        let card = s.phase
        #expect(s.handle(.preview(requestId: "t-1", prompt: "late")) == [])
        #expect(s.phase == card)
        // With review off the prompt goes straight in, so there is no card to preview into.
        var auto = session()
        auto.reviewBeforeInserting = false
        _ = auto.handle(.startHold(claudeTerminal))
        _ = auto.handle(.finishSpeaking)
        _ = auto.handle(.transcribed("light the hallway"))
        let pill = auto.phase
        #expect(auto.handle(.preview(requestId: "t-1", prompt: "## Goal")) == [])
        #expect(auto.phase == pill)
    }

    @Test func aQuestionReplacesThePreview() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        _ = s.handle(.preview(requestId: "t-1", prompt: "## Goal"))
        _ = s.handle(.compiled(requestId: "t-1", .question(Fixtures.question)))
        guard case .question = s.phase else { Issue.record("no question: \(s.phase)"); return }
    }

    @Test func cancellingAFollowUpGoesBackToTheCard() {
        var s = session()
        toReady(&s)
        let card = s.phase
        _ = s.handle(.startFollowUp(.hold))
        #expect(s.handle(.cancel) == [.stopCapture(transcribe: false)])
        #expect(s.phase == card)
        // Saying nothing also keeps the card.
        _ = s.handle(.startFollowUp(.hold))
        _ = s.handle(.finishSpeaking)
        #expect(s.handle(.transcribed("  ")) == [])
        #expect(s.phase == card)
        // A follow-up needs a card.
        var idle = session()
        #expect(idle.handle(.startFollowUp(.hold)) == [])
    }

    /// Starting a follow-up, backing out of it (Esc or silence) and then inserting the card records it once.
    @Test func aFollowUpBackedOutOfDoesNotRecordTheCardTwice() {
        var s = session()
        toReady(&s)
        var recorded: [String?] = []
        func note(_ effects: [DictationSession.Effect]) {
            for case .record(let e) in effects { recorded.append(e.requestId) }
        }
        note(s.handle(.startFollowUp(.hold)))
        note(s.handle(.cancel))
        note(s.handle(.startFollowUp(.hold)))
        note(s.handle(.finishSpeaking))
        note(s.handle(.transcribed("")))
        note(s.handle(.insert(submit: false)))
        #expect(recorded == ["t-1"])
    }

    @Test func goodAndBadAreRecordedWithTheEntry() {
        var s = session()
        toReady(&s)
        _ = s.handle(.rate(.good))
        guard case .ready(let r) = s.phase else { Issue.record("no card"); return }
        #expect(r.rating == .good)
        _ = s.handle(.rate(.bad))
        _ = s.handle(.rate(.bad)) // the same again clears it
        _ = s.handle(.rate(.good))
        let effects = s.handle(.insert(submit: false))
        let recorded = effects.compactMap { e -> HistoryEntry? in if case .record(let h) = e { return h } else { return nil } }
        #expect(recorded.first?.rating == .good)
        // Kept in History's JSON; older lines without it still load.
        let data = try? JSONEncoder().encode(recorded.first)
        let back = data.flatMap { try? JSONDecoder().decode(HistoryEntry.self, from: $0) }
        #expect(back?.rating == .good)
    }
    @Test func holdToTalkInAnAgentCompilesAndInserts() {
        var s = session()
        #expect(s.handle(.startHold(claudeTerminal)) == [.startCapture, .gatherContext(claudeTerminal)])
        _ = s.handle(.partial("light the"))
        guard case .listening(let l) = s.phase else { Issue.record("not listening"); return }
        #expect(l.partial == "light the")
        #expect(l.mode == .hold)

        #expect(s.handle(.finishSpeaking) == [.stopCapture(transcribe: true)])
        #expect(s.phase == .transcribing(answering: nil))

        #expect(s.handle(.transcribed("  light the hallway ")) ==
            [.compile(requestId: "t-1", utterance: "light the hallway", target: Target(agent: .claudeCode), mode: .compile, answers: [:])])
        _ = s.handle(.progress(requestId: "t-1", stage: .intent))
        guard case .compiling(let c) = s.phase else { Issue.record("not compiling"); return }
        #expect(c.stage == .intent)

        _ = s.handle(.compiled(requestId: "t-1", .prompt(Fixtures.prompt)))
        guard case .ready(let r) = s.phase else { Issue.record("not ready"); return }
        #expect(r.text == Fixtures.prompt.prompt)

        let effects = s.handle(.insert(submit: true))
        #expect(effects.first == .insert(text: Fixtures.prompt.prompt, submit: true))
        guard case .record(let entry) = effects[1] else { Issue.record("no history record"); return }
        #expect(entry.kind == .prompt)
        #expect(entry.utterance == "light the hallway")
        #expect(entry.target == Target(agent: .claudeCode))
        #expect(entry.submitted)
        #expect(entry.cwd == "/Users/a/game")
        #expect(entry.terms == Fixtures.prompt.terms)
        #expect(effects[2] == .scheduleDismiss(session: 1, after: DictationSession.insertedLinger))
        #expect(s.phase == .inserted(.init(text: Fixtures.prompt.prompt, submitted: true, plainCleanup: false, terms: 1)))

        _ = s.handle(.dismiss(session: 1))
        #expect(s.phase == .idle)
    }

    @Test func outsideAnAgentItDictatesLocallyWithNoDaemonCall() {
        var s = session()
        // No context gathering or warm-up on key-down: nothing here needs the daemon.
        #expect(s.handle(.startHold(notes)) == [.startCapture])
        _ = s.handle(.finishSpeaking)
        let effects = s.handle(.transcribed("um so the the meeting moved to thursday"))
        #expect(effects.first == .insert(text: "So the meeting moved to thursday", submit: false))
        guard case .record(let e) = effects[1] else { Issue.record("no record"); return }
        #expect(e.kind == .dictation)
        #expect(e.utterance == "um so the the meeting moved to thursday")
        #expect(e.text == "So the meeting moved to thursday")
        #expect(e.app == notes.app)
        #expect(effects[2] == .scheduleDismiss(session: 1, after: DictationSession.insertedLinger))
        #expect(s.phase == .inserted(.init(text: "So the meeting moved to thursday", submitted: false, plainCleanup: true)))
    }

    @Test func dictationNeverReachesTheDaemon() {
        var s = session()
        var effects = s.handle(.startHandsFree(notes))
        effects += s.handle(.partial("ship it"))
        effects += s.handle(.finishSpeaking)
        effects += s.handle(.transcribed("ship it on friday"))
        effects += s.handle(.dismiss(session: 1))
        let daemonWork = effects.filter {
            switch $0 {
            case .compile, .gatherContext, .retarget, .cancelCompile: true
            default: false
            }
        }
        #expect(daemonWork.isEmpty)
        #expect(s.phase == .idle)
    }

    @Test func emptyTranscriptExplainsItself() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        let effects = s.handle(.transcribed("   "))
        guard case .failed(let f) = s.phase else { Issue.record("expected failure"); return }
        #expect(f.error == .nothingHeard)
        #expect(f.words == nil)
        #expect(effects.first == .scheduleDismiss(session: 1, after: DictationSession.failedLinger))
        // History keeps one silent entry, which the window folds into a single "Nothing heard" row.
        guard case .record(let entry) = effects.last else { Issue.record("expected a record"); return }
        #expect(entry.kind == .silent && entry.utterance.isEmpty)
    }

    @Test func aTapIsDiscardedSilently() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        #expect(s.handle(.discardSpeaking) == [.stopCapture(transcribe: false)])
        #expect(s.phase == .idle)
    }

    @Test func compileFailureKeepsTheWords() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("make the water uh shinier"))
        let error = SottoError("Couldn't reach OpenRouter", "Try again.", actions: [.insertAsSpoken, .openSettings], primary: .tryAgain)
        // The card holding the words doesn't time out.
        #expect(s.handle(.daemonFailed(requestId: "t-1", error)) == [])
        guard case .failed(let f) = s.phase else { Issue.record("expected failure"); return }
        #expect(f.words == "make the water uh shinier")

        // "Insert what I said" cleans the words locally and inserts them; no second daemon call.
        let effects = s.handle(.recover(.insertAsSpoken))
        #expect(effects.first == .insert(text: "Make the water shinier", submit: false))
        guard case .record(let entry) = effects[1] else { Issue.record("no record"); return }
        #expect(entry.kind == .dictation)
        #expect(!effects.contains { if case .compile = $0 { true } else { false } })
    }

    @Test func tryAgainCompilesTheSameWords() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("make it glow"))
        _ = s.handle(.daemonFailed(requestId: "t-1", SottoError("Couldn't reach OpenRouter", "Check your key.")))
        #expect(s.handle(.recover(.tryAgain)) == [.compile(requestId: "t-2", utterance: "make it glow", target: Target(agent: .claudeCode), mode: .compile, answers: [:])])
        guard case .compiling = s.phase else { Issue.record("expected compiling"); return }
    }

    @Test func appActionsArePerformedAndDismiss() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("make it glow"))
        _ = s.handle(.daemonFailed(requestId: "t-1", SottoError("Bad key", "x", actions: [.openModels], primary: .openModels)))
        #expect(s.handle(.recover(.openModels)) == [.perform(.openModels, text: "make it glow")])
        #expect(s.phase == .idle)
    }

    @Test func staleResultsAreIgnored() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("first"))
        // Talking again abandons the compile in flight.
        #expect(s.handle(.startHold(claudeTerminal)) == [.cancelCompile(requestId: "t-1"), .startCapture, .gatherContext(claudeTerminal)])
        #expect(s.handle(.compiled(requestId: "t-1", .prompt(Fixtures.prompt))) == [])
        guard case .listening = s.phase else { Issue.record("should still be listening"); return }
        // A dismiss timer from the old session must not clear the new one.
        _ = s.handle(.dismiss(session: 1))
        guard case .listening = s.phase else { Issue.record("old timer cleared the new session"); return }
    }

    @Test func clarifyingQuestionAnsweredByKey() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        _ = s.handle(.compiled(requestId: "t-1", .question(Fixtures.question)))
        guard case .question(let a) = s.phase else { Issue.record("expected question"); return }
        #expect(a.question.options.count == 2)

        let effects = s.handle(.answer("Realtime, moving sun"))
        #expect(effects == [.compile(requestId: "t-2", utterance: "light the hallway", target: Target(agent: .claudeCode), mode: .compile,
                                     answers: ["q1": "Realtime, moving sun"])])
        _ = s.handle(.compiled(requestId: "t-2", .prompt(Fixtures.prompt)))
        guard case .ready = s.phase else { Issue.record("expected the card"); return }
    }

    @Test func clarifyingQuestionAnsweredBySpeech() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        _ = s.handle(.compiled(requestId: "t-1", .question(Fixtures.question)))

        // Holding the key while a question is up records an answer, without a new session or context gather.
        #expect(s.handle(.startHold(claudeTerminal)) == [.startCapture])
        #expect(s.session == 1)
        _ = s.handle(.finishSpeaking)
        let effects = s.handle(.transcribed("the second one"))
        #expect(effects == [.compile(requestId: "t-2", utterance: "light the hallway", target: Target(agent: .claudeCode), mode: .compile,
                                     answers: ["q1": "Realtime, moving sun"])])
    }

    @Test func freeFormSpokenAnswerIsSentAsSaid() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        _ = s.handle(.compiled(requestId: "t-1", .question(Fixtures.question)))
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        let effects = s.handle(.transcribed("neither, a flickering torch"))
        #expect(effects == [.compile(requestId: "t-2", utterance: "light the hallway", target: Target(agent: .claudeCode), mode: .compile,
                                     answers: ["q1": "neither, a flickering torch"])])
    }

    @Test func escapeWhileAnsweringReturnsToTheQuestion() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        _ = s.handle(.compiled(requestId: "t-1", .question(Fixtures.question)))
        _ = s.handle(.startHold(claudeTerminal))
        #expect(s.handle(.cancel) == [.stopCapture(transcribe: false)])
        guard case .question = s.phase else { Issue.record("expected the question back"); return }
    }

    @Test func retargetSwapsThePromptInPlace() {
        var s = session()
        toReady(&s)
        #expect(s.handle(.retarget(.codex)) == [.retarget(requestId: "t-1", target: Target(agent: .codex))])
        guard case .ready(let pending) = s.phase else { Issue.record("not ready"); return }
        #expect(pending.retargeting == .codex)
        #expect(s.handle(.edit) == []) // no editing mid-retarget
        var codex = Fixtures.prompt
        codex.prompt = "## Goal\nLight the hallway."
        codex.profile = "codex/markdown@1"
        _ = s.handle(.retargeted(requestId: "t-1", .prompt(codex)))
        guard case .ready(let r) = s.phase else { Issue.record("not ready"); return }
        #expect(r.target.agent == .codex)
        #expect(r.retargeting == nil)
        #expect(r.text == "## Goal\nLight the hallway.")
        // Retargeting to the current target is a no-op.
        #expect(s.handle(.retarget(.codex)) == [])
    }

    @Test func failedRetargetKeepsTheCard() {
        var s = session()
        toReady(&s)
        _ = s.handle(.retarget(.geminiCLI))
        _ = s.handle(.daemonFailed(requestId: "t-1", SottoError("x", "y")))
        guard case .ready(let r) = s.phase else { Issue.record("card lost"); return }
        #expect(r.retargeting == nil)
        #expect(r.target.agent == .claudeCode)
    }

    @Test func editedTextIsWhatGetsInserted() {
        var s = session()
        toReady(&s)
        _ = s.handle(.edit)
        // Esc in the editor leaves editing but keeps the card.
        _ = s.handle(.cancel)
        guard case .ready(let r0) = s.phase, !r0.editing else { Issue.record("expected card, not editing"); return }
        _ = s.handle(.edit)
        _ = s.handle(.commitEdit("Light the hallway, keep it warm.\n"))
        let effects = s.handle(.insert(submit: false))
        #expect(effects.first == .insert(text: "Light the hallway, keep it warm.", submit: false))
        guard case .record(let e) = effects[1] else { Issue.record("no record"); return }
        #expect(e.edited)
    }

    @Test func committingAnUnchangedEditIsNotAnEdit() {
        var s = session()
        toReady(&s)
        _ = s.handle(.edit)
        _ = s.handle(.commitEdit(Fixtures.prompt.prompt))
        guard case .ready(let r) = s.phase else { Issue.record("not ready"); return }
        #expect(r.edited == nil)
    }

    @Test func escapeCancelsFromEveryActivePhase() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        #expect(s.handle(.cancel) == [.stopCapture(transcribe: false), .scheduleDismiss(session: 1, after: DictationSession.cancelledLinger)])

        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("x"))
        #expect(s.handle(.cancel).first == .cancelCompile(requestId: "t-1"))
        #expect(s.phase == .cancelled)

        var r = session()
        toReady(&r)
        let effects = r.handle(.cancel)
        #expect(effects.last == .scheduleDismiss(session: 1, after: DictationSession.cancelledLinger))
        // A dismissed card stays in History, marked as not inserted.
        guard case .record(let entry) = effects.first else { Issue.record("expected a history record"); return }
        #expect(entry.inserted == false)
        #expect(entry.kind == .prompt)
        #expect(r.phase == .cancelled)
        #expect(r.handle(.cancel) == [])
    }

    @Test func insertionFailureOffersTheTextAgain() {
        var s = session()
        toReady(&s)
        _ = s.handle(.insert(submit: false))
        _ = s.handle(.insertFailed(.insertFailed(app: "Ghostty")))
        guard case .failed(let f) = s.phase else { Issue.record("expected failure"); return }
        #expect(f.text == Fixtures.prompt.prompt)
        #expect(s.handle(.recover(.insertAgain)).first == .insert(text: Fixtures.prompt.prompt, submit: false))
    }

    @Test func micFailureWhileListeningStopsCapture() {
        var s = session()
        _ = s.handle(.startHold(notes))
        let effects = s.handle(.failed(SottoError("No microphone", "Plug one in.")))
        #expect(effects.first == .stopCapture(transcribe: false))
        guard case .failed = s.phase else { Issue.record("expected failure"); return }
    }

    @Test func handsFreeIsRecorded() {
        var s = session()
        _ = s.handle(.startHandsFree(notes))
        guard case .listening(let l) = s.phase else { Issue.record("not listening"); return }
        #expect(l.mode == .handsFree)
    }
}

@Suite struct GestureTests {
    @Test func holdThenRelease() {
        var g = GestureRecognizer()
        #expect(g.keyDown(at: 10) == .startHold)
        #expect(g.keyDown(at: 10.1) == nil) // repeat
        #expect(g.keyUp(at: 11) == .finish)
        #expect(!g.isActive)
    }

    @Test func quickTapIsDiscarded() {
        var g = GestureRecognizer()
        #expect(g.keyDown(at: 1) == .startHold)
        #expect(g.keyUp(at: 1.1) == .discard)
    }

    @Test func doubleTapStartsHandsFreeAndNextPressFinishes() {
        var g = GestureRecognizer()
        _ = g.keyDown(at: 1)
        _ = g.keyUp(at: 1.08)
        #expect(g.keyDown(at: 1.3) == .startHandsFree)
        #expect(g.keyUp(at: 1.38) == nil)
        #expect(g.isActive)
        #expect(g.keyDown(at: 5) == .finish)
        #expect(g.keyUp(at: 5.1) == nil)
        // And it's back to normal.
        #expect(g.keyDown(at: 9) == .startHold)
    }

    @Test func slowSecondTapIsAFreshHold() {
        var g = GestureRecognizer()
        _ = g.keyDown(at: 1)
        _ = g.keyUp(at: 1.1)
        #expect(g.keyDown(at: 2) == .startHold)
    }

    @Test func doubleTapCanBeTurnedOff() {
        var g = GestureRecognizer(doubleTapEnabled: false)
        _ = g.keyDown(at: 1)
        _ = g.keyUp(at: 1.1)
        #expect(g.keyDown(at: 1.2) == .startHold)
    }

    @Test func aShortcutTypedWithTheKeyIsNotDictation() {
        var g = GestureRecognizer()
        _ = g.keyDown(at: 1)
        #expect(g.otherKey(at: 1.1) == .discard)
        #expect(g.keyUp(at: 1.3) == nil)
        // Typing well after the hold started is just typing while talking.
        _ = g.keyDown(at: 5)
        #expect(g.otherKey(at: 6) == nil)
        #expect(g.keyUp(at: 7) == .finish)
    }

    @Test func interruptedTapDoesNotArmDoubleTap() {
        var g = GestureRecognizer()
        _ = g.keyDown(at: 1)
        _ = g.otherKey(at: 1.05)
        _ = g.keyUp(at: 1.1)
        #expect(g.keyDown(at: 1.2) == .startHold)
    }

    @Test func escapeCancelsAndSwallowsTheRelease() {
        var g = GestureRecognizer()
        _ = g.keyDown(at: 1)
        #expect(g.escape() == .cancel)
        #expect(g.keyUp(at: 3) == nil)
        #expect(g.escape() == nil)
    }

    @Test func externalEndClearsHandsFree() {
        var g = GestureRecognizer()
        _ = g.keyDown(at: 1)
        _ = g.keyUp(at: 1.05)
        _ = g.keyDown(at: 1.2)
        _ = g.keyUp(at: 1.25)
        g.sessionEnded()
        #expect(g.keyDown(at: 4) == .startHold)
    }

    @Test func hotkeyFlagsUseTheRightSide() {
        // Left option (0x20 device bit) must not trigger Right ⌥.
        #expect(!Hotkey.rightOption.isDown(rawFlags: 0x0008_0000 | 0x20))
        #expect(Hotkey.rightOption.isDown(rawFlags: 0x0008_0000 | 0x40))
        #expect(Hotkey.fn.isDown(rawFlags: 0x0080_0000))
        #expect(!Hotkey.fn.isDown(rawFlags: 0x0010_0000))
        #expect(Hotkey.rightCommand.isDown(rawFlags: 0x0010_0000 | 0x10))
        // Follow-up needs ⌘ beyond the talk key: Right ⌘ alone never counts, the left ⌘ does.
        #expect(!Hotkey.rightCommand.commandHeldBeyond(rawFlags: 0x0010_0000 | 0x10))
        #expect(Hotkey.rightCommand.commandHeldBeyond(rawFlags: 0x0010_0000 | 0x10 | 0x08))
        #expect(Hotkey.fn.commandHeldBeyond(rawFlags: 0x0080_0000 | 0x0010_0000 | 0x08))
        #expect(!Hotkey.fn.commandHeldBeyond(rawFlags: 0x0080_0000))
        #expect(!Hotkey.rightOption.commandHeldBeyond(rawFlags: 0x0008_0000 | 0x40))
        #expect(!Hotkey.rightCommand.isDown(rawFlags: 0x0010_0000 | 0x08))
        #expect(Hotkey.rightControl.isDown(rawFlags: 0x0004_0000 | 0x2000))
        #expect(Set(Hotkey.allCases.map(\.keyCode)).count == Hotkey.allCases.count)
    }

    @Test func fnMatchesTheGlobeKeyCode() {
        #expect(Hotkey.fn.matches(keyCode: 63))
        #expect(Hotkey.fn.matches(keyCode: 179))
        #expect(!Hotkey.rightOption.matches(keyCode: 179))
        #expect(Hotkey.rightOption.matches(keyCode: 61))
        #expect(!Hotkey.rightOption.matches(keyCode: 58)) // left option
    }
}

@Suite struct CardKeysTests {
    private func ready() -> DictationSession.Phase {
        var s = session()
        toReady(&s)
        return s.phase
    }

    @Test func cardShortcuts() {
        let p = ready()
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0, phase: p) == .insert(submit: false))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0x0010_0000, phase: p) == .insert(submit: true))
        #expect(CardKeys.event(keyCode: 76, rawFlags: 0, phase: p) == .insert(submit: false))
        #expect(CardKeys.event(keyCode: 14, rawFlags: 0, phase: p) == .edit)
        #expect(CardKeys.event(keyCode: 53, rawFlags: 0, phase: p) == .cancel)
        #expect(CardKeys.event(keyCode: 19, rawFlags: 0x0010_0000, phase: p) == .retarget(.codex))
        #expect(CardKeys.event(keyCode: 21, rawFlags: 0x0010_0000, phase: p) == .retarget(.geminiCLI))
        #expect(CardKeys.event(keyCode: 48, rawFlags: 0, phase: p) == nil) // ⇥ is the key monitor's (agent tabs)
        // ⌥↵ inserts what was said, ⌥⌘↵ sends it.
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0x0008_0000, phase: p) == .insertSpoken(submit: false))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0x0018_0000, phase: p) == .insertSpoken(submit: true))
        // Other keys and ⌃/⌥ shortcuts pass through to the user's app.
        #expect(CardKeys.event(keyCode: 0, rawFlags: 0, phase: p) == nil)
        #expect(CardKeys.event(keyCode: 14, rawFlags: 0x0008_0000, phase: p) == nil)
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0x0004_0000, phase: p) == nil)
        #expect(CardKeys.event(keyCode: 14, rawFlags: 0x0010_0000, phase: p) == nil) // ⌘E is the app's
    }

    @Test func editorOwnsItsKeys() {
        var s = session()
        toReady(&s)
        _ = s.handle(.edit)
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0, phase: s.phase) == nil)
        #expect(CardKeys.event(keyCode: 53, rawFlags: 0, phase: s.phase) == nil)
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0x0008_0000, phase: s.phase) == nil)
    }

    @Test func optionReturnOnAnErrorInsertsTheWords() {
        let error = SottoError("Couldn't reach OpenRouter", "Try again.", actions: [.insertAsSpoken], primary: .tryAgain)
        let withWords = DictationSession.Phase.failed(.init(error: error, words: "light the hallway", text: nil))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0x0008_0000, phase: withWords) == .recover(.insertAsSpoken))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0, phase: withWords) == .recover(.tryAgain))
        let noWords = DictationSession.Phase.failed(.init(error: error, words: nil, text: nil))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0x0008_0000, phase: noWords) == nil)
    }

    @Test func questionNumberKeys() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("x"))
        _ = s.handle(.compiled(requestId: "t-1", .question(Fixtures.question)))
        #expect(CardKeys.event(keyCode: 18, rawFlags: 0, phase: s.phase) == .answer("Baked, fixed sun"))
        #expect(CardKeys.event(keyCode: 84, rawFlags: 0, phase: s.phase) == .answer("Realtime, moving sun"))
        #expect(CardKeys.event(keyCode: 20, rawFlags: 0, phase: s.phase) == nil) // only two options
        #expect(CardKeys.event(keyCode: 53, rawFlags: 0, phase: s.phase) == .cancel)
    }

    @Test func idleAndListeningCaptureNothing() {
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0, phase: .idle) == nil)
        #expect(CardKeys.event(keyCode: 53, rawFlags: 0, phase: .listening(.init(mode: .hold, partial: "", answering: nil))) == nil)
        #expect(CardKeys.event(keyCode: 53, rawFlags: 0, phase: .transcribing(answering: nil)) == .cancel)
    }

    @Test func returnRunsTheErrorsPrimaryAction() {
        let withPrimary = DictationSession.Phase.failed(.init(error: SottoError("a", "b", primary: .tryAgain), words: "w", text: nil))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0, phase: withPrimary) == .recover(.tryAgain))
        let plain = DictationSession.Phase.failed(.init(error: SottoError("a", "b"), words: nil, text: nil))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0, phase: plain) == .cancel)
        #expect(CardKeys.event(keyCode: 53, rawFlags: 0, phase: plain) == .cancel)
    }

    @Test func returnAnswersTheSelectedOption() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("x"))
        _ = s.handle(.compiled(requestId: "t-1", .question(Fixtures.question)))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0, phase: s.phase, selection: 1) == .answer("Realtime, moving sun"))
        #expect(CardKeys.event(keyCode: 36, rawFlags: 0, phase: s.phase) == nil)
    }
}

@Suite struct PillLabelTests {
    @Test func compilingReadsTheStage() {
        func label(_ stage: CompileStage?, place: String? = "pool-hall · three.js", terms: Int? = nil) -> String {
            PillLabel.compiling(stage: stage, place: place, terms: terms, target: Target(agent: .claudeCode), dictating: false)
        }
        #expect(label(nil) == "Reading pool-hall · three.js")
        #expect(label(.context, place: nil) == "Reading context")
        #expect(label(.lexicon) == "Finding terms")
        #expect(label(.intent) == "Working out what you mean")
        #expect(label(.render) == "Writing for Claude Code")
        #expect(label(.fidelity) == "Checking your words")
        #expect(label(.fidelity, terms: 0) == "Checking your words")
        #expect(label(.fidelity, terms: 1) == "Checking your words · 1 term")
        #expect(label(.fidelity, terms: 4) == "Checking your words · 4 terms")
        #expect(PillLabel.compiling(stage: .render, place: nil, terms: nil, target: Target(agent: .codex), dictating: true) == "Cleaning up")
    }

    @Test func theLexiconDetailCarriesTheCount() {
        #expect(PillLabel.terms(fromDetail: "4 terms found") == 4)
        #expect(PillLabel.terms(fromDetail: "several") == nil)
        #expect(PillLabel.terms(fromDetail: nil) == nil)
    }

    @Test func listeningAndInsertedLabels() {
        #expect(PillLabel.listening(repo: "pool-hall", agent: .codex) == "pool-hall")
        #expect(PillLabel.listening(repo: nil, agent: .claudeCode) == "Claude Code")
        #expect(PillLabel.listening(repo: nil, agent: nil) == nil)
        #expect(PillLabel.inserted(terms: 0) == "Inserted")
        #expect(PillLabel.inserted(terms: 1) == "Inserted · 1 term")
        #expect(PillLabel.inserted(terms: 2) == "Inserted · 2 terms")
    }
}

@Suite struct InsertPathTests {
    @Test func optionReturnInsertsTheCleanedWordsWithoutCompiling() {
        var s = session()
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("um light the hallway"))
        _ = s.handle(.compiled(requestId: "t-1", .prompt(Fixtures.prompt)))
        let effects = s.handle(.insertSpoken(submit: false))
        #expect(effects.first == .insert(text: "Light the hallway", submit: false))
        guard case .record(let entry) = effects[1] else { Issue.record("no record"); return }
        #expect(entry.kind == .dictation)
        #expect(entry.utterance == "um light the hallway")
        #expect(entry.text == "Light the hallway")
        #expect(!effects.contains { if case .compile = $0 { true } else { false } })
        #expect(s.phase == .inserted(.init(text: "Light the hallway", submitted: false, plainCleanup: true)))
    }

    @Test func optionReturnIsIgnoredWhileEditingOrWithoutASheet() {
        var s = session()
        #expect(s.handle(.insertSpoken(submit: false)).isEmpty)
        toReady(&s)
        _ = s.handle(.edit)
        #expect(s.handle(.insertSpoken(submit: false)).isEmpty)
    }

    @Test func thePagerInsertsAnEarlierPromptWithoutRecordingItAgain() {
        var s = session()
        toReady(&s)
        let effects = s.handle(.insertRecent(text: "Earlier prompt", terms: 2, submit: true))
        #expect(effects.first == .insert(text: "Earlier prompt", submit: true))
        #expect(!effects.contains { if case .record = $0 { true } else { false } })
        #expect(s.phase == .inserted(.init(text: "Earlier prompt", submitted: true, plainCleanup: false, terms: 2)))
    }

    @Test func recompileRunsTheSameWordsForTheAgentOnScreen() {
        var s = session()
        toReady(&s)
        guard case .ready(let r) = s.phase else { Issue.record("expected ready"); return }
        _ = s.handle(.retarget(.codex))
        _ = s.handle(.retargeted(requestId: r.requestId, .prompt(Fixtures.prompt)))
        let effects = s.handle(.recompile)
        guard case .compile(_, let utterance, let target, let mode, _) = effects.first else { Issue.record("no compile"); return }
        #expect(utterance == r.utterance && target.agent == .codex && mode == .compile)
        _ = s.handle(.edit)
        #expect(s.handle(.recompile).isEmpty)
    }

    @Test func reviewOffPastesTheCompiledPromptStraightAway() {
        var s = session()
        s.reviewBeforeInserting = false
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        let effects = s.handle(.compiled(requestId: "t-1", .prompt(Fixtures.prompt)))
        #expect(effects.first == .insert(text: Fixtures.prompt.prompt, submit: false))
        guard case .record(let entry) = effects[1] else { Issue.record("no record"); return }
        #expect(entry.kind == .prompt && entry.inserted && !entry.submitted)
        #expect(effects.last == .scheduleDismiss(session: 1, after: DictationSession.autoInsertedLinger))
        #expect(s.phase == .inserted(.init(text: Fixtures.prompt.prompt, submitted: false, plainCleanup: false,
                                           terms: Fixtures.prompt.terms.count)))
    }

    @Test func reviewOffStillAsksTheQuestion() {
        var s = session()
        s.reviewBeforeInserting = false
        _ = s.handle(.startHold(claudeTerminal))
        _ = s.handle(.finishSpeaking)
        _ = s.handle(.transcribed("light the hallway"))
        #expect(s.handle(.compiled(requestId: "t-1", .question(Fixtures.question))).isEmpty)
        guard case .question = s.phase else { Issue.record("no question"); return }
        _ = s.handle(.answer("Baked"))
        let effects = s.handle(.compiled(requestId: "t-2", .prompt(Fixtures.prompt)))
        #expect(effects.first == .insert(text: Fixtures.prompt.prompt, submit: false))
    }

    @Test func reviewedInsertCountsTheTerms() {
        var s = session()
        toReady(&s)
        _ = s.handle(.insert(submit: false))
        guard case .inserted(let i) = s.phase else { Issue.record("not inserted"); return }
        #expect(i.terms == Fixtures.prompt.terms.count)
    }

    @Test func keyDownWarmsTheCompileTargetOnly() {
        #expect(claudeTerminal.warmTarget == Target(agent: .claudeCode))
        #expect(notes.warmTarget == nil)
    }
}
