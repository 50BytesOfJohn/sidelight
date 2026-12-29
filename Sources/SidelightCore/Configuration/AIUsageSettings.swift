import Foundation

/// A coding agent whose plan usage the AI Usage widget shows. Codex, Claude Code and Cursor read the same service as
/// their own widgets; OpenCode and Antigravity have usage services of their own.
public enum AIUsageProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case codex, claudeCode, cursor, openCode, antigravity

    public var id: Self { self }

    /// Where its accounts are kept.
    public var accountProvider: AccountProvider {
        switch self {
        case .codex: .codex
        case .claudeCode: .claudeCode
        case .cursor: .cursor
        case .openCode: .openCode
        case .antigravity: .antigravity
        }
    }

    /// Whether a block can show another account than the default one. Claude Code keeps more than one signed in, and
    /// OpenCode takes keys besides its CLI's sign-in; Codex and Cursor read the one their app is signed in to.
    public var hasAccounts: Bool { accountProvider.canAddAccounts }
}

/// One block of an AI Usage widget: one agent's limits, for one of its accounts. A widget can have any number, the
/// same agent's more than once, each with its options in ``AIUsageSettings/options(_:)`` under its ID.
///
/// Stored as `<agent>:<UUID>`, like `claudeCode:6F1C2D3E-…`, which is also its ID: the agent and the UUID together
/// tell blocks apart, even two hand-edited to share a UUID.
public struct AIUsageBlock: WidgetBlockKind, Identifiable {
    public var provider: AIUsageProvider
    public var uuid: UUID

    public init(_ provider: AIUsageProvider, uuid: UUID = UUID()) {
        self.provider = provider
        self.uuid = uuid
    }

    public init?(rawValue: String) {
        let parts = rawValue.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let provider = AIUsageProvider(rawValue: parts[0]),
            let id = UUID(uuidString: parts[1])
        else { return nil }
        self.init(provider, uuid: id)
    }

    public var rawValue: String { "\(provider.rawValue):\(uuid.uuidString)" }

    public var id: String { rawValue }

    /// None: every block is added, and can be removed.
    public static let fixedBlocks: [AIUsageBlock] = []

    public var isShownByDefault: Bool { true }

    /// Each agent's block in the presets. Their IDs are fixed, so choosing a preset again brings back the block as it
    /// was left, rather than adding another.
    public static let codex = AIUsageBlock(.codex, uuid: UUID(uuidString: "6F1C2D3E-7A8B-4C9D-8E0F-A1B2C3D40001")!)
    public static let claudeCode = AIUsageBlock(
        .claudeCode, uuid: UUID(uuidString: "6F1C2D3E-7A8B-4C9D-8E0F-A1B2C3D40002")!)
    public static let cursor = AIUsageBlock(.cursor, uuid: UUID(uuidString: "6F1C2D3E-7A8B-4C9D-8E0F-A1B2C3D40003")!)
    public static let openCode = AIUsageBlock(
        .openCode, uuid: UUID(uuidString: "6F1C2D3E-7A8B-4C9D-8E0F-A1B2C3D40004")!)
    public static let antigravity = AIUsageBlock(
        .antigravity, uuid: UUID(uuidString: "6F1C2D3E-7A8B-4C9D-8E0F-A1B2C3D40005")!)
}

/// How one block lays out its agent's limits.
public enum AIUsageBlockVariant: String, Codable, CaseIterable, Sendable {
    /// The limit closest to running out leads, with a forecast, and the others small beside it.
    case closestLimit
    /// A meter for every limit, always in the same order, so each one stays in its place.
    case eachLimit
    /// The closest limit on a single line: the mark, a hairline meter, the number and when it resets.
    case line
    /// A single line that is itself the meter: it fills with the closest limit, and the others run along its
    /// bottom edge.
    case tide
}

/// What one block shows besides its agent.
public struct AIUsageBlockOptions: Codable, Hashable, Sendable {
    /// Shown in place of the agent's name, to tell blocks apart; `nil` for the agent's name.
    public var label: String?
    /// The account it shows, for an agent with accounts (``AIUsageProvider/hasAccounts``); `nil` for the default.
    public var account: AccountID?
    public var variant: AIUsageBlockVariant

    public init(label: String? = nil, account: AccountID? = nil, variant: AIUsageBlockVariant = .closestLimit) {
        self.label = label
        self.account = account
        self.variant = variant
    }

    /// An empty or unreadable label is no label, an account reference that can't be read is the default account,
    /// and an unknown variant is the closest limit.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        label = container.decodeLeniently(.label, or: String?.none).flatMap { $0.isEmpty ? nil : $0 }
        account = container.decodeLeniently(.account, or: nil)
        variant = container.decodeLeniently(.variant, or: .closestLimit)
    }

    private enum CodingKeys: String, CodingKey {
        case label
        case account = "accountID"
        case variant
    }
}

/// Ready-made layouts for an AI Usage widget, made of the agents' preset blocks.
public enum AIUsagePreset: String, CaseIterable, Identifiable, Sendable {
    /// Codex, Claude Code and Cursor.
    case everyAgent
    /// Codex and Claude Code, which need nothing connected.
    case codexAndClaude

    public var id: Self { self }

    /// The blocks it shows, in order.
    public var blocks: [AIUsageBlock] {
        switch self {
        case .everyAgent: [.codex, .claudeCode, .cursor]
        case .codexAndClaude: [.codex, .claudeCode]
        }
    }
}

/// The AI Usage widget: agents' limits side by side, built from blocks, one per agent and account. How limits read
/// and when they're fetched belong to the widget, shared by its blocks. Fetching from Anthropic, Cursor or OpenCode is
/// its own opt-in, separate from the Claude Code and Cursor widgets', so it works without them.
public struct AIUsageSettings: Codable, Hashable, Sendable {
    public var blocks = BlockLayout<AIUsageBlock>(shown: AIUsagePreset.everyAgent.blocks)
    /// Each block's options, by its raw value; a block without any has the defaults.
    public private(set) var blockOptions: [String: AIUsageBlockOptions] = [:]
    /// Defaults to what's used, like Claude Code and Cursor; Codex's own widget defaults to what's left.
    public var reading = UsageReading.used
    /// Each agent's other limits next to the one closest to running out, in the regular and compact layouts of the
    /// blocks showing the closest limit (``AIUsageBlockVariant/closestLimit``).
    public var showsOtherLimits = true
    /// Ask Anthropic for every shown Claude account's usage every ``claudeRefreshMinutes``; see
    /// ``ClaudeCodeSettings/refreshesFromAnthropic``.
    public var refreshesClaudeFromAnthropic = false
    public var claudeRefreshMinutes = 5
    /// Ask Cursor for its usage every ``cursorRefreshMinutes``; see ``CursorSettings/refreshesFromCursor``. Cursor
    /// keeps no usage on this Mac, so its blocks ask to be connected until this is on.
    public var refreshesCursor = false
    public var cursorRefreshMinutes = 15
    /// Ask OpenCode's Console for every shown OpenCode account's limits every ``openCodeRefreshMinutes``. OpenCode keeps
    /// no usage on this Mac, so its blocks ask to be connected until this is on.
    public var refreshesOpenCode = false
    public var openCodeRefreshMinutes = 5
    /// Run `agy usage --json` every ``antigravityRefreshMinutes`` for your Google Antigravity quotas.
    public var refreshesAntigravity = false
    public var antigravityRefreshMinutes = 5

    /// Go's shortest window is 5 hours, so a few minutes is plenty.
    public static let openCodeRefreshMinuteChoices = [2, 5, 15, 30]
    /// Antigravity's shortest window is 5 hours, so a few minutes is plenty.
    public static let antigravityRefreshMinuteChoices = [2, 5, 15, 30]

    /// `blocks` shown in that order, each with its `options`.
    public init(
        blocks: [AIUsageBlock] = AIUsagePreset.everyAgent.blocks, options: [AIUsageBlock: AIUsageBlockOptions] = [:],
        reading: UsageReading = .used, showsOtherLimits: Bool = true, refreshesClaudeFromAnthropic: Bool = false,
        claudeRefreshMinutes: Int = 5, refreshesCursor: Bool = false, cursorRefreshMinutes: Int = 15,
        refreshesOpenCode: Bool = false, openCodeRefreshMinutes: Int = 5,
        refreshesAntigravity: Bool = false, antigravityRefreshMinutes: Int = 5
    ) {
        self.blocks = BlockLayout(shown: blocks)
        self.reading = reading
        self.showsOtherLimits = showsOtherLimits
        self.refreshesClaudeFromAnthropic = refreshesClaudeFromAnthropic
        self.claudeRefreshMinutes = claudeRefreshMinutes
        self.refreshesCursor = refreshesCursor
        self.cursorRefreshMinutes = cursorRefreshMinutes
        self.refreshesOpenCode = refreshesOpenCode
        self.openCodeRefreshMinutes = openCodeRefreshMinutes
        self.refreshesAntigravity = refreshesAntigravity
        self.antigravityRefreshMinutes = antigravityRefreshMinutes
        for (block, options) in options { setOptions(options, for: block) }
    }

    /// Missing options take their defaults, unknown readings and blocks don't fail the whole configuration,
    /// hand-edited intervals are moved into range, and only the blocks the layout has keep their options.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AIUsageSettings()
        blocks = container.decodeLeniently(.blocks, or: defaults.blocks)
        // Entry by entry, so one that can't be read doesn't lose every other block's options.
        let options = container.decodeLeniently(
            .blockOptions, or: [String: LenientElement<AIUsageBlockOptions>]()
        )
        .compactMapValues(\.value)
        blockOptions = options.filter { key, _ in blocks.entries.contains { $0.block.rawValue == key } }
        reading = container.decodeLeniently(.reading, or: defaults.reading)
        showsOtherLimits = try container.decode(.showsOtherLimits, or: defaults.showsOtherLimits)
        refreshesClaudeFromAnthropic =
            try container.decode(.refreshesClaudeFromAnthropic, or: defaults.refreshesClaudeFromAnthropic)
        claudeRefreshMinutes = try container.decode(.claudeRefreshMinutes, or: defaults.claudeRefreshMinutes).clamped(
            to: UsageRefresh.minuteRange)
        refreshesCursor = try container.decode(.refreshesCursor, or: defaults.refreshesCursor)
        cursorRefreshMinutes = try container.decode(.cursorRefreshMinutes, or: defaults.cursorRefreshMinutes).clamped(
            to: UsageRefresh.minuteRange)
        refreshesOpenCode = try container.decode(.refreshesOpenCode, or: defaults.refreshesOpenCode)
        openCodeRefreshMinutes = try container.decode(.openCodeRefreshMinutes, or: defaults.openCodeRefreshMinutes)
            .clamped(to: UsageRefresh.minuteRange)
        refreshesAntigravity = try container.decode(.refreshesAntigravity, or: defaults.refreshesAntigravity)
        antigravityRefreshMinutes = try container.decode(
            .antigravityRefreshMinutes, or: defaults.antigravityRefreshMinutes
        ).clamped(to: UsageRefresh.minuteRange)
    }

    // MARK: Blocks

    public func options(_ block: AIUsageBlock) -> AIUsageBlockOptions {
        blockOptions[block.rawValue] ?? AIUsageBlockOptions()
    }

    public mutating func setOptions(_ options: AIUsageBlockOptions, for block: AIUsageBlock) {
        guard blocks.contains(block) else { return }
        blockOptions[block.rawValue] = options
    }

    /// Adds a block for `provider`, shown at the end, and returns it.
    @discardableResult
    public mutating func addBlock(_ provider: AIUsageProvider, options: AIUsageBlockOptions = .init()) -> AIUsageBlock {
        let block = AIUsageBlock(provider)
        blocks.add(block)
        blockOptions[block.rawValue] = options
        return block
    }

    /// Removes a block with its options.
    public mutating func removeBlock(_ block: AIUsageBlock) {
        blocks.remove(block)
        blockOptions[block.rawValue] = nil
    }

    /// Shows `preset`'s blocks and hides the rest. Its blocks keep whatever options they were left with.
    public mutating func apply(_ preset: AIUsagePreset) {
        blocks.showOnly(preset.blocks)
    }

    /// The preset the shown blocks match, if any.
    public var preset: AIUsagePreset? {
        AIUsagePreset.allCases.first { blocks.shownBlocks == $0.blocks }
    }

    /// The agents with a block shown.
    public var shownProviders: Set<AIUsageProvider> {
        Set(blocks.shownBlocks.map(\.provider))
    }

    // MARK: Fetching

    /// The Anthropic refresh interval in minutes, when this widget shows a Claude block and opted in.
    public var claudeRefreshMinutesIfOptedIn: Int? {
        shownProviders.contains(.claudeCode) && refreshesClaudeFromAnthropic ? claudeRefreshMinutes : nil
    }

    /// The Cursor refresh interval in minutes, when this widget shows a Cursor block and opted in.
    public var cursorRefreshMinutesIfOptedIn: Int? {
        shownProviders.contains(.cursor) && refreshesCursor ? cursorRefreshMinutes : nil
    }

    /// The OpenCode refresh interval in minutes, when this widget shows an OpenCode block and opted in.
    public var openCodeRefreshMinutesIfOptedIn: Int? {
        shownProviders.contains(.openCode) && refreshesOpenCode ? openCodeRefreshMinutes : nil
    }

    /// The Antigravity refresh interval in minutes, when this widget shows an Antigravity block and opted in.
    public var antigravityRefreshMinutesIfOptedIn: Int? {
        shownProviders.contains(.antigravity) && refreshesAntigravity ? antigravityRefreshMinutes : nil
    }

    // MARK: Accounts

    /// The account each block of an agent with accounts names, `nil` for its default: only the shown blocks', or
    /// every block's, hidden ones included.
    public func accountReferences(shownOnly: Bool) -> [(provider: AccountProvider, account: AccountID?)] {
        let entries = shownOnly ? blocks.entries.filter(\.isShown) : blocks.entries
        return entries.map(\.block).filter(\.provider.hasAccounts).map { block in
            (block.provider.accountProvider, options(block).account)
        }
    }

    /// Every block naming `id` shows its agent's default account instead; returns whether one did.
    public mutating func forgetAccount(_ id: AccountID) -> Bool {
        let named = blocks.entries.map(\.block).filter { options($0).account == id }
        for block in named {
            var options = options(block)
            options.account = nil
            setOptions(options, for: block)
        }
        return !named.isEmpty
    }
}
