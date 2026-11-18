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
        precondition(anthropic.fable?.remaining == 68 && anthropic.fable?.resetsAt != nil)
        precondition(anthropic.resetFooter(for: .claude) == "Resets " + anthropic.secondary!.resetTime!)
        let missing = try claudeUsage(Data("{}".utf8))
        precondition(missing.rows.isEmpty && missing.fable == nil)
    }
}
