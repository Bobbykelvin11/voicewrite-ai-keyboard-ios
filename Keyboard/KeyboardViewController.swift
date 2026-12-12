import UIKit
import AudioToolbox

// MARK: - Key model

enum KeyKind: Equatable {
    case char(String)
    case shift, delete, globe, space, ret, emoji, abc, numbers, symbols, mic
}

struct KeySpec {
    let kind: KeyKind
    let units: CGFloat
    init(_ kind: KeyKind, _ units: CGFloat = 1) { self.kind = kind; self.units = units }
}

final class KeyButton: UIButton {
    var kind: KeyKind = .space
    var isSpecial = false
    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.55 : 1 } }
}

// MARK: - Controller

final class KeyboardViewController: UIInputViewController {
    enum Mode { case letters, numbers, symbols, emoji }
    enum Panel { case none, rewrite, snippets }

    private let store = SharedStore.shared
    private let engine = WritingEngine.shared

    private var mode: Mode = .letters
    private var panel: Panel = .none
    private var shift = true
    private var capsLock = false
    private var lastShiftTap = Date.distantPast
    private var lastSpaceTap = Date.distantPast

    private let toolbar = UIView()
    private let chipScroll = UIScrollView()
    private let chipStack = UIStackView()
    private let micButton = UIButton(type: .system)
    private let aiButton = UIButton(type: .system)
    private let keyArea = UIView()
    private let panelArea = UIView()
    private let toast = UILabel()
    private var keyButtons: [KeyButton] = []
    private var rows: [[KeySpec]] = []
    private var heightConstraint: NSLayoutConstraint?
    private var deleteTimer: Timer?
    private var deleteStart = Date()
    private var panAccum: CGFloat = 0
    private var undoText: String?
    private var accentPopup: UIStackView?
    private var suggestionWork: DispatchWorkItem?
    private lazy var haptic = UIImpactFeedbackGenerator(style: .light)

    private var dark: Bool {
        textDocumentProxy.keyboardAppearance == .dark || traitCollection.userInterfaceStyle == .dark
    }
    private var keyColor: UIColor { dark ? UIColor(white: 0.42, alpha: 1) : .white }
    private var specialColor: UIColor { dark ? UIColor(white: 0.28, alpha: 1) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1) }
    private var bgColor: UIColor { dark ? UIColor(white: 0.12, alpha: 1) : UIColor(red: 0.82, green: 0.83, blue: 0.85, alpha: 1) }
    private var textColor: UIColor { dark ? .white : .black }
    private let accent = UIColor(red: 0.42, green: 0.27, blue: 0.95, alpha: 1)

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        buildChrome()
        rebuildKeys()
        NotificationCenter.default.addObserver(self, selector: #selector(hostForeground), name: .NSExtensionHostWillEnterForeground, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateHeight()
        checkPendingDictation()
        updateAutoShift()
        refreshToolbar()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in self.updateHeight(); self.view.setNeedsLayout() })
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyColors()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        applyColors()
        updateReturnTitle()
        scheduleSuggestions()
    }

    @objc private func hostForeground() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.checkPendingDictation(); self?.refreshToolbar()
        }
    }

    private var isLandscape: Bool {
        let s = UIScreen.main.bounds.size
        return s.width > s.height
    }

    private func updateHeight() {
        let h: CGFloat = isLandscape ? 196 : 266
        if let c = heightConstraint { c.constant = h } else {
            let c = view.heightAnchor.constraint(equalToConstant: h)
            c.priority = UILayoutPriority(999)
            c.isActive = true
            heightConstraint = c
        }
    }

    // MARK: Chrome

    private func buildChrome() {
        view.backgroundColor = bgColor
        [toolbar, keyArea, panelArea, toast].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; view.addSubview($0) }
        panelArea.isHidden = true

        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        micButton.tintColor = .white
        micButton.backgroundColor = accent
        micButton.layer.cornerRadius = 17
        micButton.addTarget(self, action: #selector(micTapped), for: .touchUpInside)
        micButton.accessibilityLabel = "Dictate with VoiceWrite AI"

        aiButton.setImage(UIImage(systemName: "sparkles"), for: .normal)
        aiButton.tintColor = accent
        aiButton.addTarget(self, action: #selector(toggleRewritePanel), for: .touchUpInside)
        aiButton.accessibilityLabel = "Tone and rewrite"

        chipStack.axis = .horizontal
        chipStack.spacing = 6
        chipStack.alignment = .center
        chipScroll.showsHorizontalScrollIndicator = false
        chipScroll.addSubview(chipStack)
        chipStack.translatesAutoresizingMaskIntoConstraints = false
        [micButton, aiButton, chipScroll].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; toolbar.addSubview($0) }

        toast.textAlignment = .center
        toast.font = .systemFont(ofSize: 13, weight: .semibold)
        toast.textColor = .white
        toast.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        toast.layer.cornerRadius = 10
        toast.clipsToBounds = true
        toast.alpha = 0
        toast.numberOfLines = 2

        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: view.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 44),
            micButton.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 6),
            micButton.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            micButton.widthAnchor.constraint(equalToConstant: 34),
            micButton.heightAnchor.constraint(equalToConstant: 34),
            aiButton.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -6),
            aiButton.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            aiButton.widthAnchor.constraint(equalToConstant: 36),
            aiButton.heightAnchor.constraint(equalToConstant: 36),
            chipScroll.leadingAnchor.constraint(equalTo: micButton.trailingAnchor, constant: 6),
            chipScroll.trailingAnchor.constraint(equalTo: aiButton.leadingAnchor, constant: -4),
            chipScroll.topAnchor.constraint(equalTo: toolbar.topAnchor),
            chipScroll.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor),
            chipStack.leadingAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.leadingAnchor),
            chipStack.trailingAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.trailingAnchor),
            chipStack.topAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.topAnchor),
            chipStack.bottomAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.bottomAnchor),
            chipStack.heightAnchor.constraint(equalTo: chipScroll.frameLayoutGuide.heightAnchor),
            keyArea.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            keyArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panelArea.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            panelArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panelArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panelArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 6),
            toast.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
            toast.heightAnchor.constraint(greaterThanOrEqualToConstant: 30)
        ])
    }

    private func applyColors() {
        view.backgroundColor = bgColor
        for b in keyButtons { styleKey(b) }
    }

    private func showToast(_ text: String) {
        toast.text = "  " + text + "  "
        view.bringSubviewToFront(toast)
        UIView.animate(withDuration: 0.2) { self.toast.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: 2.0, options: [], animations: { self.toast.alpha = 0 })
    }

    private func feedback() {
        if store.haptics { haptic.impactOccurred(intensity: 0.6) }
        if store.keyClicks { AudioServicesPlaySystemSound(1104) }
    }

    // MARK: Layouts

    private func letters(_ s: String) -> [KeySpec] { s.map { KeySpec(.char(String($0))) } }

    private func layoutRows() -> [[KeySpec]] {
        let bottom: [KeySpec] = [
            KeySpec(mode == .letters ? .numbers : .abc, 1.3),
            KeySpec(needsInputModeSwitchKey ? .globe : .emoji, 1.1),
            KeySpec(needsInputModeSwitchKey ? .emoji : .mic, 1.1),
            KeySpec(.space, 4.4),
            KeySpec(.ret, 2.1)
        ]
        switch mode {
        case .letters, .emoji:
            return [letters("qwertyuiop"), letters("asdfghjkl"),
                    [KeySpec(.shift, 1.4)] + letters("zxcvbnm") + [KeySpec(.delete, 1.4)], bottom]
        case .numbers, .symbols:
            var punct: [KeySpec] = []
            for ch in ".,?!'" { punct.append(KeySpec(.char(String(ch)), 1.38)) }
            var third: [KeySpec] = [KeySpec(mode == .numbers ? .symbols : .numbers, 1.4)]
            third.append(contentsOf: punct)
            third.append(KeySpec(.delete, 1.4))
            if mode == .numbers {
                return [letters("1234567890"), letters("-/:;()        case .numbers:
            return [letters("1234567890"), letters("-/:;()$&@\""),
                    [KeySpec(.symbols, 1.4)] + letters(".,?!'") .map { KeySpec($0.kind, 1.38) } + [KeySpec(.delete, 1.4)], bottom]
        case .symbols:
            return [letters("[]{}#%^*+="), letters("_\\|~<>€£₦•"),
                    [KeySpec(.numbers, 1.4)] + letters(".,?!'").map { KeySpec($0.kind, 1.38) } + [KeySpec(.delete, 1.4)], bottom]@\""), third, bottom]
            }
            return [letters("[]{}#%^*+="), letters("_\\|~<>€£₦•"), third, bottom]
        }
    }

    private func rebuildKeys() {
        keyButtons.forEach { $0.removeFromSuperview() }
        keyButtons.removeAll()
        keyArea.subviews.forEach { $0.removeFromSuperview() }
        accentPopup = nil
        if mode == .emoji { buildEmojiPanel(); return }
        rows = layoutRows()
        for row in rows {
            for spec in row {
                let b = KeyButton(type: .custom)
                b.kind = spec.kind
                configure(b)
                keyArea.addSubview(b)
                keyButtons.append(b)
            }
        }
        updateReturnTitle()
        updateShiftLabels()
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutKeys()
    }

    private func layoutKeys() {
        guard mode != .emoji, !rows.isEmpty else { return }
        let W = keyArea.bounds.width, H = keyArea.bounds.height
        guard W > 0, H > 0 else { return }
        let hGap: CGFloat = isLandscape ? 6 : 5, vGap: CGFloat = isLandscape ? 6 : 10, side: CGFloat = 3
        let unit = (W - side * 2 - hGap * 9) / 10
        let rowH = (H - vGap * CGFloat(rows.count) - 4) / CGFloat(rows.count)
        var i = 0
        for (r, row) in rows.enumerated() {
            let totalUnits = row.reduce(0) { $0 + $1.units }
            var rowWidth = totalUnits * unit + hGap * CGFloat(row.count - 1)
            var u = unit
            if r == rows.count - 1 || rowWidth > W - side * 2 {
                u = (W - side * 2 - hGap * CGFloat(row.count - 1)) / totalUnits
                rowWidth = W - side * 2
            }
            var x = (W - rowWidth) / 2
            let y = vGap / 2 + CGFloat(r) * (rowH + vGap)
            for spec in row {
                let w = spec.units * u
                keyButtons[i].frame = CGRect(x: x, y: y, width: w, height: rowH)
                x += w + hGap
                i += 1
            }
        }
    }

    private func configure(_ b: KeyButton) {
        b.layer.cornerRadius = 6
        b.layer.shadowColor = UIColor.black.cgColor
        b.layer.shadowOpacity = 0.25
        b.layer.shadowRadius = 0
        b.layer.shadowOffset = CGSize(width: 0, height: 1)
        b.titleLabel?.font = .systemFont(ofSize: 23)
        switch b.kind {
        case .char(let c):
            b.setTitle(c, for: .normal)
            b.addTarget(self, action: #selector(charTapped(_:)), for: .touchUpInside)
            if KeyboardViewController.accents[c] != nil {
                let lp = UILongPressGestureRecognizer(target: self, action: #selector(accentLongPress(_:)))
                lp.minimumPressDuration = 0.45
                b.addGestureRecognizer(lp)
            }
        case .shift:
            b.isSpecial = true
            b.addTarget(self, action: #selector(shiftTapped), for: .touchUpInside)
        case .delete:
            b.isSpecial = true
            b.setImage(UIImage(systemName: "delete.left"), for: .normal)
            b.addTarget(self, action: #selector(deleteDown), for: .touchDown)
            b.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        case .globe:
            b.isSpecial = true
            b.setImage(UIImage(systemName: "globe"), for: .normal)
            b.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        case .emoji:
            b.isSpecial = true
            b.setImage(UIImage(systemName: "face.smiling"), for: .normal)
            b.addTarget(self, action: #selector(emojiTapped), for: .touchUpInside)
        case .mic:
            b.isSpecial = true
            b.setImage(UIImage(systemName: "mic"), for: .normal)
            b.addTarget(self, action: #selector(micTapped), for: .touchUpInside)
        case .abc:
            b.isSpecial = true; b.setTitle("ABC", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16)
            b.addTarget(self, action: #selector(abcTapped), for: .touchUpInside)
        case .numbers:
            b.isSpecial = true; b.setTitle("123", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16)
            b.addTarget(self, action: #selector(numbersTapped), for: .touchUpInside)
        case .symbols:
            b.isSpecial = true; b.setTitle("#+=", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16)
            b.addTarget(self, action: #selector(symbolsTapped), for: .touchUpInside)
        case .space:
            b.setTitle("VoiceWrite AI", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 15)
            b.addTarget(self, action: #selector(spaceTapped), for: .touchUpInside)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(spacePan(_:)))
            b.addGestureRecognizer(pan)
        case .ret:
            b.isSpecial = true
            b.titleLabel?.font = .systemFont(ofSize: 16)
            b.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)
        }
        styleKey(b)
    }

    private func styleKey(_ b: KeyButton) {
        var bg = b.isSpecial ? specialColor : keyColor
        let accentReturns: [UIReturnKeyType] = [.send, .go, .search, .done, .join, .google, .yahoo, .route, .continue]
        if b.kind == .ret, accentReturns.contains(textDocumentProxy.returnKeyType ?? .default) {
            bg = accent
            b.setTitleColor(.white, for: .normal)
        } else {
            b.setTitleColor(textColor, for: .normal)
        }
        if b.kind == .shift && (shift || capsLock) { bg = dark ? .white : .white }
        b.backgroundColor = bg
        b.tintColor = (b.kind == .shift && (shift || capsLock)) ? .black : textColor
    }

    private func updateReturnTitle() {
        let t: String
        switch textDocumentProxy.returnKeyType ?? .default {
        case .send: t = "send"; case .go: t = "go"; case .search, .google, .yahoo: t = "search"
        case .done: t = "done"; case .next: t = "next"; case .join: t = "join"; case .route: t = "route"
        case .continue: t = "continue"; case .emergencyCall: t = "SOS"
        default: t = "return"
        }
        for b in keyButtons where b.kind == .ret { b.setTitle(t, for: .normal); styleKey(b) }
    }

    private func updateShiftLabels() {
        let up = shift || capsLock
        for b in keyButtons {
            if case .char(let c) = b.kind, mode == .letters { b.setTitle(up ? c.uppercased() : c, for: .normal) }
            if b.kind == .shift {
                b.setImage(UIImage(systemName: capsLock ? "capslock.fill" : (shift ? "shift.fill" : "shift")), for: .normal)
                styleKey(b)
            }
        }
    }

    // MARK: Typing

    private var proxy: UITextDocumentProxy { textDocumentProxy }

    private func insert(_ s: String) {
        proxy.insertText(s)
        scheduleSuggestions()
    }

    @objc private func charTapped(_ b: KeyButton) {
        guard case .char(var c) = b.kind else { return }
        dismissAccentPopup()
        if mode == .letters && (shift || capsLock) { c = c.uppercased() }
        insert(c)
        feedback()
        if mode == .letters && shift && !capsLock { shift = false; updateShiftLabels() }
        if mode != .letters && (c == "'" ) { mode = .letters; rebuildKeys() }
    }

    @objc private func shiftTapped() {
        feedback()
        let now = Date()
        if now.timeIntervalSince(lastShiftTap) < 0.3 { capsLock = true; shift = true }
        else if capsLock { capsLock = false; shift = false }
        else { shift.toggle() }
        lastShiftTap = now
        updateShiftLabels()
    }

    @objc private func deleteDown() {
        feedback()
        undoOrDelete()
        deleteStart = Date()
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                if Date().timeIntervalSince(self.deleteStart) > 1.8 { self.deleteWord() } else { self.proxy.deleteBackward() }
            }
        }
    }

    private func undoOrDelete() {
        proxy.deleteBackward()
        scheduleSuggestions()
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate(); deleteTimer = nil
        updateAutoShift()
        scheduleSuggestions()
    }

    private func deleteWord() {
        let before = proxy.documentContextBeforeInput ?? ""
        guard !before.isEmpty else { return }
        var n = 0
        var seenLetter = false
        for ch in before.reversed() {
            if ch.isWhitespace || ch.isPunctuation { if seenLetter { break } } else { seenLetter = true }
            n += 1
        }
        for _ in 0..<max(1, n) { proxy.deleteBackward() }
    }

    @objc private func spaceTapped() {
        feedback()
        let before = proxy.documentContextBeforeInput ?? ""
        // Snippet expansion: "@sig" + space
        let token = String(before.reversed().prefix { !$0.isWhitespace }.reversed())
        if !token.isEmpty, let sn = store.snippets.first(where: { $0.trigger.lowercased() == token.lowercased() }) {
            for _ in 0..<token.count { proxy.deleteBackward() }
            insert(sn.expansion + " ")
            lastSpaceTap = .distantPast
            return
        }
        let now = Date()
        if store.doubleSpacePeriod, now.timeIntervalSince(lastSpaceTap) < 0.35, before.hasSuffix(" "),
           let prev = before.dropLast().last, prev.isLetter || prev.isNumber {
            proxy.deleteBackward()
            insert(". ")
            lastSpaceTap = .distantPast
        } else {
            insert(" ")
            lastSpaceTap = now
        }
        if mode != .letters { mode = .letters; rebuildKeys() }
        updateAutoShift()
    }

    @objc private func spacePan(_ g: UIPanGestureRecognizer) {
        // Space-bar cursor: slide to move the cursor.
        let t = g.translation(in: view).x
        g.setTranslation(.zero, in: view)
        panAccum += t
        while abs(panAccum) >= 9 {
            let step = panAccum > 0 ? 1 : -1
            proxy.adjustTextPosition(byCharacterOffset: step)
            panAccum -= CGFloat(step) * 9
        }
        if g.state == .ended || g.state == .cancelled { panAccum = 0; scheduleSuggestions() }
    }

    @objc private func returnTapped() {
        feedback()
        insert("\n")
        updateAutoShift()
    }

    @objc private func numbersTapped() { feedback(); mode = .numbers; rebuildKeys() }
    @objc private func symbolsTapped() { feedback(); mode = .symbols; rebuildKeys() }
    @objc private func abcTapped() { feedback(); mode = .letters; rebuildKeys(); updateAutoShift() }
    @objc private func emojiTapped() { feedback(); closePanel(); mode = .emoji; rebuildKeys() }

    private func updateAutoShift() {
        guard store.autoCapitalize, mode == .letters, !capsLock else { return }
        if proxy.autocapitalizationType == UITextAutocapitalizationType.none { if shift { shift = false; updateShiftLabels() }; return }
        let before = proxy.documentContextBeforeInput ?? ""
        let t = before.trimmingCharacters(in: .whitespaces)
        let start = before.isEmpty || before.hasSuffix("\n") || ((t.hasSuffix(".") || t.hasSuffix("!") || t.hasSuffix("?")) && before.hasSuffix(" "))
        if start != shift { shift = start; updateShiftLabels() }
    }

    // MARK: Accents (long-press)

    static let accents: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "æ", "ã", "å"], "e": ["è", "é", "ê", "ë", "ẹ"], "i": ["ì", "í", "î", "ï"],
        "o": ["ò", "ó", "ô", "ö", "õ", "ø", "ọ"], "u": ["ù", "ú", "û", "ü"], "n": ["ñ", "ń", "₦"],
        "s": ["ṣ", "ß", "ś"], "c": ["ç", "ć"], "y": ["ÿ", "ý"], "z": ["ž", "ź"]
    ]

    @objc private func accentLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let b = g.view as? KeyButton, case .char(let c) = b.kind, let list = KeyboardViewController.accents[c] else { return }
        dismissAccentPopup()
        let up = shift || capsLock
        let stack = UIStackView()
        stack.axis = .horizontal; stack.spacing = 2; stack.distribution = .fillEqually
        stack.backgroundColor = keyColor
        stack.layer.cornerRadius = 8
        stack.layer.shadowOpacity = 0.3; stack.layer.shadowRadius = 4
        for a in list {
            let ab = KeyButton(type: .custom)
            ab.kind = .char(up ? a.uppercased() : a)
            ab.setTitle(up ? a.uppercased() : a, for: .normal)
            ab.setTitleColor(textColor, for: .normal)
            ab.titleLabel?.font = .systemFont(ofSize: 22)
            ab.addTarget(self, action: #selector(accentChosen(_:)), for: .touchUpInside)
            stack.addArrangedSubview(ab)
        }
        let w = CGFloat(list.count) * 36
        var x = b.frame.midX - w / 2
        x = max(2, min(x, keyArea.bounds.width - w - 2))
        stack.frame = CGRect(x: x, y: max(0, b.frame.minY - 46), width: w, height: 44)
        keyArea.addSubview(stack)
        accentPopup = stack
        feedback()
    }

    @objc private func accentChosen(_ b: KeyButton) {
        if case .char(let c) = b.kind {
            insert(c)
            if shift && !capsLock { shift = false; updateShiftLabels() }
        }
        dismissAccentPopup()
    }

    private func dismissAccentPopup() { accentPopup?.removeFromSuperview(); accentPopup = nil }

    // MARK: Emoji

    static let emojiList: [String] = Array("😀😃😄😁😆😅😂🤣🥲😊😇🙂😉😌😍🥰😘😗😙😚😋😛😝😜🤪🤨🧐🤓😎🥳😏😒😞😔😟😕🙁😣😖😫😩🥺😢😭😤😠😡🤬🤯😳🥵🥶😱😨😰😥😓🤗🤔🤭🤫🤥😶😐😑😬🙄😯😦😧😮😲🥱😴🤤😪😵🤐🥴🤢🤮🤧😷🤒🤕🤑🤠😈👿💩🤡👻💀👽🤖🎃😺😸😹😻❤️🧡💛💚💙💜🖤🤍🤎💔❣️💕💞💓💗💖💘💝👍👎👊✊🤛🤜👏🙌👐🤲🤝🙏✌️🤞🤟🤘👌🤌👈👉👆👇☝️✋🤚🖐🖖👋🤙💪🦾🔥✨🌟⭐️💯✅❌⚡️🎉🎊🎁🎂🍾🥂🍻🍲🍛🍗🍕🍔🍟🌶🍌🍍⚽️🏀🎵🎶📱💻📞⏰💰💵💸🏠🚗✈️🌍🇳🇬🇺🇸🇬🇧").map(String.init)

    private func buildEmojiPanel() {
        rows = []
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        keyArea.addSubview(scroll)
        let bottom = UIStackView()
        bottom.axis = .horizontal; bottom.distribution = .fillEqually; bottom.spacing = 6
        bottom.translatesAutoresizingMaskIntoConstraints = false
        keyArea.addSubview(bottom)
        let abc = KeyButton(type: .custom); abc.kind = .abc; configure(abc)
        let space = KeyButton(type: .custom); space.kind = .char(" "); space.setTitle("space", for: .normal)
        space.titleLabel?.font = .systemFont(ofSize: 15); space.addTarget(self, action: #selector(charTapped(_:)), for: .touchUpInside); styleKey(space)
        let del = KeyButton(type: .custom); del.kind = .delete; configure(del)
        [abc, space, del].forEach { bottom.addArrangedSubview($0) }
        keyButtons = [abc, space, del]
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: keyArea.topAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: keyArea.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: keyArea.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -4),
            bottom.leadingAnchor.constraint(equalTo: keyArea.leadingAnchor, constant: 4),
            bottom.trailingAnchor.constraint(equalTo: keyArea.trailingAnchor, constant: -4),
            bottom.bottomAnchor.constraint(equalTo: keyArea.bottomAnchor, constant: -4),
            bottom.heightAnchor.constraint(equalToConstant: 40)
        ])
        // Recently used first
        let recents = (store.defaults.stringArray(forKey: "recentEmoji") ?? [])
        let all = recents + KeyboardViewController.emojiList.filter { !recents.contains($0) }
        let perCol = 4
        let size: CGFloat = 40
        let cols = Int(ceil(Double(all.count) / Double(perCol)))
        scroll.contentSize = CGSize(width: CGFloat(cols) * size, height: CGFloat(perCol) * size)
        for (i, e) in all.enumerated() {
            let b = UIButton(type: .custom)
            b.setTitle(e, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 30)
            b.frame = CGRect(x: CGFloat(i / perCol) * size, y: CGFloat(i % perCol) * size, width: size, height: size)
            b.addTarget(self, action: #selector(emojiChosen(_:)), for: .touchUpInside)
            scroll.addSubview(b)
        }
    }

    @objc private func emojiChosen(_ b: UIButton) {
        guard let e = b.title(for: .normal) else { return }
        insert(e)
        feedback()
        var r = store.defaults.stringArray(forKey: "recentEmoji") ?? []
        r.removeAll { $0 == e }; r.insert(e, at: 0)
        store.defaults.set(Array(r.prefix(16)), forKey: "recentEmoji")
    }

    // MARK: Suggestions toolbar

    static let emojiFor: [String: String] = [
        "love": "❤️", "happy": "😊", "lol": "😂", "haha": "😂", "fire": "🔥", "ok": "👍", "okay": "👍", "thanks": "🙏",
        "thank": "🙏", "sad": "😢", "party": "🎉", "congrats": "🎉", "congratulations": "🎉", "food": "🍲", "jollof": "🍛",
        "money": "💰", "car": "🚗", "home": "🏠", "sleep": "😴", "cool": "😎", "wow": "😮", "yes": "✅", "no": "❌",
        "birthday": "🎂", "pray": "🙏", "music": "🎵", "phone": "📱", "call": "📞", "time": "⏰", "angry": "😡",
        "kiss": "😘", "babe": "😍", "baby": "😍", "naija": "🇳🇬", "nigeria": "🇳🇬", "laugh": "😂", "cry": "😭", "strong": "💪"
    ]

    static let nextWords: [String: [String]] = [
        "i": ["am", "will", "have"], "thank": ["you", "God"], "thanks": ["so", "for"], "how": ["are", "is", "far"],
        "see": ["you", "it"], "good": ["morning", "night", "evening"], "i'm": ["going", "on", "coming"], "you": ["are", "can", "know"],
        "are": ["you", "we"], "what": ["is", "are", "time"], "on": ["my", "the"], "let": ["me", "us"], "let's": ["go", "meet"],
        "can": ["you", "I", "we"], "please": ["send", "call", "let"], "happy": ["birthday", "new", "for"], "good.": ["Thanks", "See"],
        "will": ["be", "call", "send"], "send": ["me", "it"], "call": ["me", "you"], "in": ["the", "a"], "of": ["the", "my"]
    ]

    private func currentWord() -> String {
        let before = proxy.documentContextBeforeInput ?? ""
        return String(before.reversed().prefix { $0.isLetter || $0 == "'" }.reversed())
    }

    private func scheduleSuggestions() {
        suggestionWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refreshToolbar() }
        suggestionWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: w)
    }

    private func chip(_ title: String, bold: Bool = false, color: UIColor? = nil, action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: bold ? .semibold : .regular)
        b.setTitleColor(color ?? textColor, for: .normal)
        b.backgroundColor = (color != nil) ? color!.withAlphaComponent(0.14) : keyColor.withAlphaComponent(dark ? 0.6 : 0.85)
        b.layer.cornerRadius = 15
        b.contentEdgeInsets = UIEdgeInsets(top: 5, left: 11, bottom: 5, right: 11)
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    private func refreshToolbar() {
        chipStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let vocab = store.vocabulary
        let before = proxy.documentContextBeforeInput ?? ""
        let word = currentWord()

        if let pending = store.pendingText {
            chipStack.addArrangedSubview(chip("📋 Paste dictation", bold: true, color: accent) { [weak self] in
                self?.insert(pending); self?.store.clearPending(); self?.refreshToolbar()
            })
        }
        if panel == .rewrite || panel == .snippets {
            chipStack.addArrangedSubview(chip("⌨️ Keys", bold: true) { [weak self] in self?.closePanel() })
        }
        if !word.isEmpty {
            let miss = engine.isMisspelled(word, vocabulary: vocab)
            for s in engine.suggestions(for: word, vocabulary: vocab) {
                chipStack.addArrangedSubview(chip(s, bold: miss, color: miss ? .systemRed : nil) { [weak self] in self?.replaceCurrentWord(with: s) })
            }
            if let e = KeyboardViewController.emojiFor[word.lowercased()] {
                chipStack.addArrangedSubview(chip(e) { [weak self] in self?.insert(" " + e) })
            }
        } else if let last = before.split(separator: " ").last.map({ String($0).lowercased() }), before.hasSuffix(" "),
                  let next = KeyboardViewController.nextWords[last] {
            for n in next { chipStack.addArrangedSubview(chip(n) { [weak self] in self?.insert(n + " ") }) }
        }
        // Grammar issue chip for the text so far (spelling handled by word chips).
        let sample = String(before.suffix(240))
        if sample.count > 3 {
            let issues = engine.check(sample, vocabulary: vocab, includePidgin: true, spelling: false)
                .filter { $0.replacement != nil && $0.kind != .punctuation }
            if let first = issues.first, let rep = first.replacement {
                let label = first.original.isEmpty ? "✓ add “\(rep)”" : "✓ \(first.original) → \(rep)"
                chipStack.addArrangedSubview(chip(label, bold: true, color: .systemGreen) { [weak self] in
                    guard let self = self else { return }
                    self.replaceContext(before: sample, with: self.engine.apply(first, to: sample))
                })
            }
            let fixable = engine.check(sample, vocabulary: vocab, includePidgin: true, spelling: false).filter { $0.replacement != nil }
            if fixable.count > 1 {
                chipStack.addArrangedSubview(chip("Fix all (\(fixable.count))", bold: true, color: .systemGreen) { [weak self] in self?.fixAll() })
            }
        }
        if chipStack.arrangedSubviews.isEmpty {
            chipStack.addArrangedSubview(chip("✨ Fix all") { [weak self] in self?.fixAll() })
            chipStack.addArrangedSubview(chip("🎭 Tone") { [weak self] in self?.toggleRewritePanel() })
            chipStack.addArrangedSubview(chip("⚡️ Snippets") { [weak self] in self?.toggleSnippets() })
            chipStack.addArrangedSubview(chip("😀") { [weak self] in self?.emojiTapped() })
        }
    }

    private func replaceCurrentWord(with s: String) {
        let w = currentWord()
        for _ in 0..<w.count { proxy.deleteBackward() }
        insert(s + " ")
        feedback()
        updateAutoShift()
    }

    /// Replaces the text right before the cursor (the last before.count characters).
    private func replaceContext(before old: String, with new: String) {
        undoText = old
        for _ in 0..<old.count { proxy.deleteBackward() }
        proxy.insertText(new)
        feedback()
        scheduleSuggestions()
    }

    private func fullText() -> (before: String, after: String) {
        (proxy.documentContextBeforeInput ?? "", proxy.documentContextAfterInput ?? "")
    }

    private func replaceAll(with new: String) {
        let (b, a) = fullText()
        if !a.isEmpty { proxy.adjustTextPosition(byCharacterOffset: a.count) }
        let old = b + a
        undoText = old
        // Wait one run-loop so the cursor move lands before deleting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self = self else { return }
            for _ in 0..<old.count { self.proxy.deleteBackward() }
            self.proxy.insertText(new)
            self.scheduleSuggestions()
        }
    }

    private func fixAll() {
        let (b, a) = fullText()
        let text = b + a
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { showToast("Type something first"); return }
        let fixed = engine.punctuate(engine.fixGrammar(text, vocabulary: store.vocabulary))
        if fixed == text { showToast("✅ Looks good — no issues found"); return }
        replaceAll(with: fixed)
        showToast("✨ Fixed spelling & grammar")
    }

    // MARK: Mic -> host app

    @objc private func micTapped() {
        feedback()
        guard let url = URL(string: "voicewriteai://dictate") else { return }
        if !hasFullAccess { showToast("Turn on Allow Full Access to dictate (Settings › Keyboards)") }
        openURL(url)
    }

    @discardableResult
    private func openURL(_ url: URL) -> Bool {
        let sel = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let r = responder {
            if r is UIApplication, r.responds(to: sel) {
                typealias OpenFn = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let fn = unsafeBitCast(r.method(for: sel), to: OpenFn.self)
                fn(r, sel, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = r.next
        }
        extensionContext?.open(url, completionHandler: nil)
        return false
    }

    private func checkPendingDictation() {
        guard let text = store.pendingText else { return }
        if store.autoInsert && store.pendingIsFresh {
            let before = proxy.documentContextBeforeInput ?? ""
            let sep = (before.isEmpty || before.hasSuffix(" ") || before.hasSuffix("\n")) ? "" : " "
            proxy.insertText(sep + text)
            store.clearPending()
            showToast("🎙️ Dictation inserted")
        }
    }

    // MARK: Panels

    @objc private func toggleRewritePanel() {
        feedback()
        if panel == .rewrite { closePanel(); return }
        panel = .rewrite
        buildRewritePanel()
    }

    private func toggleSnippets() {
        if panel == .snippets { closePanel(); return }
        panel = .snippets
        buildSnippetsPanel()
    }

    private func closePanel() {
        panel = .none
        panelArea.isHidden = true
        keyArea.isHidden = false
        panelArea.subviews.forEach { $0.removeFromSuperview() }
        refreshToolbar()
    }

    private func panelButton(_ title: String, icon: String?, tint: UIColor? = nil, action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(" " + title, for: .normal)
        if let icon = icon { b.setImage(UIImage(systemName: icon), for: .normal) }
        b.tintColor = tint ?? accent
        b.setTitleColor(textColor, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.backgroundColor = keyColor
        b.layer.cornerRadius = 10
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    private func preparePanel() -> UIStackView {
        panelArea.subviews.forEach { $0.removeFromSuperview() }
        panelArea.isHidden = false
        keyArea.isHidden = true
        let v = UIStackView()
        v.axis = .vertical; v.spacing = 6; v.distribution = .fillEqually
        v.translatesAutoresizingMaskIntoConstraints = false
        panelArea.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: panelArea.topAnchor, constant: 6),
            v.leadingAnchor.constraint(equalTo: panelArea.leadingAnchor, constant: 6),
            v.trailingAnchor.constraint(equalTo: panelArea.trailingAnchor, constant: -6),
            v.bottomAnchor.constraint(equalTo: panelArea.bottomAnchor, constant: -6)
        ])
        refreshToolbar()
        return v
    }

    private func hRow(_ views: [UIView]) -> UIStackView {
        let h = UIStackView(arrangedSubviews: views)
        h.axis = .horizontal; h.spacing = 6; h.distribution = .fillEqually
        return h
    }

    private func buildRewritePanel() {
        let v = preparePanel()
        let (b, a) = fullText()
        let text = proxy.selectedText ?? (b + a)
        let tone = engine.detectTone(text)
        let header = UILabel()
        header.font = .systemFont(ofSize: 13, weight: .medium)
        header.textColor = textColor
        header.textAlignment = .center
        header.numberOfLines = 2
        let mode = (store.aiConfigured && hasFullAccess) ? "AI booster on" : "on-device"
        header.text = text.isEmpty ? "Type or select text, then pick a rewrite (\(mode))" : "\(tone.summary) · \(mode)"
        v.addArrangedSubview(header)
        let styles = RewriteStyle.allCases
        var buttons: [UIButton] = styles.map { st in panelButton(st.rawValue, icon: st.icon) { [weak self] in self?.runRewrite(st) } }
        buttons.append(panelButton("Undo", icon: "arrow.uturn.backward", tint: .systemOrange) { [weak self] in self?.undoRewrite() })
        buttons.append(panelButton("Snippets", icon: "text.badge.plus", tint: .systemTeal) { [weak self] in self?.toggleSnippets() })
        buttons.append(panelButton("Paste", icon: "doc.on.clipboard", tint: .systemGray) { [weak self] in self?.pasteClipboard() })
        buttons.append(panelButton("Keys", icon: "keyboard", tint: .systemGray) { [weak self] in self?.closePanel() })
        var i = 0
        while i < buttons.count {
            v.addArrangedSubview(hRow(Array(buttons[i..<min(i + 3, buttons.count)])))
            i += 3
        }
    }

    private func runRewrite(_ style: RewriteStyle) {
        feedback()
        let selected = proxy.selectedText
        let (b, a) = fullText()
        var source = selected ?? (b + a)
        if style == .reply, hasFullAccess, source.trimmingCharacters(in: .whitespaces).isEmpty,
           let clip = UIPasteboard.general.string { source = clip }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast(style == .reply ? "Copy the message you want to reply to first" : "Type or select some text first")
            return
        }
        let useAI = store.aiConfigured && hasFullAccess
        showToast(useAI ? "✨ Rewriting with AI…" : "✨ Rewriting…")
        let apply: (String) -> Void = { [weak self] result in
            guard let self = self else { return }
            if style == .reply {
                self.undoText = nil
                let sep = (b + a).isEmpty ? "" : "\n"
                self.proxy.insertText(sep + result)
            } else if selected != nil {
                self.undoText = source
                self.proxy.insertText(result)
            } else {
                self.replaceAll(with: result)
            }
            self.store.addHistory(HistoryItem(kind: "Rewrite · " + style.rawValue, original: source, result: result))
            self.closePanel()
        }
        if useAI {
            Task {
                let r = await AIClient.rewrite(source, style: style)
                await MainActor.run { apply(r.text) }
            }
        } else {
            apply(engine.rewrite(source, style: style, vocabulary: store.vocabulary))
        }
    }

    private func undoRewrite() {
        guard let old = undoText else { showToast("Nothing to undo"); return }
        replaceAll(with: old)
        undoText = nil
        closePanel()
    }

    private func pasteClipboard() {
        guard hasFullAccess else { showToast("Paste needs Allow Full Access"); return }
        if let s = UIPasteboard.general.string { insert(s) } else { showToast("Clipboard is empty") }
        closePanel()
    }

    private func buildSnippetsPanel() {
        let v = preparePanel()
        v.distribution = .fill
        let scroll = UIScrollView()
        let list = UIStackView()
        list.axis = .vertical; list.spacing = 6
        list.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor)
        ])
        let snippets = store.snippets
        if snippets.isEmpty {
            let l = UILabel(); l.text = "Add snippets in the VoiceWrite AI app › Dictionary"; l.textColor = textColor; l.textAlignment = .center
            list.addArrangedSubview(l)
        }
        for sn in snippets {
            let b = panelButton("\(sn.trigger)  →  \(sn.expansion.replacingOccurrences(of: "\n", with: " "))", icon: "text.insert")
            b.contentHorizontalAlignment = .leading
            b.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            b.heightAnchor.constraint(equalToConstant: 40).isActive = true
            b.addAction(UIAction { [weak self] _ in self?.insert(sn.expansion); self?.closePanel() }, for: .touchUpInside)
            list.addArrangedSubview(b)
        }
        v.addArrangedSubview(scroll)
        let back = hRow([panelButton("Paste", icon: "doc.on.clipboard", tint: .systemGray) { [weak self] in self?.pasteClipboard() },
                         panelButton("Keys", icon: "keyboard", tint: .systemGray) { [weak self] in self?.closePanel() }])
        back.heightAnchor.constraint(equalToConstant: 40).isActive = true
        v.addArrangedSubview(back)
    }
}
