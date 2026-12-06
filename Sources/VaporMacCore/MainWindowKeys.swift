import Foundation

/// What a key press in the main window means. Kept apart from AppKit so the rules can be
/// tested: which keys belong to a text field, which to the list, and which work anywhere.
public enum MainWindowKeys {
    public enum Pane: Sendable, Equatable {
        case sessions
        case newSession
        case pool
        case forum
        case settings
    }

    public struct Context: Sendable, Equatable {
        public var pane: Pane
        /// A text field or the prompt holds the keyboard.
        public var isTyping: Bool
        public var isFilterFocused: Bool
        public var isRenaming: Bool
        public var isComposerFocused: Bool
        public var hasSelection: Bool

        public init(
            pane: Pane,
            isTyping: Bool = false,
            isFilterFocused: Bool = false,
            isRenaming: Bool = false,
            isComposerFocused: Bool = false,
            hasSelection: Bool = true
        ) {
            self.pane = pane
            self.isTyping = isTyping
            self.isFilterFocused = isFilterFocused
            self.isRenaming = isRenaming
            self.isComposerFocused = isComposerFocused
            self.hasSelection = hasSelection
        }
    }

    public enum Intent: Sendable, Equatable {
        case newSession
        case focusFilter
        case showSettings
        case showSessions
        case showForum
        case openBrowser
        case moveSelection(Int)
        case openSelected
        case renameSelected
        case dismissSelected
        case dispatch
        case escape
    }

    public static let returnKey: UInt16 = 36
    public static let enterKey: UInt16 = 76
    public static let escapeKey: UInt16 = 53
    public static let deleteKey: UInt16 = 51
    public static let downArrow: UInt16 = 125
    public static let upArrow: UInt16 = 126

    /// The meaning of a key press, or `nil` when the key should go on to whatever holds
    /// the keyboard.
    public static func intent(
        keyCode: UInt16,
        characters: String,
        command: Bool,
        shift: Bool,
        option: Bool,
        control: Bool,
        context: Context
    ) -> Intent? {
        let key = characters.lowercased()
        let isReturn = keyCode == returnKey || keyCode == enterKey
        let plain = !command && !shift && !option && !control
        let commandOnly = command && !shift && !option && !control

        if keyCode == escapeKey, plain {
            return .escape
        }

        if commandOnly {
            switch key {
            case "n": return .newSession
            case "k", "f": return .focusFilter
            case ",": return .showSettings
            case "1": return .showSessions
            case "4": return .showForum
            case "r":
                return context.pane == .sessions && context.hasSelection && !context.isRenaming
                    ? .renameSelected : nil
            default: break
            }
            if isReturn, context.pane == .newSession, !context.isComposerFocused {
                // With the keyboard in the prompt the prompt sends itself.
                return .dispatch
            }
            if keyCode == deleteKey, context.pane == .sessions, context.hasSelection, !context.isTyping {
                return .dismissSelected
            }
            return nil
        }

        if command, shift, !option, !control, key == "b" {
            return .openBrowser
        }

        guard context.pane == .sessions, plain else { return nil }

        // The filter keeps typing keys but hands the list its arrows and Return, so a
        // search can be typed, walked and opened without leaving the field.
        let listHasKeys = !context.isTyping || (context.isFilterFocused && !context.isRenaming)
        if listHasKeys {
            if keyCode == downArrow { return .moveSelection(1) }
            if keyCode == upArrow { return .moveSelection(-1) }
            if isReturn, context.hasSelection { return .openSelected }
        }
        if !context.isTyping {
            switch key {
            case "j": return .moveSelection(1)
            case "k": return .moveSelection(-1)
            case "/": return .focusFilter
            default: break
            }
        }
        return nil
    }
}
