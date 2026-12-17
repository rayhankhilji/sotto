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
}
