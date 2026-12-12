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
    enum Panel { case none, reply, improve, tones, snippets }
    enum LiveStatus { case idle, listening, paused }

    private let store = SharedStore.shared
    private let engine = WritingEngine.shared
    private let bridge = LiveBridge.shared

    private var mode: Mode = .letters
    private var panel: Panel = .none
    private var shift = true
    private var capsLock = false
    private var lastShiftTap = Date.distantPast
    private var lastSpaceTap = Date.distantPast

    // Chrome
    private let actionBar = UIStackView()
    private let micButton = UIButton(type: .system)
    private let chipScroll = UIScrollView()
    private let chipStack = UIStackView()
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
    private var accentBaseInserted = false
    private var suggestionWork: DispatchWorkItem?
    private lazy var haptic = UIImpactFeedbackGenerator(style: .light)
    private var lastAutocorrect: (original: String, replacement: String)?
    private var replyCategory = 0

    // Live voice typing
    private var liveTimer: Timer?
    private var liveUtterance: Int64 = 0
    private var liveAbandoned: Int64 = 0
    private var insertedLive = ""
    private var liveStatus: LiveStatus = .idle
    private var lastConsumed: Int64 {
        get { Int64(UserDefaults.standard.double(forKey: "vw.lastConsumedFinal")) }
        set { UserDefaults.standard.set(Double(newValue), forKey: "vw.lastConsumedFinal") }
    }
    private var lastPasteChange: Int {
        get { UserDefaults.standard.integer(forKey: "vw.lastPasteChange") }
        set { UserDefaults.standard.set(newValue, forKey: "vw.lastPasteChange") }
    }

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
        bridge.observe(LiveBridge.transcriptUpdated) { [weak self] in self?.pollLive() }
        haptic.prepare()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateHeight()
        checkPendingDictation()
        updateAutoShift()
        startLiveTimer()
        refreshToolbar()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Anything you said while the keyboard was hidden gets typed now.
        pollLive()
        // Keys respond instantly: don't let the system delay touches near screen edges.
        var v: UIView? = view
        while let cur = v {
            cur.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
            v = cur.superview
        }
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        liveTimer?.invalidate(); liveTimer = nil
        // An utterance half-typed here must not be re-typed in another app.
        if liveUtterance != 0 { liveAbandoned = liveUtterance; lastConsumed = max(lastConsumed, liveUtterance) }
        liveUtterance = 0; insertedLive = ""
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
            self?.checkPendingDictation(); self?.pollLive(); self?.refreshToolbar()
        }
    }

    private var isLandscape: Bool {
        let s = UIScreen.main.bounds.size
        return s.width > s.height
    }

    private func updateHeight() {
        let h: CGFloat = isLandscape ? 230 : 300
        if let c = heightConstraint { c.constant = h } else {
            let c = view.heightAnchor.constraint(equalToConstant: h)
            c.priority = UILayoutPriority(999)
            c.isActive = true
            heightConstraint = c
        }
    }

    // MARK: Chrome

    private func barButton(_ title: String, _ icon: String, _ action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)), for: .normal)
        b.setTitle(" " + title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.tintColor = accent
        b.setTitleColor(accent, for: .normal)
        b.backgroundColor = accent.withAlphaComponent(0.12)
        b.layer.cornerRadius = 15
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    private func buildChrome() {
        view.backgroundColor = bgColor
        [actionBar, chipScroll, keyArea, panelArea, toast].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; view.addSubview($0) }
        panelArea.isHidden = true

        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        micButton.tintColor = .white
        micButton.backgroundColor = accent
        micButton.layer.cornerRadius = 16
        micButton.addTarget(self, action: #selector(micTapped), for: .touchUpInside)
        micButton.accessibilityLabel = "Dictate with VoiceWrite AI"
        micButton.widthAnchor.constraint(equalToConstant: 44).isActive = true

        let emojiB = UIButton(type: .system)
        emojiB.setImage(UIImage(systemName: "face.smiling"), for: .normal)
        emojiB.tintColor = textColor
        emojiB.addTarget(self, action: #selector(emojiTapped), for: .touchUpInside)
        emojiB.widthAnchor.constraint(equalToConstant: 30).isActive = true

        actionBar.axis = .horizontal
        actionBar.spacing = 6
        actionBar.distribution = .fill
        actionBar.alignment = .fill
        let reply = barButton("Reply", "arrowshape.turn.up.left.fill", #selector(replyTapped))
        let improve = barButton("Improve", "wand.and.stars", #selector(improveTapped))
        let tones = barButton("Tones", "theatermasks.fill", #selector(tonesTapped))
        [micButton, reply, improve, tones, emojiB].forEach { actionBar.addArrangedSubview($0) }
        reply.widthAnchor.constraint(equalTo: improve.widthAnchor).isActive = true
        tones.widthAnchor.constraint(equalTo: improve.widthAnchor).isActive = true

        chipStack.axis = .horizontal
        chipStack.spacing = 6
        chipStack.alignment = .center
        chipScroll.showsHorizontalScrollIndicator = false
        chipScroll.addSubview(chipStack)
        chipStack.translatesAutoresizingMaskIntoConstraints = false

        toast.textAlignment = .center
        toast.font = .systemFont(ofSize: 13, weight: .semibold)
        toast.textColor = .white
        toast.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        toast.layer.cornerRadius = 10
        toast.clipsToBounds = true
        toast.alpha = 0
        toast.numberOfLines = 2

        NSLayoutConstraint.activate([
            actionBar.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            actionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            actionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            actionBar.heightAnchor.constraint(equalToConstant: 32),
            chipScroll.topAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: 2),
            chipScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            chipScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            chipScroll.heightAnchor.constraint(equalToConstant: 38),
            chipStack.leadingAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.leadingAnchor),
            chipStack.trailingAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.trailingAnchor),
            chipStack.topAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.topAnchor),
            chipStack.bottomAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.bottomAnchor),
            chipStack.heightAnchor.constraint(equalTo: chipScroll.frameLayoutGuide.heightAnchor),
            keyArea.topAnchor.constraint(equalTo: chipScroll.bottomAnchor),
            keyArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panelArea.topAnchor.constraint(equalTo: chipScroll.bottomAnchor),
            panelArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panelArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panelArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.topAnchor.constraint(equalTo: chipScroll.bottomAnchor, constant: 6),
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
        toast.layer.removeAllAnimations()
        UIView.animate(withDuration: 0.2) { self.toast.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: 2.0, options: [.beginFromCurrentState], animations: { self.toast.alpha = 0 })
    }

    private func feedback() {
        if store.haptics { haptic.impactOccurred(intensity: 0.6); haptic.prepare() }
        if store.keyClicks { AudioServicesPlaySystemSound(1104) }
    }

    // MARK: Layouts (QWERTY / 123 / #+=)

    private func letters(_ s: String) -> [KeySpec] { s.map { KeySpec(.char(String($0))) } }

    private func layoutRows() -> [[KeySpec]] {
        var bottom: [KeySpec] = [KeySpec(mode == .letters ? .numbers : .abc, 1.3)]
        if needsInputModeSwitchKey { bottom.append(KeySpec(.globe, 1.1)) }
        bottom.append(KeySpec(.mic, 1.1))
        bottom.append(KeySpec(.space, needsInputModeSwitchKey ? 4.4 : 5.5))
        bottom.append(KeySpec(.ret, 2.1))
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
                return [letters("1234567890"), letters("-/:;()$&@\""), third, bottom]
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
                keyButtons[i].layer.shadowPath = UIBezierPath(roundedRect: keyButtons[i].bounds, cornerRadius: 6).cgPath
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
        b.isExclusiveTouch = false
        switch b.kind {
        case .char(let c):
            b.setTitle(c, for: .normal)
            // Fire on touch-down for instant typing.
            b.addTarget(self, action: #selector(charTapped(_:)), for: .touchDown)
            if KeyboardViewController.accents[c] != nil {
                let lp = UILongPressGestureRecognizer(target: self, action: #selector(accentLongPress(_:)))
                lp.minimumPressDuration = 0.45
                lp.cancelsTouchesInView = false
                b.addGestureRecognizer(lp)
            }
        case .shift:
            b.isSpecial = true
            b.addTarget(self, action: #selector(shiftTapped), for: .touchDown)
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
            b.setImage(UIImage(systemName: "mic.fill"), for: .normal)
            b.addTarget(self, action: #selector(micTapped), for: .touchUpInside)
        case .abc:
            b.isSpecial = true; b.setTitle("ABC", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16)
            b.addTarget(self, action: #selector(abcTapped), for: .touchDown)
        case .numbers:
            b.isSpecial = true; b.setTitle("123", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16)
            b.addTarget(self, action: #selector(numbersTapped), for: .touchDown)
        case .symbols:
            b.isSpecial = true; b.setTitle("#+=", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16)
            b.addTarget(self, action: #selector(symbolsTapped), for: .touchDown)
        case .space:
            b.setTitle("space", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16)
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
        if b.kind == .shift && (shift || capsLock) { bg = .white }
        if b.kind == .mic && liveStatus == .listening { bg = .systemRed }
        b.backgroundColor = bg
        b.tintColor = (b.kind == .shift && (shift || capsLock)) ? .black : (b.kind == .mic && liveStatus == .listening ? .white : textColor)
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
        proxy.insertText(c)   // insert first, feedback after: lowest latency
        feedback()
        lastAutocorrect = nil
        accentBaseInserted = true
        if mode == .letters && shift && !capsLock { shift = false; updateShiftLabels() }
        if mode != .letters && c == "'" { mode = .letters; rebuildKeys() }
        scheduleSuggestions()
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
        // Backspace right after an autocorrect restores what you typed.
        if let ac = lastAutocorrect, (proxy.documentContextBeforeInput ?? "").hasSuffix(ac.replacement + " ") {
            for _ in 0..<(ac.replacement.count + 1) { proxy.deleteBackward() }
            proxy.insertText(ac.original)
            lastAutocorrect = nil
            feedback()
            return
        }
        lastAutocorrect = nil
        proxy.deleteBackward()
        feedback()
        deleteStart = Date()
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                if Date().timeIntervalSince(self.deleteStart) > 1.6 { self.deleteWord() } else { self.proxy.deleteBackward() }
            }
        }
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

    /// Autocorrect obvious typos when space is pressed.
    private func autocorrectCurrentWord() {
        let word = currentWord()
        guard word.count >= 3, !word.contains("'"), word.rangeOfCharacter(from: .decimalDigits) == nil else { return }
        let vocab = store.vocabulary
        guard engine.isMisspelled(word, vocabulary: vocab) else { return }
        // Skip names mid-sentence (capitalised, not at sentence start)
        let before = proxy.documentContextBeforeInput ?? ""
        let pre = before.dropLast(word.count).trimmingCharacters(in: .whitespaces)
        if word.first?.isUppercase == true, !(pre.isEmpty || pre.hasSuffix(".") || pre.hasSuffix("!") || pre.hasSuffix("?")) { return }
        let guesses = engine.suggestions(for: word, vocabulary: vocab)
        guard let g = guesses.first(where: { $0.lowercased().first == word.lowercased().first && abs($0.count - word.count) <= 2 && !$0.contains(" ") }) else { return }
        let fixed = RX.matchCase(word, g)
        for _ in 0..<word.count { proxy.deleteBackward() }
        proxy.insertText(fixed)
        lastAutocorrect = (word, fixed)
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
        if store.doubleSpacePeriod, now.timeIntervalSince(lastSpaceTap) < 0.4, before.hasSuffix(" "),
           let prev = before.dropLast().last, prev.isLetter || prev.isNumber {
            proxy.deleteBackward()
            insert(". ")
            lastSpaceTap = .distantPast
            lastAutocorrect = nil
        } else {
            let keepAC = lastAutocorrect
            lastAutocorrect = nil
            if mode == .letters { autocorrectCurrentWord() }
            _ = keepAC
            insert(" ")
            lastSpaceTap = now
        }
        if mode != .letters { mode = .letters; rebuildKeys() }
        updateAutoShift()
    }

    @objc private func spacePan(_ g: UIPanGestureRecognizer) {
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
        lastAutocorrect = nil
        insert("\n")
        updateAutoShift()
    }

    @objc private func numbersTapped() { feedback(); mode = .numbers; rebuildKeys() }
    @objc private func symbolsTapped() { feedback(); mode = .symbols; rebuildKeys() }
    @objc private func abcTapped() { feedback(); mode = .letters; rebuildKeys(); updateAutoShift() }
    @objc private func emojiTapped() {
        feedback(); closePanel()
        mode = (mode == .emoji) ? .letters : .emoji
        rebuildKeys()
    }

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
        let up = shift || capsLock || ((proxy.documentContextBeforeInput ?? "").last.map { String($0) } == c.uppercased())
        dismissAccentPopup()
        accentBaseInserted = true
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
            if accentBaseInserted { proxy.deleteBackward() } // replace the base letter typed on touch-down
            insert(c)
        }
        dismissAccentPopup()
    }

    private func dismissAccentPopup() { accentPopup?.removeFromSuperview(); accentPopup = nil }

    // MARK: Emoji

    static let emojiList: [String] = Array("😀😃😄😁😆😅😂🤣🥲😊😇🙂😉😌😍🥰😘😗😙😚😋😛😝😜🤪🤨🧐🤓😎🥳😏😒😞😔😟😕🙁😣😖😫😩🥺😢😭😤😠😡🤬🤯😳🥵🥶😱😨😰😥😓🤗🤔🤭🤫🤥😶😐😑😬🙄😯😦😧😮😲🥱😴🤤😪😵🤐🥴🤢🤮🤧😷🤒🤕🤑🤠😈👿💩🤡👻💀👽🤖🎃😺😸😹😻❤️🧡💛💚💙💜🖤🤍🤎💔❣️💕💞💓💗💖💘💝💋🌹👍👎👊✊🤛🤜👏🙌👐🤲🤝🙏✌️🤞🤟🤘👌🤌👈👉👆👇☝️✋🤚🖐🖖👋🤙💪🦾🔥✨🌟⭐️💯✅❌⚡️🎉🎊🎁🎂🍾🥂🍻🍲🍛🍗🍕🍔🍟🌶🍌🍍⚽️🏀🎵🎶📱💻📞⏰💰💵💸🏠🚗✈️🌍🇳🇬🇺🇸🇬🇧").map(String.init)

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
        space.titleLabel?.font = .systemFont(ofSize: 15); space.addTarget(self, action: #selector(charTapped(_:)), for: .touchDown); styleKey(space)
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

    // MARK: Suggestions bar

    static let emojiFor: [String: String] = [
        "love": "❤️", "happy": "😊", "lol": "😂", "haha": "😂", "fire": "🔥", "ok": "👍", "okay": "👍", "thanks": "🙏",
        "thank": "🙏", "sad": "😢", "party": "🎉", "congrats": "🎉", "congratulations": "🎉", "food": "🍲", "jollof": "🍛",
        "money": "💰", "car": "🚗", "home": "🏠", "sleep": "😴", "cool": "😎", "wow": "😮", "yes": "✅", "no": "❌",
        "birthday": "🎂", "pray": "🙏", "music": "🎵", "phone": "📱", "call": "📞", "time": "⏰", "angry": "😡",
        "kiss": "😘", "babe": "😍", "baby": "😍", "naija": "🇳🇬", "nigeria": "🇳🇬", "laugh": "😂", "cry": "😭", "strong": "💪", "miss": "🥺"
    ]

    static let nextWords: [String: [String]] = [
        "i": ["am", "will", "love"], "thank": ["you", "God"], "thanks": ["so", "for"], "how": ["are", "is", "far"],
        "see": ["you", "it"], "good": ["morning", "night", "evening"], "i'm": ["going", "on", "coming"], "you": ["are", "can", "know"],
        "are": ["you", "we"], "what": ["is", "are", "time"], "on": ["my", "the"], "let": ["me", "us"], "let's": ["go", "meet"],
        "can": ["you", "I", "we"], "please": ["send", "call", "let"], "happy": ["birthday", "new", "for"],
        "will": ["be", "call", "send"], "send": ["me", "it"], "call": ["me", "you"], "in": ["the", "a"], "of": ["the", "my"],
        "love": ["you", "it"], "miss": ["you"], "my": ["love", "dear"]
    ]

    private func currentWord() -> String {
        let before = proxy.documentContextBeforeInput ?? ""
        return String(before.reversed().prefix { $0.isLetter || $0 == "'" }.reversed())
    }

    private func scheduleSuggestions() {
        suggestionWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refreshToolbar() }
        suggestionWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: w)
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

        // Live voice status pill
        if !hasFullAccess {
            chipStack.addArrangedSubview(chip("⚠️ Turn on Allow Full Access in iPhone Settings", bold: true, color: .systemOrange) { [weak self] in
                self?.showToast("Settings › General › Keyboard › Keyboards › VoiceWrite AI › Allow Full Access")
            })
        }
        switch liveStatus {
        case .listening:
            let pill = chip("🔴 Listening… (Tap to stop)", bold: true, color: .systemRed) { [weak self] in self?.micTapped() }
            chipStack.addArrangedSubview(pill)
            UIView.animate(withDuration: 0.7, delay: 0, options: [.autoreverse, .repeat, .allowUserInteraction], animations: { pill.alpha = 0.55 })
        case .paused:
            chipStack.addArrangedSubview(chip("🟢 Mic Ready — tap to talk", bold: true, color: .systemGreen) { [weak self] in self?.micTapped() })
            chipStack.addArrangedSubview(chip("⏹ End mic", color: .systemGray) { [weak self] in self?.endBackgroundMic() })
        case .idle: break
        }
        if let pending = store.pendingText {
            chipStack.addArrangedSubview(chip("📋 Paste dictation", bold: true, color: accent) { [weak self] in
                self?.insert(pending); self?.store.clearPending(); self?.refreshToolbar()
            })
        }
        if panel != .none {
            chipStack.addArrangedSubview(chip("⌨️ Keys", bold: true) { [weak self] in self?.closePanel() })
        }
        if !word.isEmpty {
            let miss = engine.isMisspelled(word, vocabulary: vocab)
            if !miss { chipStack.addArrangedSubview(chip("“\(word)”") { [weak self] in self?.replaceCurrentWord(with: word) }) }
            for s in engine.suggestions(for: word, vocabulary: vocab) {
                chipStack.addArrangedSubview(chip(s, bold: miss, color: miss ? .systemBlue : nil) { [weak self] in self?.replaceCurrentWord(with: s) })
            }
            if let e = KeyboardViewController.emojiFor[word.lowercased()] {
                chipStack.addArrangedSubview(chip(e) { [weak self] in self?.insert(" " + e) })
            }
        } else if let last = before.split(separator: " ").last.map({ String($0).lowercased() }), before.hasSuffix(" "),
                  let next = KeyboardViewController.nextWords[last] {
            for n in next { chipStack.addArrangedSubview(chip(n) { [weak self] in self?.insert(n + " ") }) }
        }
        let sample = String(before.suffix(240))
        if sample.count > 3 && liveStatus != .listening {
            let all = engine.check(sample, vocabulary: vocab, includePidgin: true, spelling: false).filter { $0.replacement != nil }
            if let first = all.first(where: { $0.kind != .punctuation }), let rep = first.replacement {
                let label = first.original.isEmpty ? "✓ add “\(rep)”" : "✓ \(first.original) → \(rep)"
                chipStack.addArrangedSubview(chip(label, bold: true, color: .systemGreen) { [weak self] in
                    guard let self = self else { return }
                    self.replaceContext(before: sample, with: self.engine.apply(first, to: sample))
                })
            }
            if all.count > 1 {
                chipStack.addArrangedSubview(chip("Fix all (\(all.count))", bold: true, color: .systemGreen) { [weak self] in self?.fixAll() })
            }
        }
        if chipStack.arrangedSubviews.isEmpty {
            chipStack.addArrangedSubview(chip("🎙 Tap Mic to dictate", color: accent) { [weak self] in self?.micTapped() })
            chipStack.addArrangedSubview(chip("⚡️ Snippets") { [weak self] in self?.openPanel(.snippets) })
            chipStack.addArrangedSubview(chip("📋 Paste") { [weak self] in self?.pasteClipboard() })
        }
    }

    private func replaceCurrentWord(with s: String) {
        let w = currentWord()
        for _ in 0..<w.count { proxy.deleteBackward() }
        insert(s + " ")
        feedback()
        updateAutoShift()
    }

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

    // MARK: Mic & live voice typing

    private static let serverBase = "http://127.0.0.1:47821"
    private lazy var localSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 0.6
        c.timeoutIntervalForResource = 1.0
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: c)
    }()
    private var serverState: LiveState?
    private var serverStateAt = Date.distantPast
    private var statusInFlight = false
    private var lastStatusRequest = Date.distantPast

    /// Calls the background mic server in the VoiceWrite AI app over localhost. Completion runs on main.
    private func local(_ method: String, _ path: String, timeout: TimeInterval = 0.45, _ done: @escaping ([String: Any]?) -> Void) {
        guard let url = URL(string: KeyboardViewController.serverBase + path) else { done(nil); return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        localSession.dataTask(with: req) { data, _, _ in
            let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async { done(j) }
        }.resume()
    }

    private func liveState(from j: [String: Any]) -> LiveState {
        var s = LiveState()
        s.sessionAlive = (j["warm"] as? Bool) ?? false
        s.isListening = (j["listening"] as? Bool) ?? false
        s.utteranceId = Int64((j["utteranceId"] as? String) ?? "") ?? 0
        s.partial = (j["partial"] as? String) ?? ""
        s.heartbeat = (j["heartbeat"] as? Double) ?? Date().timeIntervalSince1970
        if let fin = j["finalized"] as? [[String: Any]] {
            s.finals = fin.compactMap { d in
                guard let id = Int64((d["id"] as? String) ?? ""), let t = d["text"] as? String else { return nil }
                return LiveFinal(id: id, text: t, ts: (d["ts"] as? Double) ?? Date().timeIntervalSince1970)
            }
        }
        return s
    }

    private var serverFresh: Bool { serverState != nil && Date().timeIntervalSince(serverStateAt) < 2.5 }

    @objc private func micTapped() {
        feedback()
        if !hasFullAccess {
            showToast("Turn on Allow Full Access: Settings › General › Keyboard › Keyboards › VoiceWrite AI")
        }
        // 1) Localhost bridge: toggle the background mic without leaving this app.
        local("POST", "/toggle", timeout: 0.8) { [weak self] j in
            guard let self = self else { return }
            if let j = j {
                let st = self.liveState(from: j)
                self.serverState = st; self.serverStateAt = Date()
                if st.isListening {
                    self.showToast("🔴 Listening — talk, it types right here")
                    self.setLiveStatus(.listening)
                } else if st.sessionAlive {
                    self.showToast("⏸ Mic paused — tap Mic to continue")
                    self.setLiveStatus(.paused)
                } else {
                    self.wakeHostApp() // server answered but could not start the mic from the background
                }
                return
            }
            // 2) App Group bridge (if the signer kept it).
            if let st = self.bridge.read(), st.heartbeatFresh {
                self.bridge.post(LiveBridge.toggleListening)
                self.showToast(st.isListening ? "⏸ Paused" : "🎙 Listening — keep talking")
                self.setLiveStatus(st.isListening ? .paused : .listening)
                return
            }
            // 3) No background mic yet: open the app once to switch it on.
            self.wakeHostApp()
        }
    }

    private func wakeHostApp() {
        guard let url = URL(string: "voicewriteai://dictate?live=1") else { return }
        showToast("Turning the mic on… then tap ◀ at top-left to come back")
        openURL(url)
    }

    private func toggleLiveFromKeyboard() { micTapped() }

    private func endBackgroundMic() {
        local("POST", "/end") { [weak self] j in
            if j == nil { self?.bridge.sendCommand("stop") }
            self?.setLiveStatus(.idle)
            self?.showToast("Background mic turned off")
        }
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
        let legacy = NSSelectorFromString("openURL:")
        responder = self
        while let r = responder {
            if r is UIApplication, r.responds(to: legacy) { r.perform(legacy, with: url); return true }
            responder = r.next
        }
        extensionContext?.open(url, completionHandler: nil)
        return false
    }

    private func startLiveTimer() {
        liveTimer?.invalidate()
        lastStatusRequest = .distantPast
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.liveTick() }
        RunLoop.main.add(t, forMode: .common)
        liveTimer = t
        liveTick()
    }

    /// Poll localhost every 0.25 s while listening (1 s when idle); App Group file as backup.
    private func liveTick() {
        let interval: TimeInterval = liveStatus == .listening ? 0.25 : 1.0
        if hasFullAccess, !statusInFlight, Date().timeIntervalSince(lastStatusRequest) >= interval {
            statusInFlight = true
            lastStatusRequest = Date()
            local("GET", "/status", timeout: 0.4) { [weak self] j in
                guard let self = self else { return }
                self.statusInFlight = false
                if let j = j {
                    let st = self.liveState(from: j)
                    self.serverState = st; self.serverStateAt = Date()
                    self.processLive(st, fromServer: true)
                }
            }
        }
        if !serverFresh { pollLive() }
    }

    private func setLiveStatus(_ s: LiveStatus) {
        guard s != liveStatus else { return }
        liveStatus = s
        styleMic()
        refreshToolbar()
    }

    private func styleMic() {
        let listening = liveStatus == .listening
        micButton.backgroundColor = listening ? .systemRed : (liveStatus == .paused ? .systemGreen : accent)
        micButton.setImage(UIImage(systemName: listening ? "stop.fill" : "mic.fill"), for: .normal)
        for b in keyButtons where b.kind == .mic { styleKey(b) }
    }

    private func separatorNeeded() -> String {
        let before = proxy.documentContextBeforeInput ?? ""
        guard let last = before.last else { return "" }
        return (last == " " || last == "\n") ? "" : " "
    }

    /// Types target by changing only what differs from what we already typed.
    private func applyLive(_ target: String) -> Bool {
        let before = proxy.documentContextBeforeInput ?? ""
        if !insertedLive.isEmpty {
            let expected = before.count >= insertedLive.count ? insertedLive : String(insertedLive.suffix(before.count))
            if before.isEmpty || !before.hasSuffix(expected) { return false }
        }
        let old = Array(insertedLive), new = Array(target)
        var i = 0
        while i < old.count && i < new.count && old[i] == new[i] { i += 1 }
        for _ in 0..<(old.count - i) { proxy.deleteBackward() }
        if i < new.count { proxy.insertText(String(new[i...])) }
        insertedLive = target
        return true
    }

    private var liveSep = ""

    /// App Group path (Darwin notification / file).
    private func pollLive() {
        guard let st = bridge.read() else {
            clipboardFallback()
            if !serverFresh && liveStatus != .idle { setLiveStatus(.idle) }
            return
        }
        processLive(st, fromServer: false)
    }

    private func processLive(_ st: LiveState, fromServer: Bool) {
        let now = Date().timeIntervalSince1970
        var typed = false
        var acked: Int64 = 0
        for f in st.finals.sorted(by: { $0.id < $1.id }) {
            if f.id <= lastConsumed { acked = max(acked, f.id); continue }
            lastConsumed = f.id
            acked = max(acked, f.id)
            if now - f.ts > 300 || f.id == liveAbandoned { continue }
            if f.id == liveUtterance && !insertedLive.isEmpty {
                if !applyLive(liveSep + f.text) { proxy.insertText(separatorNeeded() + f.text) }
            } else {
                proxy.insertText(separatorNeeded() + f.text)
            }
            liveUtterance = 0; insertedLive = ""
            typed = true
        }
        if fromServer && acked > 0 { local("POST", "/ack?id=\(acked)") { _ in } }
        if st.isListening, st.heartbeatFresh, st.utteranceId > lastConsumed, st.utteranceId != liveAbandoned,
           !st.partial.trimmingCharacters(in: .whitespaces).isEmpty {
            if liveUtterance != st.utteranceId {
                liveUtterance = st.utteranceId
                insertedLive = ""
                liveSep = separatorNeeded()
            }
            if applyLive(liveSep + st.partial) { typed = true } else { liveAbandoned = st.utteranceId; insertedLive = "" }
        }
        let newStatus: LiveStatus = !st.heartbeatFresh ? .idle : (st.isListening ? .listening : (st.sessionAlive ? .paused : .idle))
        if newStatus != liveStatus { setLiveStatus(newStatus) }
        else if typed && liveStatus != .listening { scheduleSuggestions() }
        if typed { updateAutoShift() }
    }

    /// If the signer stripped the App Group, the app mirrors finished sentences to the clipboard with a marker.
    private func clipboardFallback() {
        guard !bridge.available, !serverFresh, hasFullAccess else { return }
        let pb = UIPasteboard.general
        let cc = pb.changeCount
        guard cc != lastPasteChange else { return }
        lastPasteChange = cc
        guard pb.contains(pasteboardTypes: [LiveBridge.pasteMarker]),
              let d = pb.data(forPasteboardType: LiveBridge.pasteMarker),
              let ts = Double(String(decoding: d, as: UTF8.self)),
              Date().timeIntervalSince1970 - ts < 300,
              let text = pb.string, !text.isEmpty else { return }
        proxy.insertText(separatorNeeded() + text)
    }

    private func checkPendingDictation() {
        guard let text = store.pendingText else { return }
        if store.autoInsert && store.pendingIsFresh {
            proxy.insertText(separatorNeeded() + text)
            store.clearPending()
            showToast("🎙️ Dictation inserted")
        }
    }

    // MARK: Panels (Reply / Improve / Tones / Snippets)

    @objc private func replyTapped() { feedback(); openPanel(.reply) }
    @objc private func improveTapped() { feedback(); openPanel(.improve) }
    @objc private func tonesTapped() { feedback(); openPanel(.tones) }

    private func openPanel(_ p: Panel) {
        if panel == p { closePanel(); return }
        if mode == .emoji { mode = .letters; rebuildKeys() }
        panel = p
        switch p {
        case .reply: buildReplyPanel()
        case .improve: buildStylePanel(title: "✨ Improve what you typed or dictated", styles: RewriteStyle.improveOptions)
        case .tones: buildStylePanel(title: "🎭 Change the tone", styles: RewriteStyle.tones)
        case .snippets: buildSnippetsPanel()
        case .none: closePanel()
        }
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
        b.titleLabel?.minimumScaleFactor = 0.7
        b.backgroundColor = keyColor
        b.layer.cornerRadius = 10
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    /// A scrolling vertical panel; returns the content stack.
    private func preparePanel() -> UIStackView {
        panelArea.subviews.forEach { $0.removeFromSuperview() }
        panelArea.isHidden = false
        keyArea.isHidden = true
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        panelArea.addSubview(scroll)
        let v = UIStackView()
        v.axis = .vertical; v.spacing = 6
        v.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(v)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: panelArea.topAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: panelArea.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: panelArea.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: panelArea.bottomAnchor, constant: -4),
            v.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            v.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor)
        ])
        refreshToolbar()
        return v
    }

    private func hRow(_ views: [UIView], height: CGFloat = 40) -> UIStackView {
        let h = UIStackView(arrangedSubviews: views)
        h.axis = .horizontal; h.spacing = 6; h.distribution = .fillEqually
        h.heightAnchor.constraint(equalToConstant: height).isActive = true
        return h
    }

    private func label(_ text: String) -> UILabel {
        let l = UILabel()
        l.font = .systemFont(ofSize: 13, weight: .medium)
        l.textColor = textColor
        l.textAlignment = .center
        l.numberOfLines = 2
        l.text = text
        return l
    }

    private func buildStylePanel(title: String, styles: [RewriteStyle]) {
        let v = preparePanel()
        let (b, a) = fullText()
        let text = proxy.selectedText ?? (b + a)
        let engineMode = (store.aiConfigured && hasFullAccess) ? "AI booster" : "on-device"
        let tone = engine.detectTone(text)
        v.addArrangedSubview(label(text.isEmpty ? "\(title) · type or dictate first (\(engineMode))" : "\(title) · \(tone.summary) · \(engineMode)"))
        var buttons: [UIView] = styles.map { st in panelButton(st.rawValue, icon: st.icon) { [weak self] in self?.runRewrite(st) } }
        buttons.append(panelButton("Undo", icon: "arrow.uturn.backward", tint: .systemOrange) { [weak self] in self?.undoRewrite() })
        if buttons.count % 2 == 1 { buttons.append(panelButton("Keys", icon: "keyboard", tint: .systemGray) { [weak self] in self?.closePanel() }) }
        var i = 0
        while i < buttons.count {
            v.addArrangedSubview(hRow(Array(buttons[i..<min(i + 2, buttons.count)])))
            i += 2
        }
    }

    private func replyContext() -> String {
        let (b, a) = fullText()
        let field = (b + a).trimmingCharacters(in: .whitespacesAndNewlines)
        if !field.isEmpty { return field }
        if hasFullAccess, UIPasteboard.general.hasStrings, let clip = UIPasteboard.general.string { return clip }
        return ""
    }

    private func insertReply(_ r: String) {
        proxy.insertText(separatorNeeded() + r)
        feedback()
        store.addHistory(HistoryItem(kind: "Smart reply", original: "", result: r))
        closePanel()
    }

    private func buildReplyPanel() {
        let v = preparePanel()
        // Category chips
        let cats = UIScrollView()
        cats.showsHorizontalScrollIndicator = false
        let catStack = UIStackView()
        catStack.axis = .horizontal; catStack.spacing = 6
        catStack.translatesAutoresizingMaskIntoConstraints = false
        cats.addSubview(catStack)
        NSLayoutConstraint.activate([
            catStack.leadingAnchor.constraint(equalTo: cats.contentLayoutGuide.leadingAnchor),
            catStack.trailingAnchor.constraint(equalTo: cats.contentLayoutGuide.trailingAnchor),
            catStack.topAnchor.constraint(equalTo: cats.contentLayoutGuide.topAnchor),
            catStack.bottomAnchor.constraint(equalTo: cats.contentLayoutGuide.bottomAnchor),
            catStack.heightAnchor.constraint(equalTo: cats.frameLayoutGuide.heightAnchor)
        ])
        cats.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let names = ["For this message"] + SmartReplies.categories.map { $0.emoji + " " + $0.name }
        for (i, n) in names.enumerated() {
            catStack.addArrangedSubview(chip(n, bold: i == replyCategory, color: i == replyCategory ? accent : nil) { [weak self] in
                self?.replyCategory = i
                self?.panel = .none
                self?.openPanel(.reply)
            })
        }
        v.addArrangedSubview(cats)
        var replies: [String]
        if replyCategory == 0 {
            let ctx = replyContext()
            replies = ctx.isEmpty ? ["Copy the message you want to reply to, then come back here."] : SmartReplies.contextual(to: ctx)
            if !ctx.isEmpty {
                let ai = (store.aiConfigured && hasFullAccess)
                let gen = panelButton(ai ? "Write a reply with AI" : "Write a reply", icon: "sparkles") { [weak self] in self?.runRewrite(.reply) }
                gen.heightAnchor.constraint(equalToConstant: 40).isActive = true
                v.addArrangedSubview(gen)
            }
        } else {
            replies = SmartReplies.categories[replyCategory - 1].replies
        }
        for r in replies {
            let tappable = !r.hasPrefix("Copy the message")
            let b = panelButton(r, icon: nil) { [weak self] in if tappable { self?.insertReply(r) } }
            b.titleLabel?.numberOfLines = 2
            b.titleLabel?.font = .systemFont(ofSize: 14)
            b.contentHorizontalAlignment = .leading
            b.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
            b.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
            v.addArrangedSubview(b)
        }
    }

    private func runRewrite(_ style: RewriteStyle) {
        feedback()
        let selected = proxy.selectedText
        let (b, a) = fullText()
        var source = selected ?? (b + a)
        if style == .reply { source = replyContext() }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast(style == .reply ? "Copy the message you want to reply to first" : "Type or dictate some text first")
            return
        }
        let useAI = store.aiConfigured && hasFullAccess
        showToast(useAI ? "✨ Working with AI…" : "✨ Working…")
        let apply: (String) -> Void = { [weak self] result in
            guard let self = self else { return }
            if style == .reply {
                self.undoText = nil
                let field = (b + a).trimmingCharacters(in: .whitespacesAndNewlines)
                if field.isEmpty { self.proxy.insertText(result) } else { self.proxy.insertText(self.separatorNeeded() + result) }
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
        if panel != .none { closePanel() }
    }

    private func buildSnippetsPanel() {
        let v = preparePanel()
        let snippets = store.snippets
        if snippets.isEmpty { v.addArrangedSubview(label("Add snippets in the VoiceWrite AI app › Dictionary")) }
        for sn in snippets {
            let title = sn.trigger + "  →  " + sn.expansion.replacingOccurrences(of: "\n", with: " ")
            let b = panelButton(title, icon: "text.insert") { [weak self] in
                self?.insert(sn.expansion)
                self?.closePanel()
            }
            b.contentHorizontalAlignment = .leading
            b.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            b.heightAnchor.constraint(equalToConstant: 40).isActive = true
            v.addArrangedSubview(b)
        }
        v.addArrangedSubview(hRow([panelButton("Paste", icon: "doc.on.clipboard", tint: .systemGray) { [weak self] in self?.pasteClipboard() },
                                   panelButton("Keys", icon: "keyboard", tint: .systemGray) { [weak self] in self?.closePanel() }]))
    }
}
