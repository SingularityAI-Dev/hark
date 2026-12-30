import Foundation

/// What happened to one dictation's polish: which path produced the paste, how each
/// contender in the race did, and how long things took. Holds timings, outcomes and error
/// types only, never what was said.
public struct PolishTrace: Codable, Equatable, Sendable {
    public enum Path: String, Codable, Sendable { case server, onDevice, rules }
    public enum Skip: String, Codable, Sendable { case shift, settingOff, tooShort, noModel }
    public enum Outcome: String, Codable, Sendable { case answered, rejected, error, deadline, notStarted, running, cancelled }

    public struct Contender: Codable, Equatable, Sendable {
        public var name: String
        public var outcome: Outcome
        public var milliseconds: Int
        public var detail: String?
        public var revertedRegions: Int

        public init(name: String, outcome: Outcome, milliseconds: Int, detail: String? = nil, revertedRegions: Int = 0) {
            self.name = name
            self.outcome = outcome
            self.milliseconds = milliseconds
            self.detail = detail
            self.revertedRegions = revertedRegions
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try values.decode(String.self, forKey: .name)
            outcome = try values.decode(Outcome.self, forKey: .outcome)
            milliseconds = try values.decodeIfPresent(Int.self, forKey: .milliseconds) ?? 0
            detail = try values.decodeIfPresent(String.self, forKey: .detail)
            revertedRegions = try values.decodeIfPresent(Int.self, forKey: .revertedRegions) ?? 0
        }
    }

    /// Bumped by every change that alters pipeline output, so history can be split by
    /// version. 1: the trace itself. 2: name matching.
    public static let currentPipelineVersion = 2

    public var entryID: UUID
    public var winner: Path
    public var skipped: Skip?
    public var shiftFlipped: Bool
    public var totalMilliseconds: Int
    public var contenders: [Contender]
    public var serverModel: String?
    public var transcribeMilliseconds: Int
    public var orphanInFlight: Bool
    public var learnedIDs: [UUID]
    public var pipelineVersion: Int
    /// A line written after the paste, carrying one contender's real outcome.
    public var late: Bool
    /// How many names were put right, by the Dictionary and by what was on screen. Counts
    /// only, never the names.
    public var dictionarySnaps = 0
    public var screenSnaps = 0
    /// Cursor formatting: how the read of the field went, how long it took, and which rules
    /// fired. Never the text beside the cursor.
    public var cursorRead: String?
    public var cursorReadMilliseconds: Int?
    public var cursorRules: [String]?
    /// Step names, Accessibility error codes and the field's role, for diagnosing failed reads.
    public var cursorReadDetail: String?

    public init(
        entryID: UUID, winner: Path, skipped: Skip? = nil, shiftFlipped: Bool = false,
        totalMilliseconds: Int = 0, contenders: [Contender] = [], serverModel: String? = nil,
        transcribeMilliseconds: Int = 0, orphanInFlight: Bool = false, learnedIDs: [UUID] = [],
        pipelineVersion: Int = PolishTrace.currentPipelineVersion, late: Bool = false
    ) {
        self.entryID = entryID
        self.winner = winner
        self.skipped = skipped
        self.shiftFlipped = shiftFlipped
        self.totalMilliseconds = totalMilliseconds
        self.contenders = contenders
        self.serverModel = serverModel
        self.transcribeMilliseconds = transcribeMilliseconds
        self.orphanInFlight = orphanInFlight
        self.learnedIDs = learnedIDs
        self.pipelineVersion = pipelineVersion
        self.late = late
    }

    /// Only `entryID`, `winner` and `contenders` are required, so lines written by any
    /// earlier version still decode.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        entryID = try values.decode(UUID.self, forKey: .entryID)
        winner = try values.decode(Path.self, forKey: .winner)
        contenders = try values.decode([Contender].self, forKey: .contenders)
        skipped = try values.decodeIfPresent(Skip.self, forKey: .skipped)
        shiftFlipped = try values.decodeIfPresent(Bool.self, forKey: .shiftFlipped) ?? false
        totalMilliseconds = try values.decodeIfPresent(Int.self, forKey: .totalMilliseconds) ?? 0
        serverModel = try values.decodeIfPresent(String.self, forKey: .serverModel)
        transcribeMilliseconds = try values.decodeIfPresent(Int.self, forKey: .transcribeMilliseconds) ?? 0
        orphanInFlight = try values.decodeIfPresent(Bool.self, forKey: .orphanInFlight) ?? false
        learnedIDs = try values.decodeIfPresent([UUID].self, forKey: .learnedIDs) ?? []
        pipelineVersion = try values.decodeIfPresent(Int.self, forKey: .pipelineVersion) ?? 0
        late = try values.decodeIfPresent(Bool.self, forKey: .late) ?? false
        dictionarySnaps = try values.decodeIfPresent(Int.self, forKey: .dictionarySnaps) ?? 0
        screenSnaps = try values.decodeIfPresent(Int.self, forKey: .screenSnaps) ?? 0
        cursorRead = try values.decodeIfPresent(String.self, forKey: .cursorRead)
        cursorReadMilliseconds = try values.decodeIfPresent(Int.self, forKey: .cursorReadMilliseconds)
        cursorRules = try values.decodeIfPresent([String].self, forKey: .cursorRules)
        cursorReadDetail = try values.decodeIfPresent(String.self, forKey: .cursorReadDetail)
    }
}
