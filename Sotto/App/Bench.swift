#if DEBUG
import Foundation

/// `Sotto --bench <16k mono s16le .pcm>`: times every cloud path with the user's own key and prints
/// only timings and outputs (never the key). Used to tune latency.
enum Bench {
    static func run(pcmPath: String) async {
        guard let key = Keychain.get("groq-key"), !key.isEmpty else { print("no groq key saved"); return }
        let client = CloudClient(backend: .groq(apiKey: key))
        guard let data = FileManager.default.contents(atPath: pcmPath) else { print("no audio"); return }
        let samples: [Float] = data.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
        let audioSeconds = Double(samples.count) / 16_000
        print(String(format: "audio %.1fs, wav %d KB, flac %d KB", audioSeconds,
                     AudioEncoder.wav(samples).count / 1024, AudioEncoder.encode(samples).data.count / 1024))

        // Warm the connection like the app does.
        _ = try? await CloudClient.session.data(for: { var r = URLRequest(url: client.baseURL.appendingPathComponent("models")); client.authorize(&r); return r }())

        if let (d, _) = try? await CloudClient.session.data(for: { var r = URLRequest(url: client.baseURL.appendingPathComponent("models")); client.authorize(&r); return r }()),
           let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let list = json["data"] as? [[String: Any]] {
            print("models:", list.compactMap { $0["id"] as? String }.sorted().joined(separator: ", "))
        }
        let only = ProcessInfo.processInfo.environment["BENCH_ONLY_STT"] != nil
        for model in ["whisper-large-v3"] {
            CloudClient.speechModelOverride = model
            for i in 1...3 {
                let live = LiveTranscription(client: client, language: "en")
                live.open(prompt: nil)
                var idx = 0
                while idx < samples.count {
                    live.append(Array(samples[idx..<min(samples.count, idx + 320)]))
                    idx += 320
                    try? await Task.sleep(for: .milliseconds(20))
                }
                let t = Date()
                do {
                    let text = try await live.finish()
                    print(String(format: "%@ [%d] LIVE %.2fs after stop (%d chars)", model, i, Date().timeIntervalSince(t), text.count))
                } catch { print("\(model) [\(i)] LIVE failed: \(error)") }
            }
            let t = Date()
            _ = try? await client.transcribe(samples, language: "en", prompt: nil)
            print(String(format: "%@ one-shot FLAC %.2fs", model, Date().timeIntervalSince(t)))
        }
        CloudClient.speechModelOverride = nil
        if only { return }

        let cases: [(String, DictationContext)] = [
            ("um so hey team quick update uh we're moving the demo to thursday at three no wait four and I'll send the deck to priya tonight",
             DictationContext(appName: "Slack", bundleID: "com.tinyspeck.slackmacgap")),
            ("the sound is kinda loud and a bit annoying idk what do you think we should do",
             DictationContext(appName: "Notes", bundleID: "com.apple.notes")),
            ("okay so um the pill animation in sotto bar view dot swift is laggy can you profile it and uh move the level updates off the main thread and also make sure reduce motion still works and don't touch the onboarding",
             { var c = DictationContext(appName: "Terminal", bundleID: "com.apple.Terminal"); c.windowTitle = "✳ Claude Code"; return c }()),
            ("can you explain why my use effect runs twice in development",
             DictationContext(appName: "ChatGPT", bundleID: "com.openai.chat")),
            ("I need you to write the build docs so we need the spec as well please I don't know what you've just made that's slop make it again bro make it proper",
             DictationContext(appName: "Google Chrome", bundleID: "com.google.Chrome")),
            ("so we don't always take these just as like inspiration or you know just to let you know what could be improved i don't want you to act on any of them yet just understand them and give me a bit of a why how you might approach it",
             { var c = DictationContext(appName: "Claude", bundleID: "com.anthropic.claudefordesktop"); return c }()),
        ]
        for (raw, ctx) in cases {
            let profile = AppProfile.detect(ctx)
            let input = Prompts.PolishInput(transcript: raw, tone: .casual, context: ctx, dictionary: ["Priya", "Sotto"], profile: profile)
            for model in [CloudClient.rewriteModel] {
                let t = Date()
                do {
                    let out = try await client.complete(system: Prompts.polishSystem(input), user: Prompts.polishUser(input),
                                                        examples: Prompts.polishExamples(for: profile), model: model, maxTokens: 200,
                                                        temperature: 0.1, cancel: nil, onToken: nil)
                    print(String(format: "\n[%@ → %@] %.2fs\n%@", profile.kind.rawValue, model, Date().timeIntervalSince(t), out))
                } catch { print("polish \(model) failed: \(error)") }
            }
        }
        for instruction in ["the sound is kinda loud and a bit annoying idk what do you think we should do",
                            "write a short reply saying I can't make it thursday but friday works"] {
            print("\ncommand '\(instruction.prefix(40))…' writing request: \(Prompts.isWritingRequest(instruction))")
            if Prompts.isWritingRequest(instruction) {
                let t = Date()
                let out = (try? await client.complete(system: Prompts.commandWrite, user: Prompts.commandUser(selection: nil, instruction: instruction, context: DictationContext(appName: "Mail", bundleID: "com.apple.mail")),
                                                      model: CloudClient.smartModel, maxTokens: 300, temperature: 0.3, cancel: nil, onToken: nil)) ?? "ERR"
                print(String(format: "%.2fs → %@", Date().timeIntervalSince(t), out))
            }
        }
    }
}
#endif
