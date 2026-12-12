import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Models

public enum IssueKind: String, CaseIterable {
    case spelling = "Spelling", grammar = "Grammar", punctuation = "Punctuation"
    case clarity = "Clarity", conciseness = "Conciseness", cleanEnglish = "Clean English"
}

public struct WritingIssue: Identifiable, Equatable {
    public var id = UUID()
    public var range: NSRange
    public var original: String
    public var replacement: String?
    public var message: String
    public var kind: IssueKind
}

public enum Tone: String, CaseIterable, Identifiable {
    case formal = "Formal", friendly = "Friendly", direct = "Direct", confident = "Confident", casual = "Casual", neutral = "Neutral"
    public var id: String { rawValue }
    public var emoji: String {
        switch self {
        case .formal: return "🎩"; case .friendly: return "😊"; case .direct: return "🎯"
        case .confident: return "💪"; case .casual: return "😎"; case .neutral: return "😐"
        }
    }
}

public struct ToneResult {
    public var tone: Tone
    public var scores: [Tone: Double]
    public var hedges: Int
    public var summary: String
}

public enum RewriteStyle: String, CaseIterable, Identifiable {
    case improve = "Improve", fixGrammar = "Fix Grammar", cleanEnglish = "Clean English", smoother = "Make Smoother"
    case professional = "Professional", friendly = "Friendly", casual = "Casual", concise = "Shorter", expand = "More Detailed"
    case confident = "Confident", romantic = "Romantic", flirty = "Flirty", sweet = "Sweet & Caring"
    case funny = "Funny", apologetic = "Apologetic", reply = "Reply Draft"
    public var id: String { rawValue }
    /// Tones offered in the Tones drawer.
    public static let tones: [RewriteStyle] = [.romantic, .flirty, .sweet, .friendly, .casual, .funny, .apologetic, .confident, .professional, .cleanEnglish]
    /// Sub-options in the Improve drawer.
    public static let improveOptions: [RewriteStyle] = [.improve, .fixGrammar, .smoother, .concise, .expand, .professional, .romantic, .cleanEnglish]
    public var icon: String {
        switch self {
        case .improve: return "wand.and.stars"; case .fixGrammar: return "checkmark.seal"
        case .cleanEnglish: return "globe.europe.africa"; case .smoother: return "water.waves"
        case .professional: return "briefcase"; case .friendly: return "face.smiling"; case .casual: return "cup.and.saucer"
        case .concise: return "scissors"; case .expand: return "text.append"; case .confident: return "bolt"
        case .romantic: return "heart"; case .flirty: return "eyes"; case .sweet: return "hands.sparkles"
        case .funny: return "theatermasks"; case .apologetic: return "hand.raised"; case .reply: return "arrowshape.turn.up.left"
        }
    }
    public var instruction: String {
        switch self {
        case .improve: return "Polish this text: fix grammar and spelling, turn any Nigerian Pidgin or Nigerian English into clean proper English, and improve clarity and flow. Keep the meaning and tone."
        case .fixGrammar: return "Fix all spelling, grammar and punctuation mistakes. Keep the meaning, wording and tone otherwise unchanged."
        case .cleanEnglish: return "The text may be Nigerian Pidgin or Nigerian English dictation with filler words. Rewrite it as clean, natural, proper standard English with correct grammar. Keep the meaning and every fact."
        case .smoother: return "Rewrite so it reads smoothly and naturally, with good flow between sentences. Keep the meaning."
        case .professional: return "Rewrite in a polished, professional and formal tone suitable for work email."
        case .friendly: return "Rewrite in a warm, friendly tone."
        case .casual: return "Rewrite in a relaxed, casual texting tone."
        case .concise: return "Rewrite to be shorter and more concise. Remove filler and redundancy, keep all key facts."
        case .expand: return "Expand the text with a bit more helpful detail and context, in clear proper English."
        case .confident: return "Rewrite to sound confident and direct. Remove hedging words like maybe, just, I think."
        case .romantic: return "Rewrite as a loving, romantic message to a partner. Keep it natural and sincere."
        case .flirty: return "Rewrite in a playful, flirty, charming tone. Keep it tasteful."
        case .sweet: return "Rewrite in a sweet, caring, affectionate tone that shows you care about the person."
        case .funny: return "Rewrite with light humour and wit while keeping the message."
        case .apologetic: return "Rewrite as a sincere, warm apology."
        case .reply: return "Write a short, natural reply to this message, in clean proper English. Output only the reply."
        }
    }
}

public struct DictationOptions {
    public var pidginToEnglish = true
    public var removeFillers = true
    public var autoPunctuation = true
    public var autoGrammar = true
    public var spokenPunctuation = true
    public var numberedLists = true
    public var selfCorrections = true
    public var style: DictationStyle = .polished
    public var vocabulary: [String] = []
    public var snippets: [Snippet] = []
    public init() {}

    public static func fromStore(_ s: SharedStore = .shared) -> DictationOptions {
        var o = DictationOptions()
        o.pidginToEnglish = s.pidginToEnglish; o.removeFillers = s.removeFillers
        o.autoPunctuation = s.autoPunctuation; o.autoGrammar = s.autoGrammar
        o.spokenPunctuation = s.spokenPunctuation; o.numberedLists = s.numberedLists
        o.selfCorrections = s.selfCorrections; o.style = s.dictationStyle
        o.vocabulary = s.vocabulary; o.snippets = s.snippets
        return o
    }
}

public struct WritingStats {
    public var words = 0, sentences = 0, characters = 0, uniqueWords = 0
    public var readingEase = 0.0
    public var readingSeconds = 0, speakingSeconds = 0
    public var gradeLabel: String {
        switch readingEase {
        case 80...: return "Very easy"; case 65..<80: return "Easy"; case 50..<65: return "Fairly clear"
        case 30..<50: return "Difficult"; default: return words == 0 ? "—" : "Very difficult"
        }
    }
}

// MARK: - Regex helpers

enum RX {
    private static var cache = [String: NSRegularExpression]()
    private static let lock = NSLock()

    static func re(_ p: String, ci: Bool = true) -> NSRegularExpression {
        let key = (ci ? "i:" : "c:") + p
        lock.lock(); defer { lock.unlock() }
        if let r = cache[key] { return r }
        let r = (try? NSRegularExpression(pattern: p, options: ci ? [.caseInsensitive] : []))
            ?? (try! NSRegularExpression(pattern: "(?!x)x"))
        cache[key] = r
        return r
    }

    /// Replace each match with the closure's result (groups[0] is the whole match). nil keeps the match.
    static func sub(_ s: String, _ p: String, ci: Bool = true, preserveCase: Bool = true, _ f: ([String]) -> String?) -> String {
        let ns = s as NSString
        let ms = re(p, ci: ci).matches(in: s, range: NSRange(location: 0, length: ns.length))
        if ms.isEmpty { return s }
        let out = NSMutableString(string: s)
        for m in ms.reversed() {
            var groups: [String] = []
            for i in 0..<m.numberOfRanges {
                let r = m.range(at: i)
                groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            guard var rep = f(groups) else { continue }
            if preserveCase { rep = matchCase(groups[0], rep) }
            out.replaceCharacters(in: m.range, with: rep)
        }
        return out as String
    }

    static func sub(_ s: String, _ p: String, _ template: String, ci: Bool = true) -> String {
        let r = re(p, ci: ci)
        return r.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }

    static func has(_ s: String, _ p: String, ci: Bool = true) -> Bool {
        re(p, ci: ci).firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    static func count(_ s: String, _ p: String, ci: Bool = true) -> Int {
        re(p, ci: ci).numberOfMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }

    static func matchCase(_ original: String, _ rep: String) -> String {
        guard let o = original.first(where: { $0.isLetter }), let rf = rep.first else { return rep }
        if o.isUppercase && rf.isLowercase { return rf.uppercased() + rep.dropFirst() }
        return rep
    }

    static func word(_ phrase: String) -> String {
        "(?<![\\w'’])" + NSRegularExpression.escapedPattern(for: phrase) + "(?![\\w'’])"
    }
}

// MARK: - Grammar rules

struct GrammarRule {
    let pattern: String
    let kind: IssueKind
    let message: String
    let fix: ([String]) -> String?
}

// MARK: - Engine

public final class WritingEngine {
    public static let shared = WritingEngine()
    public init() {}

    // MARK: Nigerian Pidgin -> clean English

    /// Multi-word phrases first (longest first), then single words.
    static let pidginPhrases: [(String, String)] = {
        let list: [(String, String)] = [
            ("wetin dey happen", "what is happening"), ("wetin dey sup", "what is up"),
            ("wetin you dey do", "what are you doing"), ("wetin you wan", "what do you want"),
            ("wetin you want", "what do you want"), ("i don reach house", "I have gotten home"), ("i don reach", "I have arrived"),
            ("reach house", "get home"), ("reach office", "get to the office"), ("for there", "there"), ("for here", "here"),
            ("dey there", "is there"), ("i dey there", "I am there"), ("we don dey", "we have been"), ("wetin happen", "what happened"),
            ("wetin be dis", "what is this"), ("wetin be that", "what is that"), ("wetin be", "what is"),
            ("where you dey", "where are you"), ("how you dey", "how are you"), ("how body", "how are you"),
            ("how far na", "how are you"), ("how far", "how are you"), ("how market", "how is business"),
            ("i dey kampe", "I am fine"), ("i dey alright", "I am fine"), ("body dey inside cloth", "I am fine"),
            ("i dey house", "I am at home"), ("i dey office", "I am at the office"), ("i dey road", "I am on my way"),
            ("i dey come", "I am coming"), ("i dey go", "I am going"), ("i dey hear you", "I understand you"),
            ("e don do", "that is enough"), ("e no easy", "it is not easy"), ("e go better", "it will get better"),
            ("e be like", "it seems"), ("e remain small", "almost there"), ("no wahala", "no problem"),
            ("no shaking", "no worries"), ("no vex", "sorry"), ("abeg no vex", "please do not be upset"),
            ("i no know", "I don't know"), ("i no sabi", "I don't know"), ("i no understand", "I don't understand"),
            ("i no fit", "I can't"), ("you no fit", "you can't"), ("we no fit", "we can't"), ("e no fit", "it can't"),
            ("i no get", "I don't have"), ("i no wan", "I don't want to"), ("no be lie", "it is true"),
            ("no be so", "that is not true"), ("no be me", "it is not me"), ("no be", "it is not"),
            ("na so", "that is right"), ("na wa", "wow"), ("na lie", "that is not true"), ("na true", "that is true"),
            ("na im", "that is it"), ("na him", "that is it"), ("na today", "it is not today"),
            ("make we", "let's"), ("make i", "let me"), ("make you", "you should"), ("make una", "you all should"),
            ("i wan", "I want to"), ("you wan", "you want to"), ("we wan", "we want to"),
            ("you fit", "you can"), ("i fit", "I can"), ("we fit", "we can"), ("e fit", "it can"),
            ("sharp sharp", "quickly"), ("quick quick", "quickly"), ("small small", "gradually"),
            ("pikin dem", "children"), ("dem say", "they said"), ("una well done", "well done, everyone"),
            ("next tomorrow", "the day after tomorrow"), ("yesterday night", "last night"),
            ("flash me", "give me a missed call"), ("borrow me", "lend me"),
            ("on the light", "turn on the light"), ("off the light", "turn off the light"),
            ("long time no see", "it has been a long time"), ("i dey fine", "I am fine"),
            ("how una dey", "how are you all"), ("wetin", "what"), ("abeg", "please"), ("biko", "please"),
            ("wahala", "trouble"), ("yawa", "trouble"), ("gbege", "trouble"), ("palava", "trouble"),
            ("sabi", "know"), ("comot", "leave"), ("chop", "eat"), ("pikin", "child"), ("oga", "boss"),
            ("una", "you all"), ("dis", "this"), ("dat", "that"), ("shebi", "isn't it"), ("shey", "is it that"),
            ("kpele", "sorry"), ("japa", "relocate abroad"), ("vex", "upset"), ("belle", "stomach"),
            ("waka", "walk"), ("tey", "for a long time"), ("kolo", "crazy"), ("haba", "come on"),
            ("oya", "come on"), ("gist", "chat"), ("severally", "several times"), ("opportuned", "fortunate"),
            ("ontop", "on top"), ("inbetween", "in between"), ("dey", "is"), ("wan", "want to"), ("wey", "that"),
            ("sef", "even"), ("plenty", "a lot of")
        ]
        return list.sorted { $0.0.count > $1.0.count }
    }()

    static let gerunds: [String: String] = [
        "come": "coming", "go": "going", "do": "doing", "work": "working", "talk": "talking", "eat": "eating",
        "chop": "eating", "sleep": "sleeping", "wait": "waiting", "look": "looking", "see": "seeing", "call": "calling",
        "play": "playing", "read": "reading", "try": "trying", "make": "making", "drive": "driving", "cook": "cooking",
        "run": "running", "write": "writing", "watch": "watching", "think": "thinking", "fall": "falling",
        "laugh": "laughing", "cry": "crying", "pray": "praying", "travel": "travelling", "waka": "walking",
        "walk": "walking", "reach": "arriving", "leave": "leaving", "comot": "leaving", "hear": "hearing",
        "use": "using", "buy": "buying", "sell": "selling", "send": "sending", "learn": "learning",
        "beg": "begging", "fight": "fighting", "dance": "dancing", "sing": "singing", "shout": "shouting",
        "rest": "resting", "follow": "following", "enjoy": "enjoying", "drink": "drinking", "pack": "packing",
        "check": "checking", "type": "typing", "vex": "upset", "craze": "acting crazy", "lie": "lying",
        "fine": "fine", "kampe": "fine", "okay": "okay", "ok": "okay", "tire": "tired", "happy": "happy",
        "busy": "busy", "here": "here", "there": "there", "house": "at home", "office": "at the office",
        "school": "at school", "inside": "inside", "outside": "outside", "road": "on the way", "alright": "fine",
        "sick": "sick", "hungry": "hungry", "miss": "missing", "love": "loving", "feel": "feeling", "plan": "planning",
        "reason": "thinking about", "hope": "hoping", "smile": "smiling", "dream": "dreaming", "chat": "chatting", "text": "texting",
        "move": "moving", "dress": "dressing up", "bath": "bathing", "baff": "bathing", "rush": "rushing", "jog": "jogging", "shop": "shopping",
        "study": "studying", "teach": "teaching", "fix": "fixing", "wash": "washing", "clean": "cleaning", "hustle": "hustling",
        "grind": "grinding", "manage": "managing", "struggle": "struggling", "suffer": "suffering", "enter": "entering", "ready": "ready", "around": "around", "for": "for"
    ]

    static let participles: [String: String] = [
        "reach": "arrived", "finish": "finished", "go": "gone", "come": "come", "chop": "eaten", "eat": "eaten",
        "see": "seen", "do": "done", "buy": "bought", "send": "sent", "tell": "told", "call": "called",
        "pay": "paid", "collect": "collected", "sleep": "slept", "wake": "woken up", "travel": "travelled",
        "enter": "entered", "comot": "left", "leave": "left", "forget": "forgotten", "hear": "heard",
        "try": "tried", "start": "started", "give": "given", "take": "taken", "carry": "carried",
        "talk": "talked", "tire": "become tired", "spoil": "broken down", "fall": "fallen", "get": "gotten",
        "find": "found", "make": "made", "write": "written", "begin": "begun", "japa": "relocated abroad",
        "receive": "received", "land": "landed", "settle": "settled", "rain": "rained", "change": "changed"
    ]

    static let futureVerbs: Set<String> = ["call", "come", "see", "do", "talk", "tell", "send", "buy", "pay", "reach",
        "give", "bring", "try", "check", "be", "finish", "start", "wait", "help", "meet", "carry", "show", "text",
        "sleep", "chop", "eat", "drop", "enter", "run", "win", "better", "work", "fix", "sort", "explain", "pick", "follow"]

    static let pidginVerbMap: [String: String] = ["chop": "eat", "comot": "leave", "waka": "walk", "sabi": "know", "japa": "relocate", "better": "get better"]

    private static func subject(_ s: String) -> (String, String, String) {
        // (subject, be, have)
        switch s.lowercased() {
        case "i": return ("I", "am", "have")
        case "he": return ("he", "is", "has")
        case "she": return ("she", "is", "has")
        case "e", "it": return ("it", "is", "has")
        case "dem", "they": return ("they", "are", "have")
        case "una": return ("you all", "are", "have")
        case "we": return ("we", "are", "have")
        default: return ("you", "are", "have")
        }
    }

    private static let subj = "(i|you|we|they|he|she|e|it|dem|una)"

    /// Converts Nigerian Pidgin and common Nigerian English expressions into clean standard English.
    public func pidginToEnglish(_ input: String) -> String {
        var s = input
        // Fixed multi-word expressions that need exact wording first.
        for (p, e) in WritingEngine.pidginPhrases where p.contains(" ") {
            s = RX.sub(s, RX.word(p)) { _ in e }
        }
        // "I go call you" -> "I will call you"
        s = RX.sub(s, "\\b" + WritingEngine.subj + "\\s+go\\s+([a-z]+)\\b") { g in
            let v = g[2].lowercased()
            guard WritingEngine.futureVerbs.contains(v) else { return nil }
            let (sb, _, _) = WritingEngine.subject(g[1])
            return sb + " will " + (WritingEngine.pidginVerbMap[v] ?? v)
        }
        // "I don reach" -> "I have arrived"
        s = RX.sub(s, "\\b" + WritingEngine.subj + "\\s+don\\s+([a-z]+)\\b") { g in
            let v = g[2].lowercased()
            let (sb, _, have) = WritingEngine.subject(g[1])
            let part = WritingEngine.participles[v] ?? (v.hasSuffix("e") ? v + "d" : v + "ed")
            return sb + " " + have + " " + part
        }
        // "she dey cook" -> "she is cooking", "I dey fine" -> "I am fine"
        s = RX.sub(s, "\\b" + WritingEngine.subj + "\\s+(?:dey|de)\\s+([a-z]+)\\b") { g in
            let v = g[2].lowercased()
            let (sb, be, _) = WritingEngine.subject(g[1])
            if let ger = WritingEngine.gerunds[v] { return sb + " " + be + " " + ger }
            return sb + " " + be + " " + v
        }
        // "e no work" -> "it doesn't work"
        s = RX.sub(s, "\\b" + WritingEngine.subj + "\\s+no\\s+(dey|be|get|like|want|wan|know|sabi|understand|work|come|go|call|reach|see|hear|send|pay|eat|chop|need|care|mind|agree|believe|remember|fit)\\b") { g in
            let v = g[2].lowercased()
            let (sb, be, _) = WritingEngine.subject(g[1])
            switch v {
            case "dey", "be": return sb + " " + be + " not"
            case "fit": return sb + " can't"
            case "get": return sb + (sb == "he" || sb == "she" || sb == "it" ? " doesn't have" : " don't have")
            case "wan": return sb + (sb == "he" || sb == "she" || sb == "it" ? " doesn't want to" : " don't want to")
            default:
                let aux = (sb == "he" || sb == "she" || sb == "it") ? " doesn't " : " don't "
                return sb + aux + (WritingEngine.pidginVerbMap[v] ?? v)
            }
        }
        // "this one na my car" -> "this one is my car"; sentence-initial "na" -> "it is"
        s = RX.sub(s, "(^|[.!?]\\s+)na\\s+") { g in g[1] + "It is " }
        s = RX.sub(s, "\\b([a-z]+)\\s+na\\s+", preserveCase: false) { g in g[1] + " is " }
        // Pidgin object pronoun "am": "try am" -> "try it", "call am" -> "call him"
        s = RX.sub(s, "\\b(try|do|call|tell|see|carry|bring|give|take|send|buy|fix|leave|use|hold|find|put|show|ask|chop|eat|get|pay|collect|keep|help|beg|meet|text)\\s+am\\b") { g in
            let v = g[1].lowercased()
            return g[1] + (["call", "tell", "ask", "show", "give", "help", "beg", "meet", "text", "pay"].contains(v) ? " him" : " it")
        }
        s = RX.sub(s, "\\b(know|tell me|ask|see|understand|wonder|remember)\\s+what do you want", "$1 what you want")
        // Remaining single words.
        for (p, e) in WritingEngine.pidginPhrases where !p.contains(" ") {
            s = RX.sub(s, RX.word(p)) { _ in e }
        }
        // Pidgin tag particles at clause ends: "abi", "sha", "jare", "o", "oh", "ehn", "na" (tag)
        s = RX.sub(s, "[,\\s]+(abi|sha|jare|o|ehn|ehen|shey|na|kwanu)(?=\\s*([.!?,]|$))") { _ in "" }
        s = RX.sub(s, "(^|[.!?]\\s+)(chai|omo|ehn|ehen|kai|wow o)[,!\\s]+") { g in g[1] }
        return tidy(s)
    }

    // MARK: Dictation cleanup

    static let fillerPatterns = [
        "\\b(u+m+|u+h+m*|e+r+m+|e+r+|h+m+|m+h*m+|a+h+|e+h+)\\b[,.]?",
        "(^|[,.!?]\\s*|\\s)(like|you know|i mean|basically|so yeah|kind of like|you see),\\s*",
        "\\b(you know what i mean|you get what i'?m saying)\\b[,.]?"
    ]

    public func removeFillers(_ input: String) -> String {
        var s = input
        s = RX.sub(s, WritingEngine.fillerPatterns[0], "")
        s = RX.sub(s, WritingEngine.fillerPatterns[1]) { g in g[1] }
        s = RX.sub(s, WritingEngine.fillerPatterns[2], "")
        // Stutters and repeated words: "I I I want" -> "I want", "the the" -> "the"
        s = RX.sub(s, "\\b(\\w+)(?:[\\s,]+\\1\\b)+", "$1")
        // Pidgin fillers
        s = RX.sub(s, "[,\\s]+(abi|sha|jare|sef|ehn|ehen|o)(?=\\s*([.!?,]|$))", "")
        return tidy(s)
    }

    static let weekday = "(monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tomorrow|tonight)"
    static let month = "(january|february|march|april|may|june|july|august|september|october|november|december)"

    /// Hex-style "words you corrected": "Friday at 3pm, actually 4pm" -> "Friday at 4pm".
    public func applySelfCorrections(_ input: String) -> String {
        var s = input
        // "... scratch that" removes the clause that came before it.
        s = RX.sub(s, "(^|[.!?\\n]\\s*)[^.!?\\n]*?[,\\s]*\\b(scratch that|delete that|forget that|cancel that|strike that)\\b[.,!]?\\s*") { g in g[1] }
        let markers = "(?:actually|sorry|no wait|wait no|i mean|no no|or rather|rather|make that|make it|correction|i meant)"
        for _ in 0..<3 {
            s = RX.sub(s, "\\b([\\w:']+)\\s*,?\\s+" + markers + "\\s*,?\\s+([\\w:']+)") { g in
                let a = g[1].lowercased(), b = g[2].lowercased()
                func shape(_ x: String) -> Int {
                    if x.rangeOfCharacter(from: .decimalDigits) != nil { return 1 }
                    if RX.has(x, "^" + WritingEngine.weekday + "$") { return 2 }
                    if RX.has(x, "^" + WritingEngine.month + "$") { return 3 }
                    if ["one","two","three","four","five","six","seven","eight","nine","ten","eleven","twelve"].contains(x) { return 1 }
                    return 0
                }
                let sa = shape(a)
                guard sa != 0, sa == shape(b) else { return nil }
                return g[2]
            }
        }
        return tidy(s)
    }

    static let spoken: [(String, String)] = [
        ("new paragraph", "\n\n"), ("new line", "\n"), ("next line", "\n"),
        ("question mark", "?"), ("exclamation mark", "!"), ("exclamation point", "!"),
        ("full stop", "."), ("period", "."), ("comma", ","), ("semicolon", ";"), ("colon", ":"),
        ("open bracket", " ("), ("close bracket", ")"), ("open quote", " \""), ("close quote", "\""),
        ("smiley face", " :)"), ("dash", " —"), ("ellipsis", "…")
    ]

    public func applySpokenPunctuation(_ input: String) -> String {
        var s = input
        for (w, p) in WritingEngine.spoken {
            s = RX.sub(s, "[ \\t]*" + RX.word(w) + "[ \\t]*(?=(\\S|$))", preserveCase: false) { _ in p == "\n" || p == "\n\n" ? p : p + " " }
        }
        return s
    }

    /// "first buy milk second call mum" -> numbered list.
    public func formatNumberedList(_ input: String) -> String {
        let marker = "\\b(first(?:ly)?|second(?:ly)?|third(?:ly)?|fourth(?:ly)?|fifth(?:ly)?|sixth|seventh|eighth|ninth|tenth|lastly|finally)\\b[,:.]?\\s*"
        guard RX.has(input, "\\bfirst(ly)?\\b"), RX.has(input, "\\bsecond(ly)?\\b") else { return input }
        let ns = input as NSString
        let ms = RX.re(marker).matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard ms.count >= 2 else { return input }
        let intro = ns.substring(to: ms[0].range.location).trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [String] = []
        for (i, m) in ms.enumerated() {
            let start = m.range.location + m.range.length
            let end = i + 1 < ms.count ? ms[i + 1].range.location : ns.length
            var item = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
            item = item.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;.")))
            item = RX.sub(item, "\\s+(and|then)$", "")
            if !item.isEmpty { items.append(capitalizeFirst(item)) }
        }
        guard items.count >= 2 else { return input }
        var out = intro.isEmpty ? "" : (intro.hasSuffix(":") ? intro : intro.trimmingCharacters(in: CharacterSet(charactersIn: ",.")) + ":") + "\n"
        for (i, it) in items.enumerated() { out += "\(i + 1). \(it)\n" }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func applyVocabulary(_ input: String, _ vocab: [String]) -> String {
        var s = input
        for term in vocab where !term.isEmpty {
            s = RX.sub(s, RX.word(term), preserveCase: false) { _ in term }
            // "Bobby Media" spoken as two words -> "BobbyMedia"
            let spaced = RX.sub(term, "([a-z])([A-Z])", "$1 $2", ci: false)
            if spaced != term { s = RX.sub(s, RX.word(spaced), preserveCase: false) { _ in term } }
        }
        return s
    }

    public func expandSnippets(_ input: String, _ snippets: [Snippet]) -> String {
        var s = input
        for sn in snippets where !sn.trigger.isEmpty {
            s = RX.sub(s, RX.word(sn.trigger), preserveCase: false) { _ in sn.expansion }
        }
        return s
    }

    /// Full voice pipeline: raw speech -> clean, proper English.
    public func processDictation(_ raw: String, _ o: DictationOptions) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return s }
        if o.spokenPunctuation { s = applySpokenPunctuation(s) }
        if o.style == .verbatim {
            s = applyVocabulary(s, o.vocabulary)
            return o.autoPunctuation ? punctuate(s) : tidy(s)
        }
        if o.selfCorrections { s = applySelfCorrections(s) }
        if o.removeFillers { s = removeFillers(s) }
        if o.pidginToEnglish { s = pidginToEnglish(s) }
        s = applyVocabulary(s, o.vocabulary)
        s = expandSnippets(s, o.snippets)
        if o.autoGrammar { s = fixGrammar(s, vocabulary: o.vocabulary, spelling: false) }
        if o.numberedLists { s = formatNumberedList(s) }
        switch o.style {
        case .polished:
            if o.autoPunctuation { s = punctuate(s) }
        case .casual:
            s = punctuate(s)
            if !s.contains("\n"), s.hasSuffix("."), sentences(s).count == 1 { s.removeLast() }
            s = contract(s)
        case .notes:
            s = punctuate(s)
            s = RX.sub(s, "\\b(i think( that)?|so,|well,|just|really|basically|honestly)\\s+", "")
            let parts = sentences(s)
            if parts.count > 1 && !s.contains("\n") {
                s = parts.map { "• " + capitalizeFirst($0.trimmingCharacters(in: CharacterSet(charactersIn: ". "))) }.joined(separator: "\n")
            } else { s = capitalizeFirst(s) }
        case .verbatim: break
        }
        return s
    }

    // MARK: Formatting

    public func tidy(_ input: String) -> String {
        var s = input
        s = RX.sub(s, "[ \\t]{2,}", " ")
        s = RX.sub(s, "[ \\t]+([,.!?;:…)])", "$1")
        s = RX.sub(s, "([,;:])(?=[A-Za-z])", "$1 ")
        s = RX.sub(s, "([.!?])(?=[A-Z][a-z])", "$1 ", ci: false)
        s = RX.sub(s, ",\\s*([.!?])", "$1")
        s = RX.sub(s, "([.!?])\\s*[.,]+(?!\\.)", "$1")
        s = RX.sub(s, ",{2,}", ",")
        s = RX.sub(s, "^[\\s,.;]+", "")
        s = RX.sub(s, "[ \\t]*\\n[ \\t]*", "\n")
        s = RX.sub(s, "\\bi\\b(?!\\.)", "I", ci: false)
        s = RX.sub(s, "\\bi'(m|ve|ll|d)\\b", "I'$1", ci: false)
        return s.trimmingCharacters(in: .whitespaces)
    }

    public func capitalizeFirst(_ s: String) -> String {
        guard let i = s.firstIndex(where: { $0.isLetter }) else { return s }
        return s.replacingCharacters(in: i...i, with: String(s[i]).uppercased())
    }

    /// Capitalizes sentence starts and ends the text with punctuation.
    public func punctuate(_ input: String) -> String {
        var s = tidy(input)
        if s.isEmpty { return s }
        s = RX.sub(s, "^(hey|hi|hello|dear \\w+|good morning|good afternoon|good evening)\\s+(?=[a-z])", "$1, ")
        s = capitalizeFirst(s)
        s = RX.sub(s, "([.!?]\\s+|\\n\\s*)([a-z])", preserveCase: false) { g in g[1] + g[2].uppercased() }
        s = RX.sub(s, "\\b(how are you|how are you doing|how are you all|what is happening|where are you|what are you doing|what do you want|is it that you)\\.", "$1?")
        s = RX.sub(s, "^(please)\\s+(I|we|you|let)\\b", "$1, $2")
        let lines = s.components(separatedBy: "\n").map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let last = t.last, !t.isEmpty else { return t }
            if ".!?:;…)\"".contains(last) || t.hasPrefix("•") || RX.has(t, "^\\d+\\.\\s") { return t }
            let isQ = RX.has(t, "^(who|what|when|where|why|how|is|are|do|does|did|can|could|would|will|should|shall|have|has|may|isn't|aren't|don't)\\b")
            return t + (isQ ? "?" : ".")
        }
        return lines.joined(separator: "\n")
    }

    public func sentences(_ s: String) -> [String] {
        let ns = s as NSString
        return RX.re("[^.!?\\n]+[.!?]*").matches(in: s, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    func contract(_ s: String) -> String {
        var t = s
        let pairs = [("do not", "don't"), ("does not", "doesn't"), ("did not", "didn't"), ("is not", "isn't"),
                     ("are not", "aren't"), ("can not", "can't"), ("cannot", "can't"), ("will not", "won't"),
                     ("I am", "I'm"), ("it is", "it's"), ("that is", "that's"), ("you are", "you're"),
                     ("we are", "we're"), ("they are", "they're"), ("I have", "I've"), ("I will", "I'll"),
                     ("let us", "let's"), ("would not", "wouldn't"), ("should not", "shouldn't"), ("have not", "haven't")]
        for (a, b) in pairs { t = RX.sub(t, RX.word(a)) { _ in b } }
        return t
    }

    func expandContractions(_ s: String) -> String {
        var t = s
        let pairs = [("don't", "do not"), ("doesn't", "does not"), ("didn't", "did not"), ("isn't", "is not"),
                     ("aren't", "are not"), ("can't", "cannot"), ("won't", "will not"), ("I'm", "I am"),
                     ("it's", "it is"), ("that's", "that is"), ("you're", "you are"), ("we're", "we are"),
                     ("they're", "they are"), ("I've", "I have"), ("I'll", "I will"), ("let's", "let us"),
                     ("wouldn't", "would not"), ("shouldn't", "should not"), ("haven't", "have not"),
                     ("gonna", "going to"), ("wanna", "want to"), ("gotta", "have to"), ("kinda", "kind of"), ("y'all", "you all")]
        for (a, b) in pairs { t = RX.sub(t, RX.word(a)) { _ in b } }
        return t
    }

    // MARK: Grammar checking

    static let rules: [GrammarRule] = {
        var r: [GrammarRule] = []
        func add(_ p: String, _ k: IssueKind, _ m: String, _ f: @escaping ([String]) -> String?) { r.append(GrammarRule(pattern: p, kind: k, message: m, fix: f)) }
        func tpl(_ p: String, _ k: IssueKind, _ m: String, _ t: String) {
            add(p, k, m) { g in
                var out = t
                for i in stride(from: g.count - 1, through: 1, by: -1) { out = out.replacingOccurrences(of: "$\(i)", with: g[i]) }
                return out
            }
        }
        add("\\b(\\w+)\\s+\\1\\b", .grammar, "Repeated word") { g in
            ["had", "that", "is", "bye", "very", "so", "no", "ha", "la"].contains(g[1].lowercased()) ? nil : g[1]
        }
        add("\\b(a)\\s+([aeiou]\\w*)", .grammar, "Use “an” before a vowel sound") { g in
            let w = g[2].lowercased()
            if ["uni", "use", "usu", "eur", "one", "once", "ukr", "ute", "uti", "uri"].contains(where: { w.hasPrefix($0) }) { return nil }
            return (g[1] == "A" ? "An " : "an ") + g[2]
        }
        add("\\b(an)\\s+([bcdfgjklmnpqrstvwxyz]\\w*)", .grammar, "Use “a” before a consonant sound") { g in
            let w = g[2]
            if w == w.uppercased() || w.lowercased().hasPrefix("hour") || w.lowercased().hasPrefix("honest") || w.lowercased().hasPrefix("honor") || w.lowercased().hasPrefix("heir") { return nil }
            return (g[1] == "An" ? "A " : "a ") + w
        }
        tpl("\\byour\\s+(welcome|going|doing|being|not|right|wrong|so|very|too|gonna|coming|the best|a)\\b", .grammar, "Did you mean “you’re” (you are)?", "you're $1")
        tpl("\\byou're\\s+(own|name|car|house|phone|mum|mom|dad|friend|family|account|number|email|order)\\b", .grammar, "Did you mean “your” (belonging to you)?", "your $1")
        tpl("\\bits\\s+(a|an|been|going|not|time|okay|ok|fine|true|important|raining|so|very|too|getting|my|your|our|the)\\b", .grammar, "Did you mean “it’s” (it is)?", "it's $1")
        tpl("\\bit's\\s+own\\b", .grammar, "Use “its” for possession", "its own")
        tpl("\\b(?:their|they're)\\s+(is|are|was|were|will be|has been)\\b", .grammar, "Did you mean “there”?", "there $1")
        tpl("\\b(?:there|they're)\\s+(own|car|house|friends|family|names?|phones?|parents|kids|children|money|work|team)\\b", .grammar, "Did you mean “their” (belonging to them)?", "their $1")
        tpl("\\b(?:their|there)\\s+(going|coming|doing|not|always|never|here|ready|late|right)\\b", .grammar, "Did you mean “they’re” (they are)?", "they're $1")
        tpl("\\b(more|less|better|worse|rather|bigger|smaller|faster|slower|greater|higher|lower|older|younger|other|easier|harder)\\s+then\\b", .grammar, "Use “than” for comparisons", "$1 than")
        tpl("\\b(could|would|should|must|might)\\s+of\\b", .grammar, "Use “have” after modal verbs", "$1 have")
        tpl("\\b(he|she|it)\\s+(?:don't|dont)\\b", .grammar, "Subject–verb agreement", "$1 doesn't")
        tpl("\\b(you|we|they)\\s+was\\b", .grammar, "Subject–verb agreement", "$1 were")
        tpl("\\b(he|she)\\s+have\\b", .grammar, "Subject–verb agreement", "$1 has")
        tpl("\\b(he|she|it)\\s+are\\b", .grammar, "Subject–verb agreement", "$1 is")
        tpl("\\b(you|we|they)\\s+is\\b", .grammar, "Subject–verb agreement", "$1 are")
        tpl("\\bI\\s+(is|are)\\b", .grammar, "Subject–verb agreement", "I am")
        tpl("\\bthere\\s+is\\s+(many|several|two|three|four|five|some people|lots|a lot of people)\\b", .grammar, "Use “there are” with plurals", "there are $1")
        tpl("\\bmore\\s+(better|easier|faster|bigger|cheaper|worse)\\b", .grammar, "Double comparative", "$1")
        tpl("\\b(alot)\\b", .grammar, "“a lot” is two words", "a lot")
        tpl("\\birregardless\\b", .grammar, "Use “regardless”", "regardless")
        tpl("\\bshould(?:n't)? of\\b", .grammar, "Use “should have”", "should have")
        tpl("\\b(?:could|can) care less\\b", .clarity, "The idiom is “couldn’t care less”", "couldn't care less")
        tpl("\\bfor all intensive purposes\\b", .clarity, "The phrase is “for all intents and purposes”", "for all intents and purposes")
        tpl("\\bloose (my|your|the|his|her|our|their)\\b", .grammar, "Did you mean “lose”?", "lose $1")
        tpl("\\bwho's (car|phone|house|bag|book|turn|idea)\\b", .grammar, "Did you mean “whose”?", "whose $1")
        tpl("\\b(affect)\\s+(on)\\b", .grammar, "Use the noun “effect”", "effect on")
        tpl("\\bdefinately\\b", .spelling, "Spelling", "definitely")
        tpl("\\brecieve\\b", .spelling, "Spelling", "receive")
        tpl("\\bseperate\\b", .spelling, "Spelling", "separate")
        tpl("\\boccured\\b", .spelling, "Spelling", "occurred")
        tpl("\\buntill\\b", .spelling, "Spelling", "until")
        tpl("\\bbeleive\\b", .spelling, "Spelling", "believe")
        tpl("\\btommorow|tomorow|tommorrow\\b", .spelling, "Spelling", "tomorrow")
        tpl("\\bwierd\\b", .spelling, "Spelling", "weird")
        tpl("\\bthier\\b", .spelling, "Spelling", "their")
        tpl("\\bteh\\b", .spelling, "Spelling", "the")
        tpl("\\bim\\b", .grammar, "Missing apostrophe", "I'm")
        tpl("\\b(dont|cant|wont|didnt|doesnt|isnt|wasnt|couldnt|shouldnt|wouldnt|havent|arent)\\b", .punctuation, "Missing apostrophe", "$1")
        // conciseness / clarity (Grammarly-style)
        let concise: [(String, String)] = [
            ("in order to", "to"), ("due to the fact that", "because"), ("at this point in time", "now"),
            ("at the present time", "now"), ("in the event that", "if"), ("for the purpose of", "to"),
            ("has the ability to", "can"), ("have the ability to", "can"), ("is able to", "can"),
            ("make a decision", "decide"), ("each and every", "every"), ("very unique", "unique"),
            ("absolutely essential", "essential"), ("past history", "history"), ("end result", "result"),
            ("free gift", "gift"), ("close proximity", "proximity"), ("basic fundamentals", "fundamentals"),
            ("very important", "crucial"), ("very good", "excellent"), ("very bad", "terrible"),
            ("very big", "huge"), ("very small", "tiny"), ("very happy", "delighted"), ("very tired", "exhausted"),
            ("very hungry", "starving"), ("very fast", "rapid"), ("very hard", "difficult"),
            ("a large number of", "many"), ("in spite of the fact that", "although"), ("with regard to", "about"),
            ("in regards to", "about"), ("at all times", "always"), ("on a daily basis", "daily"),
            ("first and foremost", "first"), ("revert back", "reply"), ("repeat again", "repeat"),
            ("whether or not", "whether"), ("the reason why is because", "because"), ("plan ahead", "plan"),
            ("join together", "join"), ("still remains", "remains"), ("I am writing to", "I'm"),
            ("please do the needful", "please take care of this"), ("kindly revert", "please reply")
        ]
        for (a, b) in concise {
            add(RX.word(a), .conciseness, "Wordy: “\(a)” → “\(b)”") { _ in b }
        }
        add("\\b(was|were|is|are|been|being)\\s+(\\w+ed)\\s+by\\b", .clarity, "Passive voice — consider an active sentence") { _ in nil }
        add("[ ]{2,}", .punctuation, "Extra space") { _ in " " }
        add("[ ]+([,.!?;:])", .punctuation, "Remove space before punctuation") { g in g[1] }
        add("([,;!?])(?=[A-Za-z])", .punctuation, "Add a space after punctuation") { g in g[1] + " " }
        add("!{2,}|\\?{2,}", .punctuation, "Repeated punctuation") { g in String(g[0].prefix(1)) }
        return r
    }()

    /// Real-time spelling, grammar, clarity and Clean-English check.
    public func check(_ text: String, vocabulary: [String] = [], includePidgin: Bool = true, spelling: Bool = true) -> [WritingIssue] {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var issues: [WritingIssue] = []
        for rule in WritingEngine.rules {
            for m in RX.re(rule.pattern).matches(in: text, range: full) {
                var groups: [String] = []
                for i in 0..<m.numberOfRanges {
                    let r = m.range(at: i)
                    groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
                }
                let rep = rule.fix(groups).map { RX.matchCase(groups[0], $0) }
                // Apostrophe rule needs the actual insertion
                var replacement = rep
                if rule.message == "Missing apostrophe", let r = rep, r == groups[0] || r == groups[1] {
                    let w = groups[1]
                    if w.count > 3 { replacement = String(w.dropLast(2)) + "n't" }
                    if w.lowercased() == "cant" { replacement = RX.matchCase(w, "can't") }
                    if w.lowercased() == "wont" { replacement = RX.matchCase(w, "won't") }
                }
                if rule.message.isEmpty { continue }
                if replacement == nil && rule.kind != .clarity { continue }
                if let r = replacement, r == groups[0] { continue }
                issues.append(WritingIssue(range: m.range, original: groups[0], replacement: replacement, message: rule.message, kind: rule.kind))
            }
        }
        // Lowercase "i"
        for m in RX.re("\\bi\\b(?!\\.)", ci: false).matches(in: text, range: full) {
            issues.append(WritingIssue(range: m.range, original: "i", replacement: "I", message: "Capitalize “I”", kind: .grammar))
        }
        // Sentence starts
        for m in RX.re("(?:^|[.!?]\\s+)([a-z])", ci: false).matches(in: text, range: full) {
            let r = m.range(at: 1)
            let c = ns.substring(with: r)
            issues.append(WritingIssue(range: r, original: c, replacement: c.uppercased(), message: "Capitalize the first word of a sentence", kind: .punctuation))
        }
        // Missing end punctuation
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = trimmed.last, trimmed.split(separator: " ").count >= 4, !".!?…:;)\"".contains(last), !trimmed.contains("\n") {
            let endLoc = (text as NSString).range(of: trimmed, options: .backwards).upperBound
            let q = RX.has(sentences(trimmed).last ?? "", "^(who|what|when|where|why|how|is|are|do|does|did|can|could|would|will|should)\\b")
            issues.append(WritingIssue(range: NSRange(location: endLoc, length: 0), original: "", replacement: q ? "?" : ".", message: "Add end punctuation", kind: .punctuation))
        }
        // Long sentences
        for snt in sentences(text) where snt.split(separator: " ").count > 35 {
            let r = ns.range(of: snt)
            if r.location != NSNotFound {
                issues.append(WritingIssue(range: r, original: snt, replacement: nil, message: "Long sentence — consider splitting it for clarity", kind: .clarity))
            }
        }
        // Pidgin -> Clean English (word level)
        if includePidgin {
            for (p, e) in WritingEngine.pidginPhrases where p.count > 2 && !["dey", "wan", "wey", "plenty", "dis", "dat", "vex", "sef"].contains(p) {
                for m in RX.re(RX.word(p)).matches(in: text, range: full) {
                    let o = ns.substring(with: m.range)
                    issues.append(WritingIssue(range: m.range, original: o, replacement: RX.matchCase(o, e), message: "Pidgin → clean English", kind: .cleanEnglish))
                }
            }
        }
        if spelling { issues.append(contentsOf: spellingIssues(text, vocabulary: vocabulary, existing: issues)) }
        return dedupe(issues)
    }

    private func dedupe(_ list: [WritingIssue]) -> [WritingIssue] {
        let sorted = list.sorted { $0.range.location == $1.range.location ? $0.range.length > $1.range.length : $0.range.location < $1.range.location }
        var out: [WritingIssue] = []
        var lastEnd = -1
        for i in sorted {
            if i.range.location < lastEnd && i.range.length > 0 { continue }
            out.append(i)
            lastEnd = max(lastEnd, i.range.location + i.range.length)
        }
        return out
    }

    func spellingIssues(_ text: String, vocabulary: [String], existing: [WritingIssue]) -> [WritingIssue] {
        #if canImport(UIKit)
        let checker = UITextChecker()
        let ns = text as NSString
        let vocabSet = Set(vocabulary.map { $0.lowercased() })
        var out: [WritingIssue] = []
        var offset = 0
        let lang = "en_US"
        while offset < ns.length {
            let r = checker.rangeOfMisspelledWord(in: text, range: NSRange(location: 0, length: ns.length), startingAt: offset, wrap: false, language: lang)
            if r.location == NSNotFound { break }
            let word = ns.substring(with: r)
            offset = r.location + r.length
            if vocabSet.contains(word.lowercased()) || word.count < 2 || word == word.uppercased() { continue }
            if WritingEngine.pidginPhrases.contains(where: { $0.0 == word.lowercased() }) { continue }
            if existing.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) { continue }
            let guesses = checker.guesses(forWordRange: r, in: text, language: lang) ?? []
            out.append(WritingIssue(range: r, original: word, replacement: guesses.first, message: guesses.isEmpty ? "Possible spelling mistake" : "Spelling: " + guesses.prefix(3).joined(separator: ", "), kind: .spelling))
            if out.count > 60 { break }
        }
        return out
        #else
        return []
        #endif
    }

    public func apply(_ issues: [WritingIssue], to text: String) -> String {
        let out = NSMutableString(string: text)
        var lastStart = Int.max
        for i in issues.sorted(by: { $0.range.location > $1.range.location }) {
            guard let rep = i.replacement else { continue }
            if i.range.location + i.range.length > lastStart { continue }
            guard i.range.location + i.range.length <= out.length else { continue }
            out.replaceCharacters(in: i.range, with: rep)
            lastStart = i.range.location
        }
        return out as String
    }

    public func apply(_ issue: WritingIssue, to text: String) -> String { apply([issue], to: text) }

    /// One-tap "Fix All".
    public func fixGrammar(_ text: String, vocabulary: [String] = [], spelling: Bool = true) -> String {
        var s = text
        for _ in 0..<3 {
            let issues = check(s, vocabulary: vocabulary, includePidgin: false, spelling: spelling)
            let fixable = issues.filter { $0.replacement != nil }
            if fixable.isEmpty { break }
            let n = apply(fixable, to: s)
            if n == s { break }
            s = n
        }
        return tidy(s)
    }

    // MARK: Tone

    public func detectTone(_ text: String) -> ToneResult {
        let t = text.lowercased()
        var sc: [Tone: Double] = [:]
        func n(_ p: String) -> Double { Double(RX.count(t, p)) }
        sc[.formal] = n("\\b(therefore|regards|sincerely|kindly|however|furthermore|moreover|would like|please find|attached|dear|accordingly|regarding|request|appreciate|thank you for|i am writing)\\b") * 1.5
            + (t.contains("'") ? 0 : 0.5)
        sc[.friendly] = n("\\b(thanks|thank you|great|love|awesome|hope|happy|glad|wonderful|amazing|appreciate|cheers|welcome|nice|congrats|congratulations)\\b") * 1.2
            + n("!") * 0.6 + n("[😊😀😃🙂❤️🥰🙏👍]") * 1.0
        sc[.direct] = n("(^|[.!?]\\s+)(send|do|call|need|fix|stop|make|give|bring|get|finish|reply|check|go)\\b") * 1.5
            + n("\\b(asap|now|immediately|must|required|need you to|deadline|today)\\b") * 1.2
        sc[.confident] = n("\\b(will|definitely|certainly|sure|absolutely|confident|guarantee|clearly|i know|without doubt|we can|i can)\\b") * 1.2
        sc[.casual] = n("\\b(lol|gonna|wanna|hey|yeah|yep|cool|dude|bro|guys|omg|btw|haha|ok|okay|nah|sup|lemme|kinda)\\b") * 1.4
            + n("'") * 0.2 + n("[😂🤣😎🔥💯]") * 1.0
        let hedges = Int(n("\\b(maybe|perhaps|i think|i guess|sort of|kind of|just|possibly|might|probably|i feel like|hopefully)\\b"))
        sc[.confident] = max(0, (sc[.confident] ?? 0) - Double(hedges) * 0.8)
        let best = sc.max { $0.value < $1.value }
        let tone: Tone = (best?.value ?? 0) < 0.5 ? .neutral : best!.key
        var summary = "\(tone.emoji) Sounds \(tone.rawValue.lowercased())"
        if hedges >= 2 { summary += " · \(hedges) hedging words weaken your message" }
        return ToneResult(tone: tone, scores: sc, hedges: hedges, summary: summary)
    }

    // MARK: Offline rewriter

    public func rewrite(_ text: String, style: RewriteStyle, vocabulary: [String] = []) -> String {
        let base = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { return base }
        switch style {
        case .fixGrammar:
            return punctuate(fixGrammar(base, vocabulary: vocabulary))
        case .cleanEnglish:
            var o = DictationOptions(); o.vocabulary = vocabulary; o.numberedLists = false; o.spokenPunctuation = false
            return processDictation(base, o)
        case .professional:
            var s = pidginToEnglish(removeFillers(base))
            s = expandContractions(s)
            let map: [(String, String)] = [("hey", "Hello"), ("hi", "Hello"), ("thanks", "Thank you"), ("thx", "Thank you"),
                ("yeah", "yes"), ("yep", "yes"), ("nope", "no"), ("ok", "okay"), ("asap", "as soon as possible"),
                ("i want", "I would like"), ("can you", "could you please"), ("get back to me", "let me know"),
                ("a lot of", "many"), ("stuff", "items"), ("things", "matters"), ("buy", "purchase"), ("help", "assist"),
                ("tell", "inform"), ("need", "require"), ("get", "receive"), ("sorry", "I apologize"), ("btw", "additionally"),
                ("lol", ""), ("guys", "everyone"), ("cool", "great"), ("awesome", "excellent"), ("fix", "resolve")]
            for (a, b) in map { s = RX.sub(s, RX.word(a)) { _ in b } }
            s = RX.sub(s, "!+", ".")
            s = RX.sub(s, "[\\x{1F300}-\\x{1FAFF}\\x{2600}-\\x{27BF}]", "")
            return punctuate(fixGrammar(s, vocabulary: vocabulary))
        case .friendly:
            var s = pidginToEnglish(base)
            s = contract(s)
            let map: [(String, String)] = [("hello", "Hi"), ("dear", "Hi"), ("thank you", "thanks so much"), ("regards", "Cheers"),
                ("i would like", "I'd love"), ("please be advised", "just so you know"), ("purchase", "buy"),
                ("assist", "help"), ("inform", "let you know"), ("require", "need"), ("however", "but"), ("therefore", "so")]
            for (a, b) in map { s = RX.sub(s, RX.word(a)) { _ in b } }
            s = punctuate(fixGrammar(s, vocabulary: vocabulary))
            if s.hasSuffix(".") && !s.contains("!") { s.removeLast(); s += "!" }
            if !RX.has(s, "[😊🙂😀]") { s += " 😊" }
            return s
        case .concise:
            var s = removeFillers(pidginToEnglish(base))
            s = apply(check(s, includePidgin: false, spelling: false).filter { $0.kind == .conciseness }, to: s)
            s = RX.sub(s, "\\b(just|really|very|basically|actually|literally|totally|quite|simply|honestly|i think that|i think|i believe that|in my opinion,?|i feel like|kind of|sort of|i was wondering if|i wanted to)\\s+", "")
            s = RX.sub(s, "\\b(please note that|it is important to note that|it should be noted that|needless to say,?)\\s+", "")
            let parts = sentences(s)
            var seen = Set<String>(); var keep: [String] = []
            for p in parts { let k = p.lowercased(); if !seen.contains(k) { seen.insert(k); keep.append(p) } }
            return punctuate(fixGrammar(keep.joined(separator: " "), vocabulary: vocabulary))
        case .confident:
            var s = pidginToEnglish(base)
            s = RX.sub(s, "\\b(i think|i guess|i believe|i feel like|maybe|perhaps|possibly|hopefully|sort of|kind of|just|probably)\\s*,?\\s*", "")
            s = RX.sub(s, "\\b(might|may) be able to\\b", "will")
            s = RX.sub(s, "\\b(i'll try to|i will try to)\\b", "I will")
            s = RX.sub(s, "\\bsorry (for|to)\\b", "thank you for your patience regarding")
            return punctuate(fixGrammar(s, vocabulary: vocabulary))
        case .expand:
            let clean = rewrite(base, style: .cleanEnglish, vocabulary: vocabulary)
            let full = expandContractions(clean)
            let isRequest = RX.has(full, "\\b(can|could|would|please|need|send|share|let me know)\\b")
            var out = "I wanted to reach out about the following. " + full
            out += isRequest ? " I would really appreciate your help with this, and please let me know if you need any more details from me." : " Please let me know if you have any questions or would like more details."
            return punctuate(out)
        case .improve:
            var o = DictationOptions(); o.vocabulary = vocabulary; o.numberedLists = false; o.spokenPunctuation = false
            var t = processDictation(base, o)
            t = apply(check(t, includePidgin: false, spelling: false).filter { $0.kind == .conciseness }, to: t)
            return punctuate(fixGrammar(t, vocabulary: vocabulary))
        case .smoother:
            var t = rewrite(base, style: .improve, vocabulary: vocabulary)
            t = RX.sub(t, "\\b(and then|and so|so then)\\b", "then")
            t = RX.sub(t, "\\.\\s+(And|But|So)\\s", preserveCase: false) { g in ", " + g[1].lowercased() + " " }
            return punctuate(contract(t))
        case .casual:
            var t = contract(rewrite(base, style: .improve, vocabulary: vocabulary))
            let map: [(String, String)] = [("hello", "Hey"), ("good day", "Hey"), ("thank you", "thanks"), ("regards", "Cheers"),
                ("I would like", "I'd like"), ("purchase", "buy"), ("assist", "help"), ("however", "but"), ("therefore", "so"),
                ("going to", "gonna"), ("want to", "wanna"), ("yes", "yeah")]
            for (a, b) in map { t = RX.sub(t, RX.word(a)) { _ in b } }
            if t.hasSuffix("."), sentences(t).count <= 2 { t.removeLast() }
            return t
        case .romantic:
            var t = rewrite(base, style: .improve, vocabulary: vocabulary)
            let map: [(String, String)] = [("i like you", "I adore you"), ("i miss you", "I miss you so much"),
                ("good morning", "Good morning, my love"), ("good night", "Good night, my love. Sweet dreams"),
                ("see you", "I can't wait to see you"), ("thank you", "Thank you, my love"), ("i love you", "I love you so much")]
            for (a, b) in map { t = RX.sub(t, RX.word(a)) { _ in b } }
            if !RX.has(t, "\\b(babe|baby|my love|darling|sweetheart|dear)\\b") {
                t = "My love, " + (t.first.map { String($0).lowercased() } ?? "") + t.dropFirst()
                t = RX.sub(t, "^My love, i\\b", "My love, I", ci: false)
            }
            return t + " ❤️"
        case .flirty:
            var t = contract(rewrite(base, style: .improve, vocabulary: vocabulary))
            let map: [(String, String)] = [("hi", "Hey you"), ("hello", "Hey you"), ("what are you doing", "what are you up to, trouble"),
                ("i miss you", "I kinda miss you… a lot"), ("see you", "can't wait to see you"), ("how are you", "how's the cutest person doing")]
            for (a, b) in map { t = RX.sub(t, RX.word(a)) { _ in b } }
            return t + " 😉"
        case .sweet:
            var t = rewrite(base, style: .improve, vocabulary: vocabulary)
            t = RX.sub(t, RX.word("are you okay")) { _ in "are you doing okay? I've been thinking about you" }
            t = RX.sub(t, RX.word("how are you")) { _ in "how are you feeling today" }
            if !RX.has(t, "take care") { t += " Take care of yourself, okay? 🤗" }
            return t
        case .funny:
            let t = contract(rewrite(base, style: .improve, vocabulary: vocabulary))
            let quips = [" 😂", " (No pressure… okay, a little pressure 😅)", " I'm basically a genius, I know 😎", " Don't laugh 😂", " Send help and snacks 🍿"]
            let idx = abs(base.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % quips.count
            var out = RX.sub(t, RX.word("i'm tired")) { _ in "I'm running on 2% battery" }
            out = RX.sub(out, RX.word("i'm hungry")) { _ in "my stomach is filing a complaint" }
            return out + quips[idx]
        case .apologetic:
            var t = rewrite(base, style: .improve, vocabulary: vocabulary)
            if !RX.has(t, "\\b(sorry|apologi[sz]e)\\b") { t = "I'm really sorry. " + t }
            return t + " I hope you can forgive me."
        case .reply:
            return replies(to: base).first ?? "Thanks for your message!"
        }
    }

    /// Quick reply suggestions (Grammarly-style reply generator).
    public func replies(to message: String) -> [String] {
        let m = pidginToEnglish(message).lowercased()
        if RX.has(m, "\\b(thank|thanks|appreciate)\\b") { return ["You're welcome! Happy to help.", "No problem at all!", "Anytime. Let me know if you need anything else."] }
        if RX.has(m, "\\b(sorry|apolog)") { return ["No worries at all.", "It's okay, I understand.", "Thanks for letting me know. No problem."] }
        if RX.has(m, "\\b(meet|meeting|call|available|free|tomorrow|today|tonight|schedule|time)\\b") {
            return ["Sounds good! What time works best for you?", "Yes, I'm available. Let's do it.", "I can't make it then. Can we find another time?"]
        }
        if RX.has(m, "\\b(how are you|how is it going|how have you been|hope you are well)\\b") {
            return ["I'm doing well, thanks for asking! How about you?", "All good here, thank you! How are things with you?", "Great, thanks! Hope you're doing well too."]
        }
        if RX.has(m, "\\b(congrat|well done|proud)\\b") { return ["Thank you so much! I really appreciate it.", "Thanks! That means a lot.", "Thank you! It was a team effort."] }
        if RX.has(m, "\\b(price|cost|how much|payment|pay|invoice)\\b") { return ["Thanks for asking. I'll send the details shortly.", "Let me check and get back to you with the exact amount.", "Could you share a few more details so I can give you an accurate quote?"] }
        if message.contains("?") { return ["Yes, that works for me.", "Good question. Let me check and get back to you.", "I'm not sure yet. I'll let you know soon."] }
        return ["Got it, thanks for the update!", "Okay, sounds good.", "Thanks for letting me know. I'll take care of it."]
    }

    // MARK: Stats

    public func stats(_ text: String) -> WritingStats {
        var st = WritingStats()
        let words = text.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
        st.words = words.count
        st.characters = text.count
        st.sentences = max(sentences(text).count, words.isEmpty ? 0 : 1)
        st.uniqueWords = Set(words.map { $0.lowercased() }).count
        let syll = words.reduce(0) { $0 + syllables($1) }
        if st.words > 0 {
            st.readingEase = max(0, min(100, 206.835 - 1.015 * Double(st.words) / Double(st.sentences) - 84.6 * Double(syll) / Double(st.words)))
        }
        st.readingSeconds = Int(Double(st.words) / 238.0 * 60)
        st.speakingSeconds = Int(Double(st.words) / 150.0 * 60)
        return st
    }

    func syllables(_ w: String) -> Int {
        let v = Set("aeiouy")
        var c = 0; var prev = false
        for ch in w.lowercased() { let isV = v.contains(ch); if isV && !prev { c += 1 }; prev = isV }
        if w.lowercased().hasSuffix("e") && c > 1 { c -= 1 }
        return max(1, c)
    }

    // MARK: Keyboard helpers

    /// Spelling guesses / completions for the word being typed.
    public func suggestions(for word: String, vocabulary: [String] = []) -> [String] {
        let w = word.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return [] }
        var out: [String] = []
        if let p = WritingEngine.pidginPhrases.first(where: { $0.0 == w.lowercased() }) { out.append(RX.matchCase(w, p.1)) }
        let vocabHits = vocabulary.filter { $0.lowercased().hasPrefix(w.lowercased()) && $0.lowercased() != w.lowercased() }
        out.append(contentsOf: vocabHits.prefix(2))
        #if canImport(UIKit)
        let checker = UITextChecker()
        let r = NSRange(location: 0, length: (w as NSString).length)
        let miss = checker.rangeOfMisspelledWord(in: w, range: r, startingAt: 0, wrap: false, language: "en_US")
        if miss.location != NSNotFound && !vocabulary.contains(where: { $0.lowercased() == w.lowercased() }) {
            out.append(contentsOf: (checker.guesses(forWordRange: r, in: w, language: "en_US") ?? []).prefix(3))
        } else {
            out.append(contentsOf: (checker.completions(forPartialWordRange: r, in: w, language: "en_US") ?? []).prefix(3).map { RX.matchCase(w, $0) })
        }
        #endif
        var seen = Set<String>()
        return out.filter { seen.insert($0.lowercased()).inserted && $0 != w }.prefix(3).map { $0 }
    }

    public func isMisspelled(_ word: String, vocabulary: [String] = []) -> Bool {
        #if canImport(UIKit)
        if vocabulary.contains(where: { $0.lowercased() == word.lowercased() }) { return false }
        let c = UITextChecker()
        return c.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: (word as NSString).length), startingAt: 0, wrap: false, language: "en_US").location != NSNotFound
        #else
        return false
        #endif
    }
}
