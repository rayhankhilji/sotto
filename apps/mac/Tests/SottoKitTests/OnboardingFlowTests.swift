import Foundation
import Testing
@testable import SottoKit

@Suite struct OnboardingFlowTests {
    @Test func sixStepsWithParakeetSevenWithApplesEngine() {
        let parakeet = OnboardingFlow(needsSpeech: false)
        #expect(parakeet.steps == [.welcome, .microphone, .accessibility, .model, .tryIt, .done])
        let apple = OnboardingFlow(needsSpeech: true)
        #expect(apple.steps == [.welcome, .microphone, .speech, .accessibility, .model, .tryIt, .done])
    }

    @Test func progressLabelCountsOnlyShownSteps() {
        let flow = OnboardingFlow(needsSpeech: false)
        #expect(flow.progressLabel(.microphone) == "2 of 6 · Microphone")
        #expect(flow.progressLabel(.accessibility) == "3 of 6 · Typing")
        #expect(flow.progressLabel(.done) == "6 of 6 · Done")
        #expect(OnboardingFlow(needsSpeech: true).progressLabel(.accessibility) == "4 of 7 · Typing")
        let full: Double = flow.progress(.done)
        #expect(full == 1)
    }

    @Test func nextAndBackSkipHiddenSpeech() {
        let flow = OnboardingFlow(needsSpeech: false)
        #expect(flow.next(after: .microphone) == .accessibility)
        #expect(flow.previous(before: .accessibility) == .microphone)
        #expect(flow.next(after: .done) == .done)
        #expect(flow.previous(before: .welcome) == .welcome)
        // A hidden step counts as the one before it, so moving on from it still goes forward.
        #expect(flow.next(after: .speech) == .accessibility)
        #expect(flow.isForward(from: .model, to: .tryIt))
        #expect(!flow.isForward(from: .model, to: .accessibility))
    }

    @Test func keyPrefixNamesTheProvider() {
        #expect(APIKeyPrefix.provider(for: "sk-ant-api03-abc") == .anthropic)
        #expect(APIKeyPrefix.provider(for: "sk-or-v1-abc") == .openrouter)
        #expect(APIKeyPrefix.provider(for: "sk-proj-abc") == .openai)
        #expect(APIKeyPrefix.provider(for: " gsk_abc\n") == .groq)
        #expect(APIKeyPrefix.provider(for: "AIzaSyAbc") == .gemini)
        #expect(APIKeyPrefix.provider(for: "hello") == nil)
        #expect(APIKeyPrefix.provider(for: "") == nil)
    }

    @Test func modelSizesFromIds() {
        #expect(LocalModelPick.billions("qwen3-coder:30b") == 30)
        #expect(LocalModelPick.billions("llama3.2:3b") == 3)
        #expect(LocalModelPick.billions("qwen2.5-coder-7b-instruct") == 7)
        #expect(LocalModelPick.billions("mixtral-8x7b") == 56)
        #expect(LocalModelPick.billions("gemma3:1.5b") == 1.5)
        #expect(LocalModelPick.billions("mistral") == nil)
        #expect(LocalModelPick.billions("bge-m3:latest") == nil)
    }

    @Test func picksTheLargestCodingModel() {
        #expect(LocalModelPick.best(["llama3.3:70b", "qwen3-coder:30b", "qwen2.5-coder:7b"]) == "qwen3-coder:30b")
        #expect(LocalModelPick.best(["llama3.2:3b", "llama3.1:8b"]) == "llama3.1:8b")
        #expect(LocalModelPick.best(["mistral", "phi"]) == "mistral")
        #expect(LocalModelPick.best([]) == nil)
    }

    @Test func resumesTheSavedStepAfterARelaunch() {
        let apple = OnboardingFlow(needsSpeech: true)
        let parakeet = OnboardingFlow(needsSpeech: false)
        #expect(apple.resume("accessibility") == .accessibility)
        #expect(apple.resume("speech") == .speech)
        // Speech isn't shown with Parakeet, so a saved Speech step starts over.
        #expect(parakeet.resume("speech") == .welcome)
        #expect(parakeet.resume(nil) == .welcome)
        #expect(parakeet.resume("gone") == .welcome)
    }

    @Test func aRevokedPermissionReopensOnItsStepNotWelcome() {
        let apple = OnboardingFlow(needsSpeech: true)
        let parakeet = OnboardingFlow(needsSpeech: false)
        #expect(apple.reopen(missing: [.accessibility]) == .accessibility)
        #expect(apple.reopen(missing: [.accessibility, .microphone]) == .microphone)
        #expect(apple.reopen(missing: [.speech, .accessibility]) == .speech)
        // Speech isn't a step with Parakeet: its missing permission doesn't count.
        #expect(parakeet.reopen(missing: [.speech, .accessibility]) == .accessibility)
        #expect(parakeet.reopen(missing: [.speech]) == .done)
        #expect(apple.reopen(missing: []) == .done)
    }

    @Test func resumeStepSurvivesSettingsRoundTrip() throws {
        var settings = AppSettings()
        settings.onboardingResumeStep = OnboardingStep.accessibility.rawValue
        let data = try JSONEncoder().encode(settings)
        let back = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(back.onboardingResumeStep == "accessibility")
        // Settings written before the field existed load with none.
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"onboardingComplete":false}"#.utf8))
        #expect(old.onboardingResumeStep == nil)
    }

    @Test func mainWindowWaitsForOnboarding() {
        #expect(WindowRoute.forShowMain(onboardingComplete: false, onboardingVisible: false) == .onboarding)
        #expect(WindowRoute.forShowMain(onboardingComplete: false, onboardingVisible: true) == .onboarding)
        #expect(WindowRoute.forShowMain(onboardingComplete: true, onboardingVisible: true) == .onboarding)
        #expect(WindowRoute.forShowMain(onboardingComplete: true, onboardingVisible: false) == .main)
    }

    @Test func relaunchWaitsForThisProcessToExit() {
        let args = Relaunch.arguments(bundlePath: "/Applications/Sotto.app", pid: 4242)
        #expect(args == ["-c", Relaunch.script, "/Applications/Sotto.app", "4242"])
        #expect(Relaunch.script.contains(#"kill -0 "$1""#))
        #expect(!Relaunch.script.contains("sleep 0.5"))
        let open = Relaunch.script.range(of: "/usr/bin/open")?.lowerBound
        let wait = Relaunch.script.range(of: "kill -0")?.lowerBound
        #expect(open != nil && wait != nil && wait! < open!)
    }
}
