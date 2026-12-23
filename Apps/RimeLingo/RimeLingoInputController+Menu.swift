import AppKit
import InputMethodKit
import RimeLingoCore
import RimeLingoPanel

/// Quick menu in the candidate window: 常用语 / 符号 / 高频词 / 表情 / AI 处理 / 设置.
/// Opened by holding a modifier (⌥ by default), with the panel's menu button or its shortcut;
/// digits, arrows, Return and Esc walk it — no mouse needed.
extension RimeLingoInputController {
    /// Starts the hold timer; when the modifier is still held on its own afterwards, the
    /// menu opens (or closes, if it is already open).
    func scheduleMenuHold(token: Int, client: (any IMKTextInput)?) {
        guard !blockedBySecureContext() else { return }
        // No text field in focus (a web page's body): modifier changes still arrive here
        // but keys would not, so the menu could be neither used nor closed with Esc.
        // Nor while the key is the start of a submit shortcut pressed slowly.
        guard quickMenu != nil || holdMayOpenMenu(client: client) else { return menuHold.abandon() }
        // While the key is held a ring fills around the RimeLingo button: the menu grows from there.
        if quickMenu == nil { InputEngine.shared.panel.showHoldCue(duration: ModifierHold.duration) }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(ModifierHold.duration))
            guard let self, InputEngine.shared.activeController === self else { return }
            // The hold may end in a secure context: no menu there.
            guard !self.blockedBySecureContext() else { return }
            // The field may have lost focus while the key was held.
            if self.quickMenu == nil, self.menuHold.isPending(token: token), !self.holdMayOpenMenu(client: nil) {
                self.menuHold.abandon()
                InputEngine.shared.panel.hideHoldCue(animated: true)
                return
            }
            guard self.menuHold.fire(token: token) else {
                if !self.menuHold.isArmed { InputEngine.shared.panel.hideHoldCue(animated: true) }
                return
            }
            // Holding again while the menu is open keeps it open: keys pressed with the
            // modifier still down (digits for tabs, letters for cells) act on the menu.
            if self.quickMenu == nil { self.openMenu(client: nil) }
        }
    }

    /// The submit shortcut has something to act on: the draft or composition of a live
    /// translation session, or a selection preview with nothing pending over it.
    private var submitPending: Bool {
        guard polish == nil else { return false }
        return hasPendingInput ? live != nil : selectionPreviewIsAttached
    }

    /// Whether a hold may open the menu here: only where a text field has focus, and not
    /// while the same modifier is about to submit a translation (its shortcut still opens it).
    /// Asks the client where its selection and caret are; never for any text.
    func holdMayOpenMenu(client: (any IMKTextInput)?) -> Bool {
        let engine = InputEngine.shared
        if QuickMenuGuard.holdYieldsToSubmit(
            key: engine.features.menuHoldKey, submitShortcut: engine.shortcutBindings[.submit],
            submitPending: submitPending) {
            DebugLog.write("menu hold yields to submit")
            return false
        }
        if hasPendingInput { return true }
        return hasTextField(client: client)
    }

    /// Whether the application has a text field in focus, by where its selection and
    /// caret are; never by any text. The caller has passed the secure-context gate.
    func hasTextField(client: (any IMKTextInput)?) -> Bool {
        guard let client = client ?? self.client() else { return false }
        let probe = QuickMenuGuard.ClientProbe(
            locatesSelection: client.selectedRange().location != NSNotFound,
            locatesCaret: cursorRect(client: client) != .zero)
        let allowed = QuickMenuGuard.holdMayOpen(probe, hasPendingInput: false)
        DebugLog.write("menu hold probe selection=\(probe.locatesSelection) caret=\(probe.locatesCaret) allowed=\(allowed)")
        return allowed
    }

    /// Esc taken by the hot key that is held while a menu is open (`MenuDismissWatch`):
    /// the same step back as Esc arriving through InputMethodKit.
    func menuEscapePressed() {
        guard quickMenu != nil else { return }
        // Not the field in front any more: nothing of it may stay open.
        guard ownsPanel else { quickMenu = nil; return }
        // The repeats of this press go to the application once the hot key is released.
        InputEngine.shared.sessionKeyRepeat.consumed(keyCode: 53)
        guard let outcome = quickMenu?.handle(.back) else { return }
        perform(outcome, client: nil)
    }

    /// Gathers what the menu can offer (a few small local files) and shows the root page.
    func openMenu(client: (any IMKTextInput)?, page: QuickMenu.PageID? = nil) {
        guard !blockedBySecureContext(client: client) else { return }
        let engine = InputEngine.shared
        let paths = engine.paths
        let store = SettingsStore(paths: paths)
        // The phrases of the scheme being typed with: a double-pinyin scheme has its own table.
        let table = store.phraseTable(forSchema: session?.currentSchema)
        let phrases = CustomPhrases.load(from: store.phraseTableURL(table)).phrases.map { (text: $0.text, code: $0.code) }
        let words = engine.features.usageStats
            ? UsageStatsStore().summary(days: 30).words.prefix(27).map { (text: $0.text, count: $0.count) } : []
        var content = QuickMenu.Content(
            phrases: phrases, symbols: .load(paths), frequentWords: Array(words),
            usageStatsEnabled: engine.features.usageStats, polishEnabled: engine.features.aiPolish,
            customActions: engine.features.runnableAIActions.map(\.name), snippets: Snippets.load(paths).menuCategories,
            emojis: .loadEmojis(paths))
        // Nothing typed or selected: no AI entry (there is nothing for it to work on).
        content.hasActionTarget = hasActionTarget(client: client)
        content.languages = engine.shortcutBindings.languages
        content.languageKeys = Dictionary(uniqueKeysWithValues: content.languages.map {
            ($0.code, engine.shortcutBindings.shownKeys(for: $0))
        })
        if engine.features.liveTranslation, engine.liveTarget != nil || !content.languages.isEmpty {
            content.liveTranslationOn = engine.liveTarget != nil
            content.activeLanguage = engine.liveTarget
        }
        quickMenu = QuickMenu(content: content)
        cancelPolish()
        engine.cancelStatus()
        if let page { quickMenu?.open(page) }
        // Lets the first-run guide check off "hold ⌥". An event only, no content.
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.leelib.rimelingo.menu.opened"), object: nil, userInfo: nil, deliverImmediately: true)
        menuShown = (quickMenu?.stack.count ?? 1, 0)
        showMenu(client: client, transition: .morph)
    }

    func closeMenu() {
        guard quickMenu != nil else { return }
        quickMenu = nil
        guard ownsPanel else { return }
        // Back to whatever was there: candidates while composing, the draft hint, or nothing.
        if isComposing || !draft.isEmpty {
            InputEngine.shared.panel.pendingTransition = .pop
            sync(client: menuClient(nil))
        } else {
            InputEngine.shared.panel.hide()
        }
    }

    private func menuClient(_ client: (any IMKTextInput)?) -> (any IMKTextInput)? { client ?? self.client() }

    /// Draws the current page. Without an explicit transition the direction is derived
    /// from how the page stack changed: deeper pushes, shallower pops, a new category fades.
    private func showMenu(client: (any IMKTextInput)?, transition explicit: CandidatePanel.Transition? = nil) {
        guard !blockedBySecureContext(client: client), let menu = quickMenu else { return }
        let page = menu.page
        let depth = menu.stack.count, category = page.board?.category ?? 0
        let transition: CandidatePanel.Transition = explicit
            ?? (depth > menuShown.depth ? .push : depth < menuShown.depth ? .pop : category != menuShown.category ? .fade : .none)
        menuShown = (depth, category)
        let panel = InputEngine.shared.panel
        let visible = Array(page.visibleItems)
        let title = page.pageCount > 1 ? "\(page.title)  \(page.pageIndex + 1)/\(page.pageCount)"
            : page.id == .root ? "\(page.title)   \(page.primary == nil ? "" : "空格 AI · ")数字选择 · Esc 关闭" : page.title
        panel.view.forcePreedit = false
        if let board = page.board {
            panel.view.onSelect = { [weak self] index in self?.perform(self?.quickMenu?.selectBoardCell(visibleIndex: index) ?? .close, client: nil) }
            panel.view.onTab = { [weak self] index in self?.perform(self?.quickMenu?.selectBoardCategory(index) ?? .close, client: nil) }
            panel.view.onScrollRows = { [weak self] rows in self?.perform(self?.quickMenu?.scrollBoard(rows: rows) ?? .close, client: nil) }
            let state = PanelState(board: board)
            panel.show(state, at: cursorRect(client: menuClient(client)), transition: transition)
            return
        }
        panel.view.onSelect = { [weak self] index in self?.perform(self?.quickMenu?.select(visibleIndex: index) ?? .close, client: nil) }
        panel.view.onPage = { [weak self] backward in self?.perform(self?.quickMenu?.handle(backward ? .pageUp : .pageDown) ?? .close, client: nil) }
        panel.view.onHero = { [weak self] in self?.perform(self?.quickMenu?.selectPrimary() ?? .close, client: nil) }
        var state = visible.isEmpty
            ? PanelState(status: page.emptyMessage)
            : PanelState(
                candidates: visible.enumerated().map {
                    PanelState.Candidate(label: "\(page.selectionKey(visibleIndex: $0.offset))", text: $0.element.title, comment: $0.element.detail, symbol: $0.element.symbol)
                },
                highlightedIndex: page.highlighted, title: title,
                presentation: page.layout == .grid ? .grid : page.layout == .row ? .row : .list)
        state.glow = page.id == .ai // the AI layer wears the ring from here to the result
        if let primary = page.primary {
            state.hero = .init(title: primary.title, detail: primary.detail, symbol: primary.symbol ?? "sparkles", key: "Space")
        }
        panel.show(state, at: cursorRect(client: menuClient(client)), transition: transition)
    }

    /// Returns true when the key belongs to the menu.
    func handleMenuKey(_ event: NSEvent, client: (any IMKTextInput)?) -> Bool {
        guard quickMenu != nil else { return false }
        // The key that opened the menu may still be held: digits then count as plain digits,
        // so "hold, press 2" works without letting go.
        let flags = NSEvent.ModifierFlags(rawValue: menuHold.withoutHoldKey(modifierSides.completing(event.modifierFlags.rawValue)))
        let plain = flags.isDisjoint(with: [.command, .option, .control])
        let key: QuickMenu.Key
        switch event.keyCode {
        case 53: key = .back
        case 36, 76: key = .confirm
        case 49: key = .space
        case 48: key = event.modifierFlags.contains(.shift) ? .tabPrevious : .tabNext
        case 124: key = .next
        case 123: key = .previous
        case 125: key = .down
        case 126: key = .up
        case 121: key = .pageDown
        case 116: key = .pageUp
        case 51: key = .back // ⌫ goes up one level, like Esc
        default:
            let character = event.charactersIgnoringModifiers ?? ""
            let onBoard = quickMenu?.page.board != nil
            if plain, let digit = Int(character) { key = .digit(digit) }
            // Boards: the letter rows pick the cell under that key (⇧ keeps the board open).
            // `charactersIgnoringModifiers` keeps Shift, so map by key position instead.
            else if plain, onBoard, let letter = Self.boardKey(forKeyCode: event.keyCode) {
                key = .letter(letter, shifted: event.modifierFlags.contains(.shift))
            } else if plain, onBoard, ["=", "]"].contains(character) { key = .pageDown } else if plain, onBoard, ["-", "["].contains(character) { key = .pageUp } else if plain, ["=", ".", "]"].contains(character) { key = .pageDown } else if plain, ["-", ",", "["].contains(character) { key = .pageUp } else { key = .other }
        }
        guard let outcome = quickMenu?.handle(key) else { return false }
        return perform(outcome, client: client)
    }

    /// The unshifted character of a letter-row key (ANSI positions): Q…P, A…;, Z…/.
    static func boardKey(forKeyCode keyCode: UInt16) -> Character? {
        let keys: [UInt16: Character] = [
            12: "q", 13: "w", 14: "e", 15: "r", 17: "t", 16: "y", 32: "u", 34: "i", 31: "o", 35: "p",
            0: "a", 1: "s", 2: "d", 3: "f", 5: "g", 4: "h", 38: "j", 40: "k", 37: "l", 41: ";",
            6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 45: "n", 46: "m", 43: ",", 47: ".", 44: "/"
        ]
        return keys[keyCode]
    }

    @discardableResult
    private func perform(_ outcome: QuickMenu.Outcome, client: (any IMKTextInput)?) -> Bool {
        let client = menuClient(client)
        // Panel clicks arrive here long after the menu was drawn.
        guard !blockedBySecureContext(client: client) else { return false }
        switch outcome {
        case .show:
            showMenu(client: client)
            return true
        case .close:
            closeMenu()
            return true
        case .passThrough:
            closeMenu()
            return false
        case let .perform(action):
            switch action {
            case .open:
                showMenu(client: client)
            case let .insertAndStay(text):
                // The board stays open for the next symbol.
                insertMenuText(text, client: client)
                showMenu(client: client)
            case let .insert(text):
                quickMenu = nil
                InputEngine.shared.panel.hide()
                insertMenuText(text, client: client)
                sync(client: client)
            case let .openSettings(pane):
                closeMenu()
                openSettings(pane: pane)
            case let .text(kind):
                // The result list takes the menu's place; closing must not flash the draft hint.
                quickMenu = nil
                // Chosen while composing: the highlighted candidate is put in first and
                // becomes what the action works on.
                if kind == .convertScript {
                    startConversion(client: client, committed: commitForAction(client: client))
                    return true
                }
                startAction(kind, client: client, committed: commitForAction(client: client))
            case let .liveTranslation(target):
                closeMenu()
                setLiveTranslation(target, client: client)
            case let .notice(message):
                InputEngine.shared.showStatus(message)
            }
            return true
        }
    }
}
