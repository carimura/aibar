import Foundation

@main
struct UsageReadersCheck {
    static func main() throws {
        let codex = Data(#"""
        {"rateLimits":{"primary":{"usedPercent":99}},
         "rateLimitsByLimitId":{"codex":{"secondary":{"usedPercent":12,"windowDurationMins":10080,"resetsAt":1800000000}}}}
        """#.utf8)
        let openAI = try codexUsage(codex)
        precondition(openAI?.primary == nil)
        precondition(openAI?.secondary?.remaining == 88)
        precondition(openAI?.secondary?.resetsAt == Date(timeIntervalSince1970: 1_800_000_000))

        let claude = Data(#"""
        {"five_hour":null, "seven_day":{"utilization":0,"resets_at":"2030-01-07T12:00:00.000Z"},
         "limits":[{"kind":"weekly_scoped","group":"weekly","percent":32,"scope":{"model":{"display_name":"Fable"}},
                    "resets_at":"2030-01-08T12:00:00Z"}]}
        """#.utf8)
        let anthropic = try claudeUsage(claude)
        precondition(anthropic.primary == nil && anthropic.secondary?.remaining == 100)
        let weeklyReset = Date(timeIntervalSince1970: 1_894_017_600)
        precondition(anthropic.secondary?.resetsAt == weeklyReset, "Expected the weekly reset with milliseconds")
        precondition(anthropic.fable?.remaining == 68)
        precondition(anthropic.fable?.resetsAt == Date(timeIntervalSince1970: 1_894_104_000))
        let formatted = weeklyReset.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        precondition(anthropic.resetFooter(for: .claude) == "Resets " + formatted)
        let missing = try claudeUsage(Data("{}".utf8))
        precondition(missing.rows.isEmpty && missing.fable == nil)

        let gemini = Data(#"""
        {"conversation_id":"","status":"SUCCESS","duration_seconds":0,"num_turns":0,
         "usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0},
         "command":{"name":"usage","data":{"groups":[
           {"name":"Gemini Models","buckets":[
             {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly",
              "remaining_fraction":0.8265,"reset_time":"2030-01-09T12:00:00Z"},
             {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h",
              "remaining_fraction":0.3371,"reset_time":"2030-01-03T12:00:00Z"}]},
           {"name":"Claude and GPT models","buckets":[
             {"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly",
              "remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},
             {"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h",
              "remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}
        """#.utf8)
        let google = try geminiUsage(gemini)
        precondition(google?.rows.map(\.0) == ["5-hour", "Weekly"])
        precondition(google?.primary?.remaining == 34)
        precondition(google?.primary?.resetsAt == Date(timeIntervalSince1970: 1_893_672_000))
        precondition(google?.secondary?.remaining == 83)
        let geminiReset = Date(timeIntervalSince1970: 1_894_190_400)
        precondition(google?.secondary?.resetsAt == geminiReset)
        let geminiFormatted = geminiReset.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        precondition(google?.resetFooter(for: .gemini) == "Resets " + geminiFormatted)

        let untouched = Data(#"""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}
        """#.utf8)
        let freshGoogle = try geminiUsage(untouched)
        precondition(freshGoogle?.secondary?.remaining == 100 && freshGoogle?.secondary?.resetsAt == nil)
        precondition(freshGoogle?.resetFooter(for: .gemini) == "Reset time unavailable")
        let errored = try geminiUsage(Data(#"{"status":"ERROR"}"#.utf8))
        precondition(errored == nil)
    }
}
