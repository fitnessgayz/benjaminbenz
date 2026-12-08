import Combine
import Foundation
import ImageIO
import Supabase
import UIKit

enum SpotterProfessionalKind: String, Codable, CaseIterable, Hashable {
    case personalTrainer = "personal_trainer"
    case fitnessInstructor = "fitness_instructor"

    var title: String { self == .fitnessInstructor ? "Fitness Instructor" : "Personal Trainer" }
    var questionnaire: String { self == .fitnessInstructor ? "Instructor Questionnaire" : "Trainer Questionnaire" }
    var visibilityTitle: String { self == .fitnessInstructor ? "Show Instructor Profile" : "Show Trainer Profile" }
    var saveTitle: String { self == .fitnessInstructor ? "Save Instructor Profile" : "Save Trainer Profile" }
    var yearsTitle: String { self == .fitnessInstructor ? "Years Teaching Classes" : "Years Training Clients" }
    var specialtiesTitle: String { self == .fitnessInstructor ? "Class Formats" : "Coaching Specialties" }
    var affiliationsTitle: String { self == .fitnessInstructor ? "Studios & Gyms" : "Gym Affiliations" }
    var locationsTitle: String { self == .fitnessInstructor ? "Where I Teach" : "Where I Train Clients" }
    var availabilityTitle: String { self == .fitnessInstructor ? "Class Schedule" : "Availability" }
}

struct SpotterProfessionalApplication: Decodable {
    enum Status: String, Decodable { case pending, approved, declined }
    let profileType: SpotterProfessionalKind
    let status: Status

    enum CodingKeys: String, CodingKey {
        case profileType = "profile_type"
        case status
    }
}

struct SpotterSetupSuggestions: Decodable {
    let trainingZIP: String?
    let heightInches: Int?
    let weightPounds: Double?

    enum CodingKeys: String, CodingKey {
        case trainingZIP = "training_zip"
        case heightInches = "height_inches"
        case weightPounds = "weight_lb"
    }
}

struct SpotterSharedLift: Decodable, Identifiable {
    let exerciseKey: String
    let name: String
    let weightPounds: Double
    let reps: Int
    var id: String { exerciseKey }
    var setLabel: String { "\(weightPounds.formatted(.number.precision(.fractionLength(0...2)))) lb × \(reps)" }

    enum CodingKeys: String, CodingKey {
        case exerciseKey = "exercise_key"
        case weightPounds = "weight_lb"
        case name, reps
    }
}

struct SpotterTrainingShowcase: Decodable {
    let lifts: [SpotterSharedLift]
    let badgeIDs: [String]
    let shareBadges: Bool?
    let viewerLifts: [SpotterSharedLift]?

    enum CodingKeys: String, CodingKey {
        case lifts
        case badgeIDs = "badge_ids"
        case shareBadges = "share_badges"
        case viewerLifts = "viewer_lifts"
    }
}

struct SpotterTrainerProfile: Codable, Equatable {
    static let textLimit = 600
    static let experienceRange = 0...80

    var certifications = ""
    var yearsExperience: Int?
    var specialties = ""
    var gymAffiliations = ""
    var trainingLocations = ""
    var availability = ""
    var directConnections = false
    var showTrainerProfile: Bool?
    var profileType: SpotterProfessionalKind?

    var isVisible: Bool { showTrainerProfile != false }
    var kind: SpotterProfessionalKind { profileType ?? .personalTrainer }

    enum CodingKeys: String, CodingKey {
        case certifications, specialties, availability
        case yearsExperience = "years_experience"
        case gymAffiliations = "gym_affiliations"
        case trainingLocations = "training_locations"
        case directConnections = "direct_connections"
        case showTrainerProfile = "show_trainer_profile"
        case profileType = "profile_type"
    }

    var isValid: Bool {
        [certifications, specialties, gymAffiliations, trainingLocations, availability]
            .allSatisfy { $0.unicodeScalars.count <= Self.textLimit }
            && (yearsExperience.map(Self.experienceRange.contains) ?? true)
    }

    var trimmed: Self {
        var profile = self
        profile.certifications = certifications.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.specialties = specialties.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.gymAffiliations = gymAffiliations.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.trainingLocations = trainingLocations.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.availability = availability.trimmingCharacters(in: .whitespacesAndNewlines)
        return profile
    }
}

struct SpotterProfile: Codable, Equatable {
    var name = ""
    var about = ""
    var goals: [String] = []
    var preferences: [String] = []
    var availability: [String] = []
    var level = ""
    var gym = ""
    var gymName = ""
    var otherGym = false
    var zip = ""
    var searchArea = "same_zip"
    var radius = 5
    var frequency = ""
    var gender = "undisclosed"
    var active = false
    var clubsOnly: Bool?
    var trainerProfile: SpotterTrainerProfile?
    var instructorProfile: SpotterTrainerProfile?

    var professionalProfile: SpotterTrainerProfile? { instructorProfile ?? trainerProfile }

    mutating func updateProfessionalProfile(_ profile: SpotterTrainerProfile) {
        if profile.kind == .fitnessInstructor { instructorProfile = profile }
        else { trainerProfile = profile }
    }

    enum CodingKeys: String, CodingKey {
        case name, about, goals, preferences, availability, level, gym, zip, radius, frequency, gender, active
        case gymName = "gym_name"
        case otherGym = "other_gym"
        case searchArea = "search_area"
        case clubsOnly = "clubs_only"
        case trainerProfile = "trainer_profile"
        case instructorProfile = "instructor_profile"
    }
}

enum SpotterMatchingEligibility: String, Decodable {
    case eligible
    case outsidePilot = "outside_pilot"
    case invalidZIP = "invalid_zip"
}

struct SpotterMember: Decodable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let about: String
    let goals: [String]
    let preferences: [String]
    let availability: [String]
    let level: String
    let gym: String
    let frequency: String
    let gender: String
    let portraitPath: String?
    var trainerProfile: SpotterTrainerProfile? = nil
    var instructorProfile: SpotterTrainerProfile? = nil

    var visibleProfessionalProfile: SpotterTrainerProfile? {
        let listing = instructorProfile ?? trainerProfile
        return listing?.isVisible == true ? listing : nil
    }

    enum CodingKeys: String, CodingKey {
        case id, name, about, goals, preferences, availability, level, gym, frequency, gender
        case portraitPath = "portrait_path"
        case trainerProfile = "trainer_profile"
        case instructorProfile = "instructor_profile"
    }
}

struct SpotterGroupCity: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let region: String
    let country: String

    var displayName: String {
        let countryLabel = country == "US" ? "" : country
        return [name, region, countryLabel].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct SpotterLocalClub: Decodable, Identifiable, Equatable {
    let id: String
    let memberCount: Int
    let joined: Bool
    private let acceptedWaiver: Bool?
    let city: SpotterGroupCity?

    var waiverAccepted: Bool { acceptedWaiver == true }
    var key: String { city.map { "\($0.id):\(id)" } ?? id }

    init(id: String, memberCount: Int, joined: Bool, waiverAccepted: Bool, city: SpotterGroupCity? = nil) {
        self.id = id
        self.memberCount = memberCount
        self.joined = joined
        acceptedWaiver = waiverAccepted
        self.city = city
    }

    func inCity(_ city: SpotterGroupCity) -> Self {
        Self(id: id, memberCount: memberCount, joined: joined, waiverAccepted: waiverAccepted, city: city)
    }

    enum CodingKeys: String, CodingKey {
        case id, joined, city
        case memberCount = "member_count"
        case acceptedWaiver = "waiver_accepted"
    }
}

struct SpotterClubPost: Decodable, Identifiable, Equatable {
    let id: UUID
    let authorName: String
    let body: String
    let createdAt: String
    let mine: Bool
    var author: SpotterClubMember? = nil
    var mentions: [SpotterClubMentionedMember]? = nil

    enum CodingKeys: String, CodingKey {
        case id, body, mine, author, mentions
        case authorName = "author_name"
        case createdAt = "created_at"
    }
}

struct SpotterClubMentionedMember: Decodable, Equatable {
    let id: UUID
    let name: String
}

struct SpotterClubMember: Decodable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let portraitPath: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case portraitPath = "portrait_path"
    }
}

struct SpotterClubMention: Encodable, Equatable {
    let id: UUID
    let label: String

    func appears(in text: String) -> Bool {
        let name = NSRegularExpression.escapedPattern(for: label)
        return text.range(of: "(?<!\\S)@\(name)(?=$|[\\s\\p{P}])", options: .regularExpression) != nil
    }

    static func activeQuery(in text: String) -> (start: String.Index, query: String)? {
        guard let at = text.lastIndex(of: "@"),
              at == text.startIndex || text[text.index(before: at)].isWhitespace else { return nil }
        let name = text[text.index(after: at)...]
        guard name.count <= 60, !name.contains(where: \.isNewline), name.last?.isWhitespace != true else { return nil }
        return (at, String(name))
    }
}

struct SpotterConnection: Decodable, Identifiable, Equatable {
    enum Direction: String, Decodable { case incoming, outgoing }
    enum Status: String, Decodable { case pending, accepted }

    let id: UUID
    let member: SpotterMember
    let direction: Direction
    let status: Status
    let updatedAt: String
    private let unreadMessages: Int?

    var unreadCount: Int { max(0, unreadMessages ?? 0) }

    enum CodingKeys: String, CodingKey {
        case id, member, direction, status
        case updatedAt = "updated_at"
        case unreadMessages = "unread_count"
    }

    #if DEBUG
    init(auditMember: SpotterMember, direction: Direction, status: Status, unreadCount: Int = 0) {
        id = UUID()
        member = auditMember
        self.direction = direction
        self.status = status
        updatedAt = ""
        unreadMessages = unreadCount
    }
    #endif
}

struct SpotterMessage: Decodable, Identifiable, Equatable {
    let id: UUID
    let mine: Bool
    let body: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, mine, body
        case createdAt = "created_at"
    }

    var date: Date? { ContinuityDateCoding.date(from: createdAt) }
}

struct SpotterSharedStats: Codable, Equatable {
    var workouts: Int? = nil
    var workingSets: Int? = nil
    var streakWeeks: Int? = nil

    enum CodingKeys: String, CodingKey {
        case workouts
        case workingSets = "working_sets"
        case streakWeeks = "streak_weeks"
    }

    var isEmpty: Bool { workouts == nil && workingSets == nil && streakWeeks == nil }
}

struct SpotterPhoto: Decodable, Equatable, Identifiable {
    enum Status: String, Decodable { case pending, approved, rejected }
    let slot: Int
    let path: String
    let status: Status
    var id: Int { slot }
}

enum SpotterAvailabilityDay: String, CaseIterable, Codable, Identifiable {
    case mon, tue, wed, thu, fri, sat, sun

    var id: Self { self }

    var title: String {
        switch self {
        case .mon: "Monday"
        case .tue: "Tuesday"
        case .wed: "Wednesday"
        case .thu: "Thursday"
        case .fri: "Friday"
        case .sat: "Saturday"
        case .sun: "Sunday"
        }
    }

    var shortTitle: String {
        switch self {
        case .mon: "M"
        case .tue: "T"
        case .wed: "W"
        case .thu: "Th"
        case .fri: "F"
        case .sat: "Sa"
        case .sun: "Su"
        }
    }

    var isWeekend: Bool { self == .sat || self == .sun }
}

enum SpotterAvailabilityPeriod: String, CaseIterable, Codable, Identifiable {
    case morning, afternoon, evening

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

struct SpotterDiscoveryFilters: Codable, Equatable {
    var gender: String?
    var photosOnly = false
    var gym = ""
    var goals: [String] = []
    var days: [SpotterAvailabilityDay] = []
    var periods: [SpotterAvailabilityPeriod] = []
    var trainersOnly: Bool?
    var instructorsOnly: Bool?

    var professionalKind: SpotterProfessionalKind? {
        get {
            if instructorsOnly == true { return .fitnessInstructor }
            return trainersOnly == true ? .personalTrainer : nil
        }
        set {
            trainersOnly = newValue == .personalTrainer ? true : nil
            instructorsOnly = newValue == .fitnessInstructor ? true : nil
        }
    }

    var requiresFilteredSearch: Bool {
        photosOnly || !gym.isEmpty || !goals.isEmpty || !days.isEmpty || !periods.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case gender, gym, goals, days, periods
        case photosOnly = "photos_only"
        case trainersOnly = "trainers_only"
        case instructorsOnly = "instructors_only"
    }
}

struct SpotterAvailabilitySlot: Codable, Equatable, Identifiable {
    var day: SpotterAvailabilityDay
    var periods: [SpotterAvailabilityPeriod] = []
    var startMinute: Int?
    var endMinute: Int?

    var id: SpotterAvailabilityDay { day }

    var isValid: Bool {
        guard !periods.isEmpty, Set(periods).count == periods.count else { return false }
        switch (startMinute, endMinute) {
        case (nil, nil): return true
        case (let start?, let end?): return (0...1439).contains(start) && (0...1439).contains(end) && start < end
        default: return false
        }
    }

    enum CodingKeys: String, CodingKey {
        case day, periods
        case startMinute = "start_minute"
        case endMinute = "end_minute"
    }
}

struct SpotterProfileDetails: Decodable, Equatable {
    var bodyType = ""
    var supplements = ""
    var currentProgram = ""
    var heightInches: Int?
    var weightPounds: Double?
    var shareMeasurements: Bool?
    var shareHeight: Bool? = nil
    var shareWeight: Bool? = nil
    var availabilitySchedule: [SpotterAvailabilitySlot] = []
    var gymNames: [String] = []
    var shareGyms = false
    var sharedStats = SpotterSharedStats()
    var photos: [SpotterPhoto] = []
    var activities: String?
    var joinedClubs: [String]?

    enum CodingKeys: String, CodingKey {
        case bodyType = "body_type"
        case supplements, photos, activities
        case joinedClubs = "joined_clubs"
        case currentProgram = "current_program"
        case heightInches = "height_inches"
        case weightPounds = "weight_lb"
        case shareMeasurements = "share_measurements"
        case shareHeight = "share_height"
        case shareWeight = "share_weight"
        case availabilitySchedule = "availability_schedule"
        case gymNames = "gym_names"
        case shareGyms = "share_gyms"
        case sharedStats = "shared_stats"
    }

    var hasOptionalContent: Bool {
        !bodyType.isEmpty || !supplements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !currentProgram.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || heightInches != nil || weightPounds != nil || !sharedStats.isEmpty
            || !availabilitySchedule.isEmpty || !gymNames.isEmpty
            || activities?.isEmpty == false || joinedClubs?.isEmpty == false
    }

    var legacyAvailability: [String] {
        [false, true].flatMap { weekend in
            SpotterAvailabilityPeriod.allCases.compactMap { period in
                guard availabilitySchedule.contains(where: { $0.day.isWeekend == weekend && $0.periods.contains(period) }) else {
                    return nil
                }
                return "\(weekend ? "Weekend" : "Weekday") \(period.rawValue)s"
            }
        }
    }

    var isValidAvailability: Bool {
        availabilitySchedule.count <= 7
            && Set(availabilitySchedule.map(\.day)).count == availabilitySchedule.count
            && availabilitySchedule.allSatisfy(\.isValid)
    }

    var cleanedGymNames: [String] {
        gymNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var isValidGyms: Bool {
        let names = cleanedGymNames
        return names.count <= 5 && Set(names.map { $0.lowercased() }).count == names.count
            && names.allSatisfy { $0.unicodeScalars.count <= 80 }
    }

    var isValidTrainingDetails: Bool {
        supplements.unicodeScalars.count <= 240 && currentProgram.unicodeScalars.count <= 120
            && (activities?.unicodeScalars.count ?? 0) <= 240
            && (heightInches.map { (36...96).contains($0) } ?? true)
            && (weightPounds.map { (40...900).contains($0) } ?? true)
    }
}

@MainActor
final class SpotterStore: ObservableObject {
    static let waiverVersion = "spotter-waiver-v1"
    nonisolated static let outsidePilotMessage = "Workout partner matching isn’t available in your area yet. You can still join city clubs."
    nonisolated static let invalidTrainingZIPMessage = "Enter a valid U.S. training ZIP."
    static let clubWaiverVersion = "spotter-club-waiver-v1"
    static let clubPostLimit = 1_000
    static let messageLimit = 1_000
    static let reportReasonLimit = 500
    static let aboutLimit = 500
    static let displayNameLimit = 60
    static let gymNameLimit = 80

    @Published private(set) var profile: SpotterProfile?
    @Published private(set) var hasLoaded = false
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var members: [SpotterMember] = [] {
        didSet {
            let removedPaths = Set(oldValue.compactMap(\.portraitPath)).subtracting(members.compactMap(\.portraitPath))
            for path in removedPaths {
                discoveryPortraits.removeObject(forKey: path as NSString)
                discoveryPortraitRequests.removeValue(forKey: path)?.task.cancel()
            }
        }
    }
    @Published private(set) var connections: [SpotterConnection] = []
    @Published private(set) var localClubs: [SpotterLocalClub] = []
    @Published private(set) var isLoadingClubs = false
    @Published private(set) var supportsCityGroups = false
    @Published private(set) var defaultGroupCity: SpotterGroupCity?
    @Published private(set) var selectedGroupCity: SpotterGroupCity?
    @Published private(set) var joinedLocalClubs: [SpotterLocalClub] = []
    @Published private(set) var isLoadingJoinedClubs = false
    @Published private(set) var clubPosts: [SpotterClubPost] = []
    @Published private(set) var isLoadingClubPosts = false
    @Published private(set) var hasOlderClubPosts = false
    @Published private(set) var messages: [SpotterMessage] = []
    @Published private(set) var isLoadingMembers = false
    @Published private(set) var isLoadingConnections = false
    @Published private(set) var isLoadingMessages = false
    @Published private(set) var isWorking = false
    @Published private(set) var hasMoreMembers = false
    @Published private(set) var didLoadLatestMemberPage = false
    @Published private(set) var hasOlderMessages = false

    private static let memberPageSize = 25
    private static let messagePageSize = 50

    private let accountID: UUID
    private let client: SupabaseClient
    private let discoveryPortraits: NSCache<NSString, CachedDiscoveryPortrait> = {
        let cache = NSCache<NSString, CachedDiscoveryPortrait>()
        cache.countLimit = 6
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private var discoveryPortraitRequests: [String: (id: UUID, task: Task<UIImage, Error>)] = [:]
    private var profileRequestID = UUID()
    private var membersRequestID = UUID()
    private var connectionsRequestID = UUID()
    private var clubsRequestID = UUID()
    private var joinedClubsRequestID = UUID()
    private var clubPostsRequestID = UUID()
    private var selectedClubID: String?
    private var pendingClubPosts: [String: PendingClubPost] = [:]
    #if DEBUG
    private var isGlassAudit = false
    private var auditClubPosts: [String: [SpotterClubPost]] = [:]
    private var auditClubsByCity: [String: [SpotterLocalClub]] = [:]
    private static let auditGroupCities: [SpotterGroupCity] = [
        .init(id: "us-ca-san-francisco", name: "San Francisco", region: "CA", country: "US"),
        .init(id: "us-ca-oakland", name: "Oakland", region: "CA", country: "US"),
        .init(id: "us-ca-san-jose", name: "San Jose", region: "CA", country: "US")
    ]
    #endif
    private var messagesRequestID = UUID()
    private var memberFilters = SpotterDiscoveryFilters()
    private var nextMemberOffset = 0
    private var selectedConversation: UUID?
    private var pendingMessages: [UUID: PendingMessage] = [:]
    private var lastMarkedMessage: [UUID: UUID] = [:]

    private struct PendingMessage {
        let id = UUID()
        let body: String
    }

    private struct PendingClubPost {
        let id = UUID()
        let body: String
        let mentions: [SpotterClubMention]
    }

    private final class CachedDiscoveryPortrait {
        let image: UIImage
        let expiresAt = ContinuousClock.now.advanced(by: .seconds(60))

        init(_ image: UIImage) { self.image = image }
    }

    private struct GroupCitySearchParameters: Encodable { let p_query: String }

    private struct GroupCitySearchResult: Decodable {
        let defaultCity: SpotterGroupCity?
        let cities: [SpotterGroupCity]

        enum CodingKeys: String, CodingKey {
            case defaultCity = "default_city"
            case cities
        }
    }

    private struct JoinedCityClub: Decodable {
        let city: SpotterGroupCity
        let club: SpotterLocalClub
    }

    private struct ProfileInput: Encodable {
        let profile: SpotterProfile
        let adult: Bool
        let waiverVersion: String?

        enum CodingKeys: String, CodingKey {
            case adult
            case waiverVersion = "waiver_version"
        }

        func encode(to encoder: Encoder) throws {
            var editableProfile = profile
            editableProfile.trainerProfile = nil
            editableProfile.instructorProfile = nil
            try editableProfile.encode(to: encoder)
            if adult || waiverVersion != nil {
                var consent = encoder.container(keyedBy: CodingKeys.self)
                try consent.encode(adult, forKey: .adult)
                try consent.encodeIfPresent(waiverVersion, forKey: .waiverVersion)
            }
        }
    }

    init(accountID: UUID, client: SupabaseClient = AppConfiguration.supabase) {
        self.accountID = accountID
        self.client = client
    }

    #if DEBUG
    func seedGlassAudit(hasProfile: Bool) {
        isGlassAudit = true
        guard hasProfile else {
            applyProfile(nil)
            return
        }
        var sample = SpotterProfile()
        sample.active = true
        sample.name = "Alex"
        sample.about = "I like training before work and am looking for a regular lifting partner."
        sample.goals = ["Build strength", "Stay consistent"]
        sample.preferences = ["A regular workout buddy", "Accountability"]
        sample.availability = ["Weekday mornings"]
        sample.level = "Intermediate"
        sample.gym = "I have a gym membership"
        sample.zip = "94103"
        sample.frequency = "3 sessions"
        let previewsNearbyList = ProcessInfo.processInfo.arguments.contains("--spotter-audit-discover-list")
        if previewsNearbyList {
            sample.searchArea = "radius"
            sample.radius = 10
        }
        let auditInstructor = ProcessInfo.processInfo.arguments.contains("--spotter-audit-instructor")
            ? SpotterTrainerProfile(certifications: "Group Fitness Instructor Certification", yearsExperience: 6,
                                    specialties: "Indoor cycling and strength classes", gymAffiliations: "Northside Studio",
                                    trainingLocations: "San Francisco and online", availability: "Tuesday and Thursday evenings",
                                    directConnections: true, profileType: .fitnessInstructor)
            : nil
        let auditTrainer = ProcessInfo.processInfo.arguments.contains("--spotter-audit-trainer")
            ? SpotterTrainerProfile(certifications: "NASM Certified Personal Trainer", yearsExperience: 8,
                                    specialties: "Strength and mobility", gymAffiliations: "Northside Strength",
                                    trainingLocations: "Gym, outdoors, and online", availability: "Weekday evenings",
                                    directConnections: true)
            : nil
        sample.trainerProfile = auditTrainer
        sample.instructorProfile = auditInstructor
        applyProfile(sample)
        let member = SpotterMember(
            id: UUID(), name: "Mateo",
            about: "I usually train after work and like sticking to a steady lifting schedule.",
            goals: ["Build strength"], preferences: ["A regular workout buddy", "Accountability"],
            availability: ["Weekday evenings"], level: "Intermediate", gym: "I have a gym membership",
            frequency: "3 sessions", gender: "man", portraitPath: "spotter-glass-audit-mateo",
            trainerProfile: auditTrainer, instructorProfile: auditInstructor
        )
        members = [member]
        if previewsNearbyList {
            let others: [(name: String, goal: String, availability: String, portrait: String?)] = [
                ("Janelle", "Powerlifting", "Weekday mornings", "spotter-glass-audit-janelle"),
                ("Ari", "Basketball", "Weekday evenings", "spotter-glass-audit-alex"),
                ("Theo", "Improve endurance", "Weekend mornings", "spotter-glass-audit-gallery"),
                ("Jamie", "Stay consistent", "Weekday evenings", nil),
                ("Quinn", "Weightlifting", "Weekends", nil),
                ("Jordan", "Conditioning", "Weekend mornings", nil)
            ]
            members += others.map {
                SpotterMember(id: UUID(), name: $0.name, about: "", goals: [$0.goal], preferences: [],
                              availability: [$0.availability], level: "", gym: "", frequency: "",
                              gender: "undisclosed", portraitPath: $0.portrait)
            }
        }
        didLoadLatestMemberPage = true
        if ProcessInfo.processInfo.arguments.contains("--spotter-audit-photo-gallery") {
            connections = [.init(auditMember: member, direction: .incoming, status: .accepted)]
        } else if ProcessInfo.processInfo.arguments.contains("--spotter-audit-matches") {
            let janelle = SpotterMember(id: UUID(), name: "Janelle", about: "",
                                       goals: [" Build Strength ", "Stay consistent"], preferences: [],
                                       availability: ["Weekday mornings"], level: "", gym: "", frequency: "",
                                       gender: "woman", portraitPath: "spotter-glass-audit-janelle")
            let theo = SpotterMember(id: UUID(), name: "Theo", about: "",
                                    goals: ["Improve endurance"], preferences: [],
                                    availability: ["Weekend mornings"], level: "", gym: "", frequency: "",
                                    gender: "undisclosed", portraitPath: "spotter-glass-audit-gallery")
            let jamie = SpotterMember(id: UUID(), name: "Jamie", about: "", goals: [], preferences: [],
                                     availability: [], level: "", gym: "", frequency: "",
                                     gender: "undisclosed", portraitPath: nil)
            let pending = SpotterMember(id: UUID(), name: "Pending request", about: "",
                                        goals: ["Build strength"], preferences: [], availability: [],
                                        level: "", gym: "", frequency: "", gender: "undisclosed", portraitPath: nil)
            connections = [
                .init(auditMember: member, direction: .incoming, status: .accepted, unreadCount: 2),
                .init(auditMember: janelle, direction: .outgoing, status: .accepted),
                .init(auditMember: theo, direction: .incoming, status: .accepted),
                .init(auditMember: jamie, direction: .incoming, status: .accepted),
                .init(auditMember: pending, direction: .incoming, status: .pending)
            ]
        } else if ProcessInfo.processInfo.arguments.contains("--spotter-audit-requests") {
            let outgoing = SpotterMember(id: UUID(), name: "Quinn", about: "", goals: [], preferences: [],
                                          availability: [], level: "", gym: "", frequency: "",
                                          gender: "undisclosed", portraitPath: nil)
            let match = SpotterMember(id: UUID(), name: "Jamie", about: "", goals: [], preferences: [],
                                      availability: [], level: "", gym: "", frequency: "",
                                      gender: "undisclosed", portraitPath: nil)
            connections = [
                .init(auditMember: member, direction: .incoming, status: .pending),
                .init(auditMember: outgoing, direction: .outgoing, status: .pending),
                .init(auditMember: match, direction: .incoming, status: .accepted)
            ]
        }
        seedAuditClubs()
    }

    private func seedAuditClubs() {
        let fixture: [(String, Int)] = [
            ("running", 18), ("pickleball", 12), ("volleyball", 9), ("tennis", 14), ("hiking", 16),
            ("cycling", 11), ("basketball", 13), ("soccer", 15), ("frisbee", 8), ("swimming", 10)
        ]
        for (index, city) in Self.auditGroupCities.enumerated() {
            auditClubsByCity[city.id] = fixture.map { id, count in
                SpotterLocalClub(id: id, memberCount: max(0, count - index * 4), joined: false,
                                 waiverAccepted: false, city: city)
            }
        }
        supportsCityGroups = true
        defaultGroupCity = profile?.clubsOnly == true ? Self.auditGroupCities.last : Self.auditGroupCities.first
        selectedGroupCity = defaultGroupCity
        localClubs = selectedGroupCity.flatMap { auditClubsByCity[$0.id] } ?? []
    }
    #endif

    func clearError() { errorMessage = nil }

    func load() async {
        if !hasLoaded { await refresh() }
    }

    func refresh() async {
        #if DEBUG
        if isGlassAudit { return }
        #endif
        guard !isWorking else { return }
        let requestID = UUID()
        profileRequestID = requestID
        isLoading = true
        clearError()
        defer { if profileRequestID == requestID { isLoading = false } }
        do {
            let transport = try await authenticatedTransport()
            let updated: SpotterProfile? = try await transport.rpc("spotter_get_profile").execute().value
            try verifyAccount()
            guard profileRequestID == requestID else { return }
            applyProfile(updated)
        } catch {
            if profileRequestID == requestID { showError(error, fallback: "Spotter couldn’t load. Try again.") }
        }
    }

    func checkMatchingEligibility(zip: String) async -> SpotterMatchingEligibility? {
        struct Parameters: Encodable { let p_zip: String }
        #if DEBUG
        if isGlassAudit {
            return zip == "94103" ? .eligible : (zip == "94612" ? .outsidePilot : .invalidZIP)
        }
        #endif
        var eligibility: SpotterMatchingEligibility?
        _ = await mutation("Spotter couldn’t check your training ZIP. Try again.") {
            do {
                eligibility = try await rpc("spotter_matching_eligibility", params: Parameters(p_zip: zip))
            } catch let failure as PostgrestError where failure.code == "PGRST202" {
                // Keep setup usable with the previous backend during the staged rollout.
                eligibility = .eligible
            }
        }
        return eligibility
    }

    func enableClubs(zip: String, displayName: String) async -> Bool {
        struct Parameters: Encodable {
            let p_zip: String
            let p_display_name: String
            let p_adult: Bool
            let p_waiver_version: String
        }

        #if DEBUG
        if isGlassAudit {
            var sample = SpotterProfile()
            sample.zip = zip
            sample.name = displayName
            sample.clubsOnly = true
            applyProfileMutation(sample)
            seedAuditClubs()
            return true
        }
        #endif
        return await mutation("Spotter couldn’t set up club access. Try again.") {
            let updated: SpotterProfile = try await rpc("spotter_enable_clubs", params: Parameters(
                p_zip: zip, p_display_name: displayName, p_adult: true, p_waiver_version: Self.waiverVersion
            ))
            guard updated.clubsOnly == true, !updated.active else { throw SpotterError.notConfirmed }
            applyProfileMutation(updated)
        }
    }

    func saveProfile(_ profile: SpotterProfile, adult: Bool = false, waiverVersion: String? = nil) async -> Bool {
        struct Parameters: Encodable { let p_profile: ProfileInput }
        var profile = profile
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.about = profile.about.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.gymName = profile.gymName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.name.isEmpty, profile.name.unicodeScalars.count <= Self.displayNameLimit,
              profile.about.unicodeScalars.count <= Self.aboutLimit, profile.gymName.unicodeScalars.count <= Self.gymNameLimit else {
            errorMessage = "Use up to \(Self.displayNameLimit) characters for your name, \(Self.aboutLimit) for About, and \(Self.gymNameLimit) for your gym."
            return false
        }
        return await mutation("Your Spotter profile couldn’t be saved. Try again.") {
            let updated: SpotterProfile = try await rpc(
                "spotter_save_profile", params: Parameters(p_profile: .init(profile: profile, adult: adult, waiverVersion: waiverVersion))
            )
            applyProfileMutation(updated)
        }
    }

    func setActive(_ active: Bool) async -> Bool {
        struct Parameters: Encodable { let p_active: Bool }
        return await mutation("Your Spotter status couldn’t be updated. Try again.") {
            let updated: SpotterProfile = try await rpc("spotter_set_active", params: Parameters(p_active: active))
            applyProfileMutation(updated)
        }
    }

    enum TrainerLocationError: LocalizedError {
        case invalidZIP, outsidePilot, radiusUnavailable

        var errorDescription: String? {
            switch self {
            case .invalidZIP: SpotterStore.invalidTrainingZIPMessage
            case .outsidePilot: SpotterStore.outsidePilotMessage
            case .radiusUnavailable: "Radius search is unavailable for this ZIP. Choose Same ZIP in Nearby filters first."
            }
        }
    }

    func saveTrainerProfile(_ draft: SpotterTrainerProfile, trainingZIP: String) async throws {
        struct TrainerInput: Encodable {
            let profile: SpotterTrainerProfile
            let zip: String

            func encode(to encoder: Encoder) throws {
                var fields = profile
                fields.showTrainerProfile = nil
                fields.profileType = nil
                try fields.encode(to: encoder)
                var location = encoder.container(keyedBy: CodingKeys.self)
                try location.encode(zip, forKey: .trainingZIP)
            }

            enum CodingKeys: String, CodingKey { case trainingZIP = "training_zip" }
        }
        struct Parameters: Encodable { let p_details: TrainerInput }

        let details = draft.trimmed
        let zip = trainingZIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard zip.utf8.count == 5, zip != "00000", zip.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw TrainerLocationError.invalidZIP
        }
        guard !isWorking, profile?.professionalProfile?.kind == details.kind, details.isValid else {
            throw SpotterError.notConfirmed
        }
        #if DEBUG
        if isGlassAudit, var current = profile {
            current.updateProfessionalProfile(details)
            current.zip = zip
            applyProfileMutation(current)
            return
        }
        #endif
        isWorking = true
        defer { isWorking = false }
        let confirmed: Bool
        do {
            confirmed = try await rpc("spotter_save_trainer_profile", params: Parameters(
                p_details: TrainerInput(profile: details, zip: zip)
            ))
        } catch let error as PostgrestError where error.code == "22023" {
            switch error.details {
            case SpotterMatchingEligibility.invalidZIP.rawValue: throw TrainerLocationError.invalidZIP
            case SpotterMatchingEligibility.outsidePilot.rawValue: throw TrainerLocationError.outsidePilot
            default:
                if error.message.hasPrefix("Radius search is unavailable") { throw TrainerLocationError.radiusUnavailable }
                throw error
            }
        }
        guard confirmed, var updated = profile, let saved = updated.professionalProfile, saved.kind == details.kind else {
            throw SpotterError.notConfirmed
        }
        var updatedListing = details
        updatedListing.showTrainerProfile = saved.showTrainerProfile
        updated.updateProfessionalProfile(updatedListing)
        updated.zip = zip
        applyProfileMutation(updated)
    }

    func setTrainerProfileVisibility(_ isVisible: Bool) async throws {
        struct Parameters: Encodable { let p_visible: Bool }

        guard !isWorking, var current = profile, var listing = current.professionalProfile else {
            throw SpotterError.notConfirmed
        }
        listing.showTrainerProfile = isVisible
        #if DEBUG
        if isGlassAudit {
            current.updateProfessionalProfile(listing)
            applyProfileMutation(current)
            return
        }
        #endif
        isWorking = true
        defer { isWorking = false }
        let confirmed: Bool = try await rpc("spotter_set_trainer_profile_visibility", params: Parameters(p_visible: isVisible))
        guard confirmed, var updated = profile,
              var refreshedListing = updated.professionalProfile, refreshedListing.kind == listing.kind else {
            throw SpotterError.notConfirmed
        }
        refreshedListing.showTrainerProfile = isVisible
        updated.updateProfessionalProfile(refreshedListing)
        applyProfileMutation(updated)
    }

    func professionalApplication() async throws -> SpotterProfessionalApplication? {
        struct Parameters: Encodable {}
        return try await rpc("spotter_professional_application", params: Parameters())
    }

    func submitProfessionalApplication(
        type: SpotterProfessionalKind, certifications: String, locations: String
    ) async throws -> SpotterProfessionalApplication {
        struct Parameters: Encodable {
            let p_profile_type: SpotterProfessionalKind
            let p_certifications: String
            let p_training_locations: String
        }
        return try await rpc("spotter_submit_professional_application", params: Parameters(
            p_profile_type: type, p_certifications: certifications, p_training_locations: locations
        ))
    }

    func setupSuggestions() async throws -> SpotterSetupSuggestions {
        struct Parameters: Encodable {}
        return try await rpc("gruntr_spotter_setup_suggestions", params: Parameters())
    }

    func suggestedDisplayName(programName: String?) -> String {
        guard let user = client.auth.currentSession?.user, user.id == accountID else { return "" }
        let metadata = user.userMetadata
        let names = [programName, metadata["full_name"]?.stringValue, metadata["name"]?.stringValue,
                     metadata["display_name"]?.stringValue]
        for name in names.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }) {
            guard !name.isEmpty, !["client", "your profile"].contains(name.lowercased()) else { continue }
            return String(String.UnicodeScalarView(name.unicodeScalars.prefix(Self.displayNameLimit)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    func trainingShowcase(memberID: UUID? = nil) async throws -> SpotterTrainingShowcase? {
        struct Parameters: Encodable { let p_member_id: UUID? }
        return try await rpc("spotter_training_showcase", params: Parameters(p_member_id: memberID))
    }

    func trainingShowcaseOptions() async throws -> [SpotterSharedLift] {
        struct Parameters: Encodable {}
        return try await rpc("spotter_training_showcase_options", params: Parameters())
    }

    func saveTrainingShowcase(exerciseKeys: [String], shareBadges: Bool) async throws {
        struct Parameters: Encodable {
            let p_exercise_keys: [String]
            let p_badge_ids: [String]
            let p_share_badges: Bool
        }
        let session = try await verifiedSession()
        var badges: [String] = []
        if shareBadges {
            guard let email = session.user.email,
                  let earned = await SpotterWorkoutStats.earnedBadgeIDs(email: email) else { throw SpotterError.notConfirmed }
            badges = earned
        }
        let showcase: SpotterTrainingShowcase? = try await rpc("spotter_save_training_showcase", params: Parameters(
            p_exercise_keys: exerciseKeys, p_badge_ids: badges, p_share_badges: shareBadges
        ))
        guard showcase != nil else { throw SpotterError.notConfirmed }
    }

    func refreshMembers(filters: SpotterDiscoveryFilters) async {
        guard profile?.active == true else { return }
        if filters != memberFilters { members = [] }
        memberFilters = filters
        hasMoreMembers = false
        nextMemberOffset = 0
        await fetchMembers(offset: 0)
    }

    func loadMoreMembers() async {
        guard profile?.active == true, hasMoreMembers, !isLoadingMembers else { return }
        await fetchMembers(offset: nextMemberOffset)
    }

    private func fetchMembers(offset: Int) async {
        struct Parameters: Encodable {
            let p_gender: String?
            let p_offset: Int
        }
        struct FilteredParameters: Encodable {
            let p_filters: SpotterDiscoveryFilters
            let p_offset: Int
        }
        var filters = memberFilters
        // Filter professional profiles locally to preserve the backend’s matching order.
        filters.professionalKind = nil
        let requestID = UUID()
        membersRequestID = requestID
        isLoadingMembers = true
        didLoadLatestMemberPage = false
        defer { if membersRequestID == requestID { isLoadingMembers = false } }
        do {
            let page: [SpotterMember]
            if filters.requiresFilteredSearch {
                page = try await rpc("spotter_discover_filtered", params: FilteredParameters(
                    p_filters: filters, p_offset: offset
                ))
            } else {
                page = try await rpc("spotter_discover", params: Parameters(
                    p_gender: filters.gender, p_offset: offset
                ))
            }
            guard membersRequestID == requestID else { return }
            var seen = Set<UUID>()
            members = ((offset == 0 ? [] : members) + page).filter { seen.insert($0.id).inserted }
            nextMemberOffset = offset + page.count
            hasMoreMembers = page.count == Self.memberPageSize
            didLoadLatestMemberPage = true
        } catch {
            if membersRequestID == requestID { showError(error, fallback: "Spotter matches couldn’t refresh. Try again.") }
        }
    }

    func refreshLocalClubs() async {
        #if DEBUG
        if isGlassAudit {
            localClubs = selectedGroupCity.flatMap { auditClubsByCity[$0.id] } ?? []
            return
        }
        #endif
        guard profile != nil else { return }
        let requestID = UUID()
        clubsRequestID = requestID
        isLoadingClubs = true
        clearError()
        defer { if clubsRequestID == requestID { isLoadingClubs = false } }
        do {
            let context = try await groupCityContext()
            guard clubsRequestID == requestID else { return }
            applyGroupCityContext(context)

            let city = selectedGroupCity
            if supportsCityGroups && city == nil {
                localClubs = []
                return
            }
            let clubs = try await fetchLocalClubs(in: city)
            guard clubsRequestID == requestID else { return }
            localClubs = clubs
            joinedLocalClubs.removeAll { $0.city?.id == city?.id }
            joinedLocalClubs.append(contentsOf: clubs.filter(\.joined))
            checkSelectedClubMembership()
        } catch {
            if clubsRequestID == requestID {
                showError(error, fallback: "Local groups couldn’t load. Try again.")
            }
        }
    }

    func selectGroupCity(_ city: SpotterGroupCity) async {
        guard profile != nil, supportsCityGroups, selectedGroupCity?.id != city.id else { return }
        selectedGroupCity = city
        localClubs = []
        await refreshLocalClubs()
    }

    func searchGroupCities(_ query: String) async throws -> [SpotterGroupCity] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        #if DEBUG
        if isGlassAudit {
            return Self.auditGroupCities.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }
        }
        #endif
        guard profile != nil else { throw CancellationError() }
        let result: GroupCitySearchResult = try await rpc("spotter_group_cities", params: GroupCitySearchParameters(p_query: query))
        return result.cities
    }

    func refreshJoinedLocalClubs() async {
        #if DEBUG
        if isGlassAudit {
            joinedLocalClubs = Self.auditGroupCities.flatMap { auditClubsByCity[$0.id] ?? [] }.filter(\.joined)
            return
        }
        #endif
        guard profile != nil else { return }
        let requestID = UUID()
        joinedClubsRequestID = requestID
        isLoadingJoinedClubs = true
        clearError()
        defer { if joinedClubsRequestID == requestID { isLoadingJoinedClubs = false } }

        do {
            let context = try await groupCityContext()
            guard joinedClubsRequestID == requestID else { return }
            applyGroupCityContext(context)

            var joined: [SpotterLocalClub] = []
            if context != nil {
                let transport = try await authenticatedTransport()
                let entries: [JoinedCityClub] = try await transport.rpc("spotter_joined_city_clubs").execute().value
                try verifyAccount()
                joined = entries.map { $0.club.inCity($0.city) }
            }
            if context?.defaultCity == nil {
                joined.append(contentsOf: try await fetchLocalClubs(in: nil).filter(\.joined))
            }
            guard joinedClubsRequestID == requestID else { return }
            joinedLocalClubs = joined
            localClubs = localClubs.map { club in
                if let current = joined.first(where: { $0.key == club.key }) { return current }
                guard club.joined else { return club }
                return SpotterLocalClub(id: club.id, memberCount: max(0, club.memberCount - 1),
                                        joined: false, waiverAccepted: club.waiverAccepted, city: club.city)
            }
            checkSelectedClubMembership()
        } catch {
            if joinedClubsRequestID == requestID {
                showError(error, fallback: "Joined groups couldn’t load. Try again.")
            }
        }
    }

    func localClub(withKey key: String) -> SpotterLocalClub? {
        localClubs.first(where: { $0.key == key }) ?? joinedLocalClubs.first(where: { $0.key == key })
    }

    private func groupCityContext() async throws -> GroupCitySearchResult? {
        do {
            return try await rpc("spotter_group_cities", params: GroupCitySearchParameters(p_query: ""))
        } catch let error as PostgrestError where error.code == "PGRST202" {
            return nil
        }
    }

    private func applyGroupCityContext(_ context: GroupCitySearchResult?) {
        let previousCity = selectedGroupCity
        let followsDefault = previousCity?.id == defaultGroupCity?.id
        supportsCityGroups = context != nil
        defaultGroupCity = context?.defaultCity
        if followsDefault || context == nil { selectedGroupCity = defaultGroupCity }
        if previousCity?.id != selectedGroupCity?.id { localClubs = [] }
    }

    private func fetchLocalClubs(in city: SpotterGroupCity?) async throws -> [SpotterLocalClub] {
        struct Parameters: Encodable { let p_city_id: String }

        if let city {
            let clubs: [SpotterLocalClub] = try await rpc("spotter_local_clubs", params: Parameters(p_city_id: city.id))
            return clubs.map { $0.inCity(city) }
        }
        let transport = try await authenticatedTransport()
        let clubs: [SpotterLocalClub] = try await transport.rpc("spotter_local_clubs").execute().value
        try verifyAccount()
        return clubs
    }

    private func checkSelectedClubMembership() {
        guard let selectedClubID else { return }
        if localClub(withKey: selectedClubID).map({ $0.joined && $0.waiverAccepted }) != true {
            closeClubBoard()
        }
    }

    private func invalidateClubListRequests() {
        clubsRequestID = UUID()
        joinedClubsRequestID = UUID()
        isLoadingClubs = false
        isLoadingJoinedClubs = false
    }

    func setLocalClubMembership(
        _ club: SpotterLocalClub,
        joined: Bool,
        waiverVersion: String? = nil
    ) async -> Bool {
        struct Parameters: Encodable {
            let p_club: String
            let p_joined: Bool
            let p_city_id: String?
        }

        struct WaiverParameters: Encodable {
            let p_club: String
            let p_version: String
            let p_city_id: String?
        }

        #if DEBUG
        if isGlassAudit {
            guard !joined || club.waiverAccepted || waiverVersion == Self.clubWaiverVersion else { return false }
            updateLocalClub(club, joined: joined, acceptedWaiver: waiverVersion != nil)
            return true
        }
        #endif
        return await mutation(joined ? "You couldn’t join this group. Try again." : "You couldn’t leave this group. Try again.") {
            let confirmed: Bool
            if joined, let waiverVersion {
                confirmed = try await rpc("spotter_accept_club_waiver_and_join", params: WaiverParameters(
                    p_club: club.id, p_version: waiverVersion, p_city_id: club.city?.id
                ))
            } else {
                confirmed = try await rpc("spotter_set_club_membership", params: Parameters(
                    p_club: club.id, p_joined: joined, p_city_id: club.city?.id
                ))
            }
            guard confirmed else { throw SpotterError.notConfirmed }

            guard profile != nil else { return }
            invalidateClubListRequests()
            updateLocalClub(club, joined: joined, acceptedWaiver: joined && waiverVersion != nil)
            if club.city?.id == selectedGroupCity?.id { await refreshLocalClubs() }
        }
    }

    private func updateLocalClub(_ club: SpotterLocalClub, joined: Bool, acceptedWaiver: Bool) {
        let key = club.key
        let current = localClub(withKey: key) ?? club
        let countChange = current.joined == joined ? 0 : (joined ? 1 : -1)
        let updated = SpotterLocalClub(
            id: current.id, memberCount: max(0, current.memberCount + countChange), joined: joined,
            waiverAccepted: current.waiverAccepted || acceptedWaiver, city: current.city
        )
        if let index = localClubs.firstIndex(where: { $0.key == key }) {
            localClubs[index] = updated
        }
        if let index = joinedLocalClubs.firstIndex(where: { $0.key == key }) {
            if joined { joinedLocalClubs[index] = updated }
            else { joinedLocalClubs.remove(at: index) }
        } else if joined {
            joinedLocalClubs.append(updated)
        }
        #if DEBUG
        if isGlassAudit, let cityID = club.city?.id,
           let index = auditClubsByCity[cityID]?.firstIndex(where: { $0.key == key }) {
            auditClubsByCity[cityID]?[index] = updated
        }
        #endif
        if !joined {
            pendingClubPosts.removeValue(forKey: key)
            if selectedClubID == key { closeClubBoard() }
        }
    }

    func refreshClubPosts(_ club: SpotterLocalClub, loadOlder: Bool = false) async {
        struct Parameters: Encodable { let p_club: String; let p_city_id: String? }
        struct OlderParameters: Encodable {
            let p_club: String
            let p_city_id: String?
            let p_before_at: String
            let p_before_id: UUID
        }

        let key = club.key
        guard profile != nil, let current = localClub(withKey: key),
              current.joined && current.waiverAccepted else {
            if selectedClubID == key { closeClubBoard() }
            return
        }
        let cursor = loadOlder ? clubPosts.last : nil
        if loadOlder && (selectedClubID != key || isLoadingClubPosts || !hasOlderClubPosts || cursor == nil) { return }
        if selectedClubID != key {
            closeClubBoard()
            selectedClubID = key
        }

        #if DEBUG
        if isGlassAudit {
            if auditClubPosts[key] == nil {
                auditClubPosts[key] = [
                    SpotterClubPost(id: UUID(), authorName: "Jordan",
                                    body: "Anyone free to get together this weekend?", createdAt: "", mine: false)
                ]
            }
            clubPosts = auditClubPosts[key] ?? []
            return
        }
        #endif

        let requestID = UUID()
        clubPostsRequestID = requestID
        isLoadingClubPosts = true
        clearError()
        defer { if clubPostsRequestID == requestID { isLoadingClubPosts = false } }

        do {
            let posts: [SpotterClubPost]
            if let cursor {
                posts = try await rpc("spotter_older_club_posts", params: OlderParameters(
                    p_club: club.id, p_city_id: club.city?.id, p_before_at: cursor.createdAt, p_before_id: cursor.id
                ))
            } else {
                posts = try await rpc("spotter_club_posts", params: Parameters(p_club: club.id, p_city_id: club.city?.id))
            }
            guard clubPostsRequestID == requestID, selectedClubID == key else { return }
            if loadOlder { clubPosts.append(contentsOf: posts) }
            else { clubPosts = posts }
            hasOlderClubPosts = posts.count == 40
        } catch {
            guard clubPostsRequestID == requestID, selectedClubID == key else { return }
            if !loadOlder {
                clubPosts = []
                hasOlderClubPosts = false
            }
            showError(error, fallback: loadOlder ? "Older posts couldn’t load. Try again." : "Club posts couldn’t load. Try again.")
        }
    }

    func closeClubBoard() {
        selectedClubID = nil
        clubPostsRequestID = UUID()
        isLoadingClubPosts = false
        hasOlderClubPosts = false
        clubPosts = []
    }

    func clubMembers(
        _ club: SpotterLocalClub, query: String = "", offset: Int = 0, excludingSelf: Bool = false
    ) async throws -> [SpotterClubMember] {
        struct Parameters: Encodable {
            let p_club: String
            let p_city_id: String?
            let p_query: String
            let p_offset: Int
        }

        guard club.joined, club.waiverAccepted else { return [] }
        #if DEBUG
        if isGlassAudit {
            let member = SpotterClubMember(id: UUID(uuidString: "6A077BB8-E496-4BC5-B46B-8FB6BBF5CB4E")!,
                                           name: "Jordan", portraitPath: "spotter-glass-audit-mateo")
            return offset == 0 && (query.isEmpty || member.name.localizedStandardContains(query)) ? [member] : []
        }
        #endif
        let members: [SpotterClubMember] = try await rpc("spotter_club_members", params: Parameters(
            p_club: club.id, p_city_id: club.city?.id, p_query: query, p_offset: offset
        ))
        return excludingSelf ? members.filter { $0.id != accountID } : members
    }

    func postToClub(_ club: SpotterLocalClub, body: String, mentions: [SpotterClubMention] = []) async -> Bool {
        struct Parameters: Encodable {
            let p_club: String
            let p_post_id: UUID
            let p_body: String
            let p_city_id: String?
        }
        struct MentionParameters: Encodable {
            let p_club: String
            let p_post_id: UUID
            let p_body: String
            let p_city_id: String?
            let p_mentions: [SpotterClubMention]
        }

        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = club.key
        guard selectedClubID == key, !body.isEmpty, body.unicodeScalars.count <= Self.clubPostLimit else { return false }

        #if DEBUG
        if isGlassAudit {
            let post = SpotterClubPost(id: UUID(), authorName: "You", body: body, createdAt: "", mine: true,
                                      mentions: mentions.map { SpotterClubMentionedMember(id: $0.id, name: $0.label) })
            auditClubPosts[key, default: []].insert(post, at: 0)
            await refreshClubPosts(club)
            return true
        }
        #endif

        return await mutation("Your club post couldn’t be sent. Try again.") {
            let previous = pendingClubPosts[key].flatMap { $0.body == body && $0.mentions == mentions ? $0 : nil }
            let post = previous ?? PendingClubPost(body: body, mentions: mentions)
            pendingClubPosts[key] = post
            let confirmed: Bool
            if post.mentions.isEmpty {
                confirmed = try await rpc("spotter_post_to_club", params: Parameters(
                    p_club: club.id, p_post_id: post.id, p_body: post.body, p_city_id: club.city?.id
                ))
            } else {
                confirmed = try await rpc("spotter_post_to_club_with_mentions", params: MentionParameters(
                    p_club: club.id, p_post_id: post.id, p_body: post.body,
                    p_city_id: club.city?.id, p_mentions: post.mentions
                ))
            }
            guard confirmed else { throw SpotterError.notConfirmed }
            pendingClubPosts.removeValue(forKey: key)
            if selectedClubID == key { await refreshClubPosts(club) }
        }
    }

    func reportClubPost(_ post: SpotterClubPost, in club: SpotterLocalClub, reason: String) async -> Bool {
        struct Parameters: Encodable {
            let p_club: String
            let p_post_id: UUID
            let p_reason: String
            let p_city_id: String?
        }

        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard selectedClubID == club.key, !post.mine, !reason.isEmpty,
              reason.unicodeScalars.count <= Self.reportReasonLimit else { return false }

        return await mutation("This club post couldn’t be reported. Try again.") {
            let confirmed: Bool = try await rpc("spotter_report_club_post", params: Parameters(
                p_club: club.id, p_post_id: post.id, p_reason: reason, p_city_id: club.city?.id
            ))
            guard confirmed else { throw SpotterError.notConfirmed }
            if selectedClubID == club.key { await refreshClubPosts(club) }
        }
    }

    func deleteClubPost(_ post: SpotterClubPost, in club: SpotterLocalClub) async -> Bool {
        struct Parameters: Encodable {
            let p_club: String
            let p_post_id: UUID
            let p_city_id: String?
        }

        guard selectedClubID == club.key, post.mine else { return false }

        return await mutation("This club post couldn’t be deleted. Try again.") {
            let confirmed: Bool = try await rpc("spotter_delete_club_post", params: Parameters(
                p_club: club.id, p_post_id: post.id, p_city_id: club.city?.id
            ))
            guard confirmed else { throw SpotterError.notConfirmed }
            if selectedClubID == club.key {
                clubPosts.removeAll { $0.id == post.id }
                await refreshClubPosts(club)
            }
        }
    }

    func refreshConnections(quietly: Bool = false) async {
        guard profile?.active == true, !quietly || (!isLoadingConnections && !isWorking) else { return }
        let requestID = UUID()
        connectionsRequestID = requestID
        if !quietly { isLoadingConnections = true }
        defer { if !quietly, connectionsRequestID == requestID { isLoadingConnections = false } }
        do {
            let transport = try await authenticatedTransport()
            let rows: [SpotterConnection] = try await transport.rpc("spotter_connections").execute().value
            try verifyAccount()
            guard connectionsRequestID == requestID, !quietly || !isWorking else { return }
            if connections != rows { connections = rows }
            let accepted = Set(rows.filter { $0.status == .accepted }.map(\.id))
            pendingMessages = pendingMessages.filter { accepted.contains($0.key) }
            if let selectedConversation, !accepted.contains(selectedConversation) { closeConversation() }
        } catch {
            if !quietly, connectionsRequestID == requestID {
                showError(error, fallback: "Spotter connections couldn’t refresh. Try again.")
            }
        }
    }

    enum ConnectResult: String, Decodable {
        case saved, matched
    }

    func connect(memberID: UUID) async -> ConnectResult? {
        struct Parameters: Encodable { let p_member_id: UUID }
        #if DEBUG
        if isGlassAudit, let member = members.first(where: { $0.id == memberID }),
           member.visibleProfessionalProfile?.directConnections == true {
            connections.removeAll { $0.member.id == memberID }
            connections.append(.init(auditMember: member, direction: .outgoing, status: .accepted))
            removeFromDiscover(memberID: memberID)
            return .matched
        }
        #endif
        var result: ConnectResult?
        let succeeded = await mutation("Couldn’t save your interest. Try again.") {
            result = try await rpc("spotter_connect_intent", params: Parameters(p_member_id: memberID))
            removeFromDiscover(memberID: memberID)
            await refreshConnections()
            await refreshMembers(filters: memberFilters)
        }
        return succeeded ? result : nil
    }

    func cancelRequest(connectionID: UUID) async -> Bool {
        struct Parameters: Encodable { let p_connection_id: UUID }

        guard connections.contains(where: {
            $0.id == connectionID && $0.status == .pending && $0.direction == .outgoing
        }) else { return false }

        return await mutation("Couldn’t remove your interest. Try again.") {
            let confirmed: Bool = try await rpc("spotter_cancel_request", params: Parameters(
                p_connection_id: connectionID
            ))
            guard confirmed else { throw SpotterError.notConfirmed }
            invalidateConnectionsRequest()
            connections.removeAll { $0.id == connectionID && $0.status == .pending && $0.direction == .outgoing }
            await refreshConnections()
        }
    }

    func removeMatch(connectionID: UUID) async -> Bool {
        struct Parameters: Encodable { let p_connection_id: UUID }

        guard let match = connections.first(where: { $0.id == connectionID && $0.status == .accepted }) else {
            return false
        }
        return await mutation("Couldn’t remove this match. Try again.") {
            let confirmed: Bool = try await rpc("spotter_remove_match", params: Parameters(p_connection_id: connectionID))
            guard confirmed else { throw SpotterError.notConfirmed }
            removeFromDiscover(memberID: match.member.id)
            invalidateConnectionsRequest()
            pendingMessages.removeValue(forKey: connectionID)
            lastMarkedMessage.removeValue(forKey: connectionID)
            if selectedConversation == connectionID { closeConversation() }
            connections.removeAll { $0.id == connectionID }
            await refreshConnections()
            await refreshMembers(filters: memberFilters)
        }
    }

    func refreshMessages(connectionID: UUID, quietly: Bool = false) async {
        guard profile?.active == true else { return }
        if quietly {
            guard selectedConversation == connectionID, !isLoadingMessages, !isWorking else { return }
        }
        if selectedConversation != connectionID {
            closeConversation()
            selectedConversation = connectionID
        }
        await fetchMessages(connectionID: connectionID, before: nil, quietly: quietly)
    }

    func loadOlderMessages(connectionID: UUID) async {
        guard profile?.active == true, selectedConversation == connectionID, hasOlderMessages,
              !isLoadingMessages, let cursor = messages.first?.createdAt else { return }
        await fetchMessages(connectionID: connectionID, before: cursor)
    }

    func closeConversation() {
        messagesRequestID = UUID()
        selectedConversation = nil
        messages = []
        isLoadingMessages = false
        hasOlderMessages = false
    }

    private func fetchMessages(connectionID: UUID, before: String?, quietly: Bool = false) async {
        struct Parameters: Encodable {
            let p_connection_id: UUID
            let p_before: String?
        }
        let requestID = UUID()
        messagesRequestID = requestID
        if !quietly { isLoadingMessages = true }
        defer { if !quietly, messagesRequestID == requestID { isLoadingMessages = false } }
        do {
            let page: [SpotterMessage] = try await rpc("spotter_messages", params: Parameters(
                p_connection_id: connectionID, p_before: before
            ))
            guard messagesRequestID == requestID, !quietly || !isWorking else { return }
            if quietly {
                mergeRecentMessages(page)
                return
            }
            if before != nil {
                let displayed = Set(messages.map(\.id))
                messages.insert(contentsOf: page.filter { !displayed.contains($0.id) }, at: 0)
            } else {
                messages = page
            }
            hasOlderMessages = page.count == Self.messagePageSize
        } catch {
            guard messagesRequestID == requestID else { return }
            let code = (error as? PostgrestError)?.code
            if client.auth.currentSession?.user.id != accountID || code == "42501" || code == "P0002" {
                closeConversation()
            }
            if !quietly {
                showError(error, fallback: "This conversation couldn’t refresh. Try again.")
            }
        }
    }

    private func mergeRecentMessages(_ page: [SpotterMessage]) {
        guard !page.isEmpty else { return }
        if messages.isEmpty {
            messages = page
            hasOlderMessages = page.count == Self.messagePageSize
            return
        }
        let previous = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        guard page.contains(where: { previous[$0.id] != $0 }) else { return }
        let merged = previous.merging(page.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        // Spotter returns UTC timestamps with a unique microsecond cursor within each conversation.
        messages = merged.values.sorted { $0.createdAt < $1.createdAt }
    }

    func sendMessage(connectionID: UUID, body: String) async -> Bool {
        struct Parameters: Encodable {
            let p_connection_id: UUID
            let p_message_id: UUID
            let p_body: String
        }
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.unicodeScalars.count <= Self.messageLimit else {
            errorMessage = "Enter a message of up to \(Self.messageLimit) characters."
            return false
        }
        return await mutation("Your message couldn’t be confirmed. Retry to check or send it.") {
            let pending = pendingMessages[connectionID].flatMap { $0.body == body ? $0 : nil }
                ?? PendingMessage(body: body)
            pendingMessages[connectionID] = pending
            let sent: SpotterMessage = try await rpc("spotter_send_message", params: Parameters(
                p_connection_id: connectionID, p_message_id: pending.id, p_body: body
            ))
            guard sent.id == pending.id, sent.mine else { throw SpotterError.notConfirmed }
            pendingMessages.removeValue(forKey: connectionID)
            guard selectedConversation == connectionID else { return }
            // A read already in flight may represent the state before the send.
            messagesRequestID = UUID()
            isLoadingMessages = false
            if !messages.contains(where: { $0.id == sent.id }) { messages.append(sent) }
        }
    }

    func report(memberID: UUID, reason: String, messageID: UUID? = nil) async -> Bool {
        struct Parameters: Encodable {
            let p_member_id: UUID
            let p_reason: String
            let p_message_id: UUID?
        }
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty, reason.unicodeScalars.count <= Self.reportReasonLimit else {
            errorMessage = "Enter a report reason of up to \(Self.reportReasonLimit) characters."
            return false
        }
        return await mutation("Your report couldn’t be sent. Try again.") {
            let confirmed: Bool = try await rpc("spotter_report", params: Parameters(
                p_member_id: memberID, p_reason: reason, p_message_id: messageID
            ))
            guard confirmed else { throw SpotterError.notConfirmed }
        }
    }

    func block(memberID: UUID) async -> Bool {
        struct Parameters: Encodable { let p_member_id: UUID }
        return await mutation("This member couldn’t be blocked. Try again.") {
            let confirmed: Bool = try await rpc("spotter_block", params: Parameters(p_member_id: memberID))
            guard confirmed else { throw SpotterError.notConfirmed }
            removeFromDiscover(memberID: memberID)
            invalidateConnectionsRequest()
            for connection in connections where connection.member.id == memberID {
                pendingMessages.removeValue(forKey: connection.id)
                if connection.id == selectedConversation { closeConversation() }
            }
            connections.removeAll { $0.member.id == memberID }
            await refreshConnections()
            await refreshMembers(filters: memberFilters)
        }
    }

    func markConversationRead(connectionID: UUID, through messageID: UUID) async {
        struct Parameters: Encodable { let p_connection_id: UUID; let p_message_id: UUID }
        guard profile?.active == true, selectedConversation == connectionID,
              lastMarkedMessage[connectionID] != messageID else { return }
        do {
            let confirmed: Bool = try await rpc("spotter_mark_chat_read", params: Parameters(
                p_connection_id: connectionID, p_message_id: messageID
            ))
            guard confirmed else { return }
            lastMarkedMessage[connectionID] = messageID
            await refreshConnections(quietly: true)
        } catch {
            // Reading a chat remains possible while the read marker sync is unavailable.
        }
    }

    func profileDetails(memberID: UUID? = nil) async throws -> SpotterProfileDetails {
        #if DEBUG
        if isGlassAudit {
            if let memberID {
                var details = SpotterProfileDetails()
                if let member = members.first(where: { $0.id == memberID }), let path = member.portraitPath {
                    details.photos = [.init(slot: 0, path: path, status: .approved)]
                    if path == "spotter-glass-audit-mateo" {
                        details.joinedClubs = ["San Francisco Volleyball", "San Francisco Weightlifting"]
                    }
                    if connections.contains(where: { $0.member.id == memberID && $0.status == .accepted }) {
                        details.photos += [
                            .init(slot: 1, path: "spotter-glass-audit-mateo-extra", status: .approved),
                            .init(slot: 2, path: "spotter-glass-audit-gallery", status: .approved)
                        ]
                        details.currentProgram = "Four-day upper/lower strength"
                        details.gymNames = ["Northside Strength"]
                        details.bodyType = "Mesomorph"
                        details.supplements = "Creatine"
                        details.activities = "Volleyball, hiking, and weightlifting"
                        details.heightInches = 70
                        details.weightPounds = 181
                        details.sharedStats = .init(workouts: 12, workingSets: 72, streakWeeks: 4)
                    }
                    details.availabilitySchedule = [.mon, .wed, .fri].map {
                        .init(day: $0, periods: [.evening], startMinute: 1080, endMinute: 1200)
                    }
                }
                return details
            }
            var details = SpotterProfileDetails()
            details.heightInches = 70
            details.weightPounds = 181
            details.bodyType = "Mesomorph"
            details.currentProgram = "Four-day upper/lower strength"
            details.gymNames = ["Northside Strength"]
            details.availabilitySchedule = [.init(day: .mon, periods: [.morning], startMinute: 360, endMinute: 450)]
            details.sharedStats = .init(workouts: 12, workingSets: 72, streakWeeks: 4)
            details.photos = [
                .init(slot: 0, path: "spotter-glass-audit-alex", status: .approved),
                .init(slot: 1, path: "spotter-glass-audit-gallery", status: .pending)
            ]
            return details
        }
        #endif
        struct Parameters: Encodable { let p_member_id: UUID? }
        return try await rpc("spotter_profile_details", params: Parameters(p_member_id: memberID))
    }

    func saveProfileDetails(_ details: SpotterProfileDetails) async throws -> SpotterProfileDetails {
        struct Parameters: Encodable {
            let p_body_type: String
            let p_supplements: String
            let p_current_program: String
            let p_shared_stats: SpotterSharedStats
            let p_height_inches: Int?
            let p_weight_lb: Double?
            let p_share_height: Bool
            let p_share_weight: Bool
            let p_availability_schedule: [SpotterAvailabilitySlot]
            let p_gym_names: [String]
            let p_share_gyms: Bool
            let p_activities: String?
        }
        return try await rpc("spotter_save_profile_details_with_measurement_choices", params: Parameters(
            p_body_type: details.bodyType,
            p_supplements: details.supplements.trimmingCharacters(in: .whitespacesAndNewlines),
            p_current_program: details.currentProgram.trimmingCharacters(in: .whitespacesAndNewlines),
            p_shared_stats: details.sharedStats,
            p_height_inches: details.heightInches,
            p_weight_lb: details.weightPounds,
            p_share_height: details.shareHeight ?? (details.shareMeasurements == true),
            p_share_weight: details.shareWeight ?? (details.shareMeasurements == true),
            p_availability_schedule: details.availabilitySchedule,
            p_gym_names: details.cleanedGymNames,
            p_share_gyms: details.shareGyms && !details.cleanedGymNames.isEmpty,
            p_activities: details.activities
        ))
    }

    func loadShareableStats() async -> SpotterSharedStats? {
        guard let session = try? await verifiedSession(), let email = session.user.email else { return nil }
        return await SpotterWorkoutStats.load(email: email)
    }

    func uploadProfilePhoto(_ jpeg: Data, slot: Int, replacing oldPath: String?) async throws {
        struct Reservation: Encodable { let p_slot: Int; let p_upload_id: UUID }
        struct Submission: Encodable { let p_upload_id: UUID }
        let uploadID = UUID()
        let path: String = try await rpc("spotter_reserve_photo", params: Reservation(p_slot: slot, p_upload_id: uploadID))
        let storage = try await photoStorage()
        try await storage.upload(path, data: jpeg, options: FileOptions(
            cacheControl: "0", contentType: "image/jpeg", upsert: false
        ))
        let confirmed: Bool = try await rpc("spotter_submit_photo", params: Submission(p_upload_id: uploadID))
        guard confirmed else { throw SpotterError.notConfirmed }
        if let oldPath, oldPath != path {
            _ = try? await storage.remove(paths: [oldPath])
        }
    }

    func removeProfilePhoto(_ photo: SpotterPhoto) async throws {
        struct Parameters: Encodable { let p_slot: Int }
        let confirmed: Bool = try await rpc("spotter_remove_photo", params: Parameters(p_slot: photo.slot))
        guard confirmed else { throw SpotterError.notConfirmed }
        let storage = try await photoStorage()
        _ = try? await storage.remove(paths: [photo.path])
    }

    func profilePhotoData(path: String) async throws -> Data {
        #if DEBUG
        if isGlassAudit, path == "spotter-glass-audit-mateo-extra",
           let image = UIImage(named: "SpotterDemoMateo"), let data = image.jpegData(compressionQuality: 0.8) {
            return data
        }
        let fixturePortraits = [
            "spotter-glass-audit-mateo": 0, "spotter-glass-audit-janelle": 1,
            "spotter-glass-audit-alex": 2, "spotter-glass-audit-gallery": 3
        ]
        if isGlassAudit, let index = fixturePortraits[path],
           let sheet = UIImage(named: "SpotterExamplePortraits")?.cgImage,
           let portrait = sheet.cropping(to: CGRect(x: index % 2 * (sheet.width / 2), y: index / 2 * (sheet.height / 2),
                                                    width: sheet.width / 2, height: sheet.height / 2)),
           let data = UIImage(cgImage: portrait).jpegData(compressionQuality: 0.8) {
            return data
        }
        #endif
        let storage = try await photoStorage()
        let data = try await storage.download(path: path)
        try verifyAccount()
        return data
    }

    func discoveryPortrait(for member: SpotterMember) async throws -> UIImage? {
        guard let path = member.portraitPath else { return nil }
        try verifyDiscoveryPortraitAccess(memberID: member.id, path: path)
        let key = path as NSString
        if let cached = discoveryPortraits.object(forKey: key), cached.expiresAt > .now {
            return cached.image
        }
        discoveryPortraits.removeObject(forKey: key)

        let request: Task<UIImage, Error>
        if let pending = discoveryPortraitRequests[path] {
            request = pending.task
        } else {
            let requestID = UUID()
            request = Task { [weak self] in
                guard let self else { throw CancellationError() }
                defer {
                    if discoveryPortraitRequests[path]?.id == requestID {
                        discoveryPortraitRequests.removeValue(forKey: path)
                    }
                }
                let data = try await profilePhotoData(path: path)
                try Task.checkCancellation()
                let image = try await Task.detached {
                    try Self.downsampleDiscoveryPortrait(data)
                }.value
                try verifyDiscoveryPortraitAccess(memberID: member.id, path: path)
                let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
                discoveryPortraits.setObject(CachedDiscoveryPortrait(image), forKey: key, cost: cost)
                return image
            }
            discoveryPortraitRequests[path] = (requestID, request)
        }
        let image = try await request.value
        try verifyDiscoveryPortraitAccess(memberID: member.id, path: path)
        return image
    }

    private func verifyDiscoveryPortraitAccess(memberID: UUID, path: String) throws {
        try Task.checkCancellation()
        guard profile?.active == true, members.contains(where: { $0.id == memberID && $0.portraitPath == path }) else {
            throw CancellationError()
        }
        #if DEBUG
        if isGlassAudit { return }
        #endif
        try verifyAccount()
    }

    private nonisolated static func downsampleDiscoveryPortrait(_ data: Data) throws -> UIImage {
        guard let source = CGImageSourceCreateWithData(data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_080,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else {
            throw ProfilePhotoProcessor.ProcessingError.invalidImage
        }
        return UIImage(cgImage: thumbnail)
    }

    func reportProfilePhoto(path: String, reason: String) async throws {
        struct Parameters: Encodable { let p_path: String; let p_reason: String }
        let confirmed: Bool = try await rpc("spotter_report_photo", params: Parameters(p_path: path, p_reason: reason))
        guard confirmed else { throw SpotterError.notConfirmed }
    }

    private func photoStorage() async throws -> StorageFileApi {
        let session = try await verifiedSession()
        let client = client
        let accountID = accountID
        let transport = StorageHTTPSession(fetch: { request in
            try Task.checkCancellation()
            guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
            var request = request
            request.cachePolicy = .reloadIgnoringLocalCacheData
            return try await URLSession.shared.data(for: request)
        }, upload: { request, bytes in
            try Task.checkCancellation()
            guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
            return try await URLSession.shared.upload(for: request, from: bytes)
        })
        return SupabaseStorageClient(configuration: StorageClientConfiguration(
            url: AppConfiguration.supabaseURL.appendingPathComponent("storage/v1"),
            headers: ["apikey": AppConfiguration.supabasePublishableKey, "Authorization": "Bearer \(session.accessToken)"],
            session: transport
        )).from("spotter-profile-photos")
    }

    private func applyProfile(_ updated: SpotterProfile?) {
        let trainingZIPChanged = profile?.zip != updated?.zip
        let searchChanged = trainingZIPChanged || profile?.searchArea != updated?.searchArea
            || profile?.radius != updated?.radius
        profile = updated
        hasLoaded = true
        if updated?.active != true || searchChanged {
            membersRequestID = UUID()
            isLoadingMembers = false
            hasMoreMembers = false
            didLoadLatestMemberPage = false
            nextMemberOffset = 0
            members = []
        }
        let canAccessClubs = updated != nil
        if !canAccessClubs || trainingZIPChanged {
            invalidateClubListRequests()
            if selectedGroupCity?.id == defaultGroupCity?.id || !canAccessClubs { selectedGroupCity = nil }
            defaultGroupCity = nil
            if !canAccessClubs { supportsCityGroups = false }
            localClubs = []
            joinedLocalClubs = []
            pendingClubPosts.removeAll()
            closeClubBoard()
        }
        if updated?.active != true {
            invalidateConnectionsRequest()
            connections = []
            pendingMessages = [:]
            closeConversation()
        }
    }

    private func applyProfileMutation(_ updated: SpotterProfile) {
        profileRequestID = UUID()
        isLoading = false
        applyProfile(updated)
    }

    private func removeFromDiscover(memberID: UUID) {
        membersRequestID = UUID()
        isLoadingMembers = false
        hasMoreMembers = false
        members.removeAll { $0.id == memberID }
    }

    private func invalidateConnectionsRequest() {
        connectionsRequestID = UUID()
        isLoadingConnections = false
    }

    private func mutation(_ fallback: String, operation: () async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        clearError()
        defer { isWorking = false }
        do {
            try await operation()
            return true
        } catch {
            showError(error, fallback: fallback)
            return false
        }
    }

    private func verifyAccount() throws {
        try Task.checkCancellation()
        guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
    }

    private func verifiedSession() async throws -> Session {
        try verifyAccount()
        let session = try await client.auth.session
        try verifyAccount()
        guard session.user.id == accountID else { throw CancellationError() }
        return session
    }

    private func authenticatedTransport() async throws -> PostgrestClient {
        let session = try await verifiedSession()
        // Pin each RPC to the verified account. The shared SDK client can swap its token on account change.
        let client = client
        let accountID = accountID
        return PostgrestClient(
            url: AppConfiguration.supabaseURL.appendingPathComponent("rest/v1"),
            headers: ["apikey": AppConfiguration.supabasePublishableKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil,
            fetch: { request in
                try Task.checkCancellation()
                guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
                return try await URLSession.shared.data(for: request)
            }
        )
    }

    private func rpc<Output: Decodable>(_ function: String, params: some Encodable) async throws -> Output {
        let transport = try await authenticatedTransport()
        let value: Output = try await transport.rpc(function, params: params).execute().value
        try verifyAccount()
        return value
    }

    private enum SpotterError: Error { case notConfirmed }

    private func showError(_ error: Error, fallback: String) {
        guard !(error is CancellationError), !Task.isCancelled,
              client.auth.currentSession?.user.id == accountID else { return }
        if let failure = error as? PostgrestError {
            switch failure.code {
            case "PGRST202", "42883":
                errorMessage = "Spotter is temporarily unavailable."
            case "22023" where failure.details == SpotterMatchingEligibility.outsidePilot.rawValue:
                errorMessage = Self.outsidePilotMessage
            case "22023" where failure.details == SpotterMatchingEligibility.invalidZIP.rawValue:
                errorMessage = Self.invalidTrainingZIPMessage
            case "42501", "P0002":
                errorMessage = "This Spotter activity is no longer available."
            default:
                errorMessage = fallback
            }
        } else if let failure = error as? URLError, failure.code == .notConnectedToInternet {
            errorMessage = "Check your internet connection and try again."
        } else {
            errorMessage = fallback
        }
    }
}
