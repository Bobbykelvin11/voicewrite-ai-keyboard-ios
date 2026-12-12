import Foundation

/// Free, offline smart replies grouped by mood.
public enum SmartReplies {
    public static let categories: [(name: String, emoji: String, replies: [String])] = [
        ("Romantic", "❤️", [
            "I can't stop thinking about you ❤️",
            "You make every day better just by being in it.",
            "Missing you more than words can say.",
            "Good morning, my love. I hope your day is as beautiful as you are ☀️",
            "Good night, my love. Sweet dreams, I'll see you in mine 🌙",
            "I love you, today and always ❤️",
            "Being with you feels like home."
        ]),
        ("Flirty", "😏", [
            "Are you always this cute, or is today special? 😏",
            "You're trouble… the good kind 😉",
            "I was going to play it cool, but I really want to see you 😌",
            "Stop being so attractive, it's distracting 😅",
            "So when are you taking me out? 😉",
            "You just made me smile at my phone like a fool 🙈"
        ]),
        ("Sweet Check-in", "🤗", [
            "Hey, just checking in. How are you doing today? 🤗",
            "Did you eat? Please take care of yourself.",
            "Thinking of you. I hope today is kind to you.",
            "Drink some water and rest a little, okay? 💛",
            "How was your day? Tell me everything.",
            "Let me know when you get home safe."
        ]),
        ("Friendly / Casual", "😊", [
            "Sounds good to me! 👍",
            "Haha, that's hilarious 😂",
            "No worries at all!",
            "I'm on my way!",
            "Let's link up soon.",
            "Thanks a lot, I really appreciate it 🙏",
            "All good here. How about you?"
        ]),
        ("Apology", "🙏", [
            "I'm really sorry. That wasn't fair to you.",
            "I apologize for the late reply. I just saw this.",
            "I'm sorry I upset you. Can we talk about it?",
            "My bad, I'll make it right.",
            "Sorry I missed your call. I'll call you back shortly."
        ]),
        ("Professional / Quick", "💼", [
            "Thank you for your message. I'll get back to you shortly.",
            "Noted, thank you.",
            "Please find the details below.",
            "Could we schedule a quick call to discuss this?",
            "I'll take care of it and update you today.",
            "Thanks for the update. That works for me.",
            "Apologies for the delay. I'm on it now."
        ])
    ]

    /// Context-aware replies to a message (copied text or the text in the field).
    public static func contextual(to message: String) -> [String] {
        WritingEngine.shared.replies(to: message)
    }
}
