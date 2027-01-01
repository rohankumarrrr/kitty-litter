import ShadesCore

enum SettingsPanel {
    static func summary(_ notifications: ChannelNotifications, phone: Bool) -> String {
        if notifications.muted { return CatWords.muted }
        guard phone, notifications.phone != notifications.mac else { return CatWords.notifyLevel(notifications.mac) }
        return "Mac: \(CatWords.notifyLevel(notifications.mac)) · Phone: \(CatWords.notifyLevel(notifications.phone))"
    }

    nonisolated static func model(_ text: String, fallback: ModelChoice) -> ModelChoice {
        let parts = text.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return fallback }
        return ModelChoice(provider: parts[0], model: parts[1], effort: parts[2])
    }
}
