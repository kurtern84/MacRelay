import AppKit
import CoreGraphics
import Foundation
import MacRelayCore
import Network
import SwiftUI
import UserNotifications

private struct PersistedIRCSession: Codable {
    let profileID: UUID
    let openChannels: [String]
    let joinedChannels: [String]
    let openQueries: [String]
    let selectedConversationID: String?
    let shouldConnect: Bool
}

@MainActor
final class IRCStore: ObservableObject {
    @Published var connectionState: ConnectionState = .disconnected
    @Published var conversations: [Conversation] = []
    @Published var selectedConversationID: String?
    @Published var profiles: [ServerConfiguration] = []
    @Published var configuration: ServerConfiguration
    private var ircPassword = ""
    private var nickServPassword = ""
    var pendingServerHost: String?
    @Published var showSettings = false
    @Published var showJoinChannel = false
    @Published var showWhoisPrompt = false
    @Published var showIgnoreList = false
    @Published var joinChannelText = ""
    @Published var whoisNickname = ""
    @Published var inputText = ""
    @Published var incomingDCCOffer: DCCOffer?
    @Published var restorePreviousSession: Bool
    @Published private(set) var isConnectedViaZNC = false
    @Published private(set) var isManuallyAway = false

    private let connection = IRCConnection()
    private var credentialsEndpoint: String?
    @Published var storageWarning: String?
    private let logManager = LogManager()
    private let profilesKey = "MacRelay.serverProfiles.v1"
    private let selectedProfileKey = "MacRelay.selectedProfile.v1"
    private let legacyConfigurationKey = "MacRelay.serverConfiguration.v1"
    private var ignoredNicksKey: String { "MacRelay.ignoredNicks.v2." + configuration.id.uuidString }
    private static let sessionKey = "MacRelay.session.v1"
    private static let restoreSessionKey = "MacRelay.restorePreviousSession.v1"
    private var currentNickname = ""
    private var intentionalDisconnect = false
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var channelsToRestore: Set<String> = []
    private var ignoredNicks: Set<String> = []
    private var sleepObserver: NSObjectProtocol?
    private var cloudObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var idleMonitorTask: Task<Void, Never>?
    private var isSystemSleeping = false
    private var shouldReconnectAfterWake = false
    private var isReconnectInProgress = false
    private var hasSentRegistration = false
    private var advertisedCapabilities: Set<String> = []
    private var enabledCapabilities: Set<String> = []
    private var channelModes = ChannelModes()
    private var recent = [String: MessageWindow]()
    private var playbackBatches: [String: (conversationID: String, separatorText: String)] = [:]
    private var isAutoAway = false
    private var isStartAway = false
    private var restoredSelectionID: String?
    private var pendingRestoredChannelIDs: Set<String> = []
    private var restoreSelectionTask: Task<Void, Never>?
    private var pendingManualJoinID: String?

    init() {
        let defaults = UserDefaults.standard
        let shouldRestorePreviousSession = defaults.object(forKey: Self.restoreSessionKey) == nil
            ? true
            : defaults.bool(forKey: Self.restoreSessionKey)
        restorePreviousSession = shouldRestorePreviousSession
        let savedSession = shouldRestorePreviousSession
            ? defaults.data(forKey: Self.sessionKey).flatMap { try? JSONDecoder().decode(PersistedIRCSession.self, from: $0) }
            : nil

        let savedProfiles: [ServerConfiguration]
        if let data = defaults.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([ServerConfiguration].self, from: data),
           !decoded.isEmpty {
            savedProfiles = decoded
        } else if let data = UserDefaults.standard.data(forKey: legacyConfigurationKey),
                  let legacy = try? JSONDecoder().decode(ServerConfiguration.self, from: data) {
            savedProfiles = [legacy]
        } else {
            savedProfiles = [ServerConfiguration()]
        }

        ICloudProfileStore.synchronize()
        let merged = ICloudProfileStore.snapshot(local: defaults.data(forKey: profilesKey) == nil && defaults.data(forKey: legacyConfigurationKey) == nil ? [] : savedProfiles).profiles
        let available = merged.isEmpty ? [ServerConfiguration()] : merged
        profiles = available
        let selectedID = defaults.string(forKey: selectedProfileKey).flatMap(UUID.init(uuidString:))
        let restoredProfileID = savedSession.flatMap { session in
            available.contains(where: { $0.id == session.profileID }) ? session.profileID : nil
        }
        configuration = available.first(where: { $0.id == restoredProfileID ?? selectedID }) ?? available[0]
        loadCredentials()
        for profile in savedProfiles {
            let key = "MacRelay.ignoredNicks.v2." + profile.id.uuidString
            if defaults.object(forKey: key) == nil, let old = defaults.stringArray(forKey: "MacRelay.ignoredNicks.v1") {
                defaults.set(old, forKey: key)
            }
        }
        ignoredNicks = Set(defaults.stringArray(forKey: ignoredNicksKey) ?? [])
        cloudObserver = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.importProfilesFromICloud() }
        }

        ensureConversation(id: serverID, name: configuration.name, kind: .server)
        selectedConversationID = serverID
        if let savedSession, savedSession.profileID == configuration.id {
            restoreWorkspace(from: savedSession)
        }

        connection.onRejected = { [weak self] in self?.appendStatus("Meldingen ble avvist. Kontroller lengde, linjeskift og TLS.") }
        connection.onLine = { [weak self] line in
            self?.handle(rawLine: line)
        }
        connection.onStateChange = { [weak self] state in
            self?.handle(connectionState: state)
        }
        connection.onUnexpectedClose = { [weak self] in
            self?.handleUnexpectedDisconnect("Forbindelsen ble lukket av serveren.")
        }

        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        sleepObserver = workspaceNotifications.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSystemSleep() }
        }
        wakeObserver = workspaceNotifications.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSystemWake() }
        }
        startIdleMonitor()
        if savedSession?.shouldConnect == true, savedSession?.profileID == configuration.id {
            Task { @MainActor [weak self] in
                await Task.yield()
                if self?.configuration.id == savedSession?.profileID, self?.intentionalDisconnect == false { self?.connect() }
            }
        }
    }

    isolated deinit {
        if let cloudObserver { NotificationCenter.default.removeObserver(cloudObserver) }
        idleMonitorTask?.cancel()
        restoreSelectionTask?.cancel()
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }

    var selectedConversation: Conversation? {
        conversations.first { $0.id == selectedConversationID }
    }

    var serverID: String { "server" }

    var ignoredNicknames: [String] { ignoredNicks.sorted() }

    private func loadCredentials() {
        ircPassword = ""
        nickServPassword = ""
        credentialsEndpoint = nil
        do {
            if let saved = try KeychainStore.load(configuration) {
                ircPassword = saved.irc
                nickServPassword = saved.nick
            } else if !(try KeychainStore.legacy(configuration.id)).isEmpty {
                return
            }
            credentialsEndpoint = configuration.endpoint
        } catch { credentialsEndpoint = nil }
    }

    private func validateLogin() -> Bool {
        loadCredentials()
        guard configuration.canConnect, credentialsEndpoint == configuration.endpoint,
              ircPassword.isEmpty || IRCWire.valid("PASS \(ircPassword)", tls: configuration.useTLS),
              nickServPassword.isEmpty || IRCWire.valid("PRIVMSG NickServ :IDENTIFY \(nickServPassword)", tls: configuration.useTLS),
              configuration.useTLS || (ircPassword.isEmpty && nickServPassword.isEmpty) else {
            appendStatus("Kontroller adresse, TLS, sertifikat og lagrede passord i serverinnstillingene før tilkobling.")
            return false
        }
        return true
    }

    func apply(_ draft: ProfileDraft, deleting: Bool = false) throws {
        let profile = deleting ? draft.original : draft.profile
        let previous = draft.newProfile ? nil : draft.original
        let switching = deleting || profile.id != configuration.id || profile.endpoint != configuration.endpoint
        let updated = try ICloudProfileStore.update(profile, original: previous, local: profiles, removing: deleting) {
            if !deleting { try draft.commit() }
        }
        if switching { disconnect() }
        profiles = updated
        configuration = deleting ? updated[0] : profile
        loadCredentials()
        persistProfiles()
        UserDefaults.standard.set(configuration.id.uuidString, forKey: selectedProfileKey)
        if switching { resetWorkspace() }
        mutateConversation(id: serverID) { $0.name = configuration.name }
        if configuration.notifyOnMention {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        updateAutoAwayState()
        saveSessionState()
        if deleting {
            try logManager.delete(profile.id)
            UserDefaults.standard.removeObject(forKey: "MacRelay.ignoredNicks.v2." + profile.id.uuidString)
        }
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: profilesKey) }
    }

    private func resetWorkspace() {
        clearRestoredSelection()
        channelsToRestore.removeAll()
        isConnectedViaZNC = false
        currentNickname = ""
        playbackBatches.removeAll()
        enabledCapabilities.removeAll()
        advertisedCapabilities.removeAll()
        pendingManualJoinID = nil
        incomingDCCOffer = nil
        isManuallyAway = false
        ignoredNicks = Set(UserDefaults.standard.stringArray(forKey: ignoredNicksKey) ?? [])
        inputText = ""
        joinChannelText = ""
        whoisNickname = ""
        recent.removeAll()
        conversations.removeAll()
        ensureConversation(id: serverID, name: configuration.name, kind: .server)
        selectedConversationID = serverID
    }

    private func importProfilesFromICloud() {
        guard connectionState == .disconnected, reconnectTask == nil, !showSettings else { return }
        let merged = ICloudProfileStore.snapshot(local: profiles).profiles
        guard !merged.isEmpty, merged != profiles else { return }
        let next = merged.first { $0.id == configuration.id } ?? merged[0]
        let switching = next.id != configuration.id || next.endpoint != configuration.endpoint
        profiles = merged
        configuration = next
        persistProfiles()
        loadCredentials()
        if switching { resetWorkspace() }
        mutateConversation(id: serverID) { $0.name = configuration.name }
    }

    func toggleConnection() {
        connectionState == .disconnected ? connect() : disconnect()
    }

    func toggleManualAway() {
        guard connectionState == .connected else { return }
        if isManuallyAway {
            connection.send("AWAY")
            isManuallyAway = false
            appendStatus("Du er tilbake.", kind: .notice)
            updateAutoAwayState()
        } else {
            connection.send("AWAY :\(configuration.autoAwayMessage)")
            isAutoAway = false
            isStartAway = false
            isManuallyAway = true
            appendStatus("Du er markert som away.", kind: .notice)
        }
    }

    func connect() {
        reconnectAttempt = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        shouldReconnectAfterWake = false
        startConnection(isReconnect: false)
    }

    func reconnect() {
        channelsToRestore.formUnion(conversations.filter { $0.kind == .channel && $0.isJoined }.map(\.name))
        reconnectTask?.cancel()
        reconnectTask = nil
        connection.disconnect(reason: "manuell reconnect")
        connectionState = .disconnected
        isAutoAway = false
        isStartAway = false
        markAllChannelsDisconnected()
        intentionalDisconnect = false
        appendStatus("Kobler til serveren på nytt …")
        startConnection(isReconnect: true)
    }

    private func startConnection(isReconnect: Bool) {
        guard connectionState == .disconnected, !configuration.host.isEmpty else { return }
        guard validateLogin() else { return }
        intentionalDisconnect = false
        isReconnectInProgress = isReconnect
        currentNickname = configuration.nickname
        connectionState = .connecting
        hasSentRegistration = false
        channelModes = ChannelModes()
        advertisedCapabilities.removeAll()
        enabledCapabilities.removeAll()
        playbackBatches.removeAll()
        isConnectedViaZNC = false
        saveSessionState()
        let prefix = isReconnect ? "Kobler til igjen" : "Kobler til"
        appendStatus("\(prefix) \(configuration.host):\(configuration.port)\(configuration.useTLS ? " med TLS" : "") …")
        connection.connect(
            host: configuration.host,
            port: configuration.port,
            useTLS: configuration.useTLS,
            fingerprint: configuration.certificateSHA256.isEmpty ? nil : configuration.certificateSHA256
        )
    }

    func disconnect() {
        intentionalDisconnect = true
        shouldReconnectAfterWake = false
        isReconnectInProgress = false
        isAutoAway = false
        isStartAway = false
        clearRestoredSelection()
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        if connectionState == .connected { sendRaw("QUIT :\(configuration.quitMessage)") }
        connection.disconnect(reason: "manuell disconnect")
        connectionState = .disconnected
        markAllChannelsDisconnected()
        appendStatus("Koblet fra serveren.")
        saveSessionState()
    }

    func selectConversation(_ id: String) {
        selectedConversationID = id
        markConversationRead(id)
    }

    func markConversationRead(_ id: String) {
        mutateConversation(id: id) {
            $0.unreadCount = 0
            $0.mentionCount = 0
        }
        if let restoredSelectionID, restoredSelectionID != id {
            clearRestoredSelection()
        }
        saveSessionState()
    }

    func joinChannel() {
        var channel = joinChannelText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channel.isEmpty else { return }
        if !channel.hasPrefix("#") && !channel.hasPrefix("&") { channel = "#" + channel }
        pendingManualJoinID = conversationID(for: channel)
        sendRaw("JOIN \(channel)")
        joinChannelText = ""
        showJoinChannel = false
    }

    func part(_ conversation: Conversation) {
        guard conversation.kind == .channel else { return }
        sendRaw("PART \(conversation.name) :\(configuration.partMessage)")
    }

    func requestTopic(for conversation: Conversation) {
        guard conversation.kind == .channel else { return }
        sendRaw("TOPIC \(conversation.name)")
    }

    func sendInput() {
        let text = inputText.trimmingCharacters(in: .newlines)
        guard !text.isEmpty else { return }
        inputText = ""
        execute(text)
    }

    func closeConversation(_ id: String) {
        guard id != serverID, let conversation = conversations.first(where: { $0.id == id }) else { return }
        if conversation.kind == .channel, conversation.isJoined, connectionState == .connected { part(conversation) }
        if conversation.kind == .channel {
            channelsToRestore = Set(channelsToRestore.filter {
                $0.caseInsensitiveCompare(conversation.name) != .orderedSame
            })
        }
        recent[id] = nil
        conversations.removeAll { $0.id == id }
        if selectedConversationID == id { selectedConversationID = serverID }
        saveSessionState()
    }

    func openQuery(with nickname: String) {
        let id = conversationID(for: nickname)
        ensureConversation(id: id, name: nickname, kind: .query)
        selectConversation(id)
    }

    func whois(_ nickname: String) {
        guard connectionState == .connected else { return }
        openQuery(with: nickname)
        sendRaw("WHOIS \(nickname)")
    }

    func submitWhois() {
        let nickname = whoisNickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !nickname.isEmpty else { return }
        whoisNickname = ""
        showWhoisPrompt = false
        whois(nickname)
    }

    func toggleIgnore(_ nickname: String) {
        let key = nickname.lowercased()
        if ignoredNicks.contains(key) {
            ignoredNicks.remove(key)
            appendStatus("Ignorerer ikke lenger \(nickname).")
        } else {
            ignoredNicks.insert(key)
            appendStatus("Ignorerer meldinger fra \(nickname).")
        }
        UserDefaults.standard.set(Array(ignoredNicks).sorted(), forKey: ignoredNicksKey)
    }

    func isIgnored(_ nickname: String) -> Bool {
        ignoredNicks.contains(nickname.lowercased())
    }

    func openLog(for conversation: Conversation) {
        logManager.reveal(serverName: configuration.id.uuidString, conversationName: conversation.name)
    }

    func openLogsFolder() {
        logManager.revealLogsFolder()
    }

    func dismissDCCOffer() {
        incomingDCCOffer = nil
    }

    private func execute(_ text: String) {
        guard text.hasPrefix("/") else {
            sendChat(text)
            return
        }

        let body = String(text.dropFirst())
        let pieces = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = pieces.first else { return }
        let command = first.lowercased()
        let argument = pieces.count > 1 ? String(pieces[1]) : ""

        switch command {
        case "join", "j":
            joinChannelText = argument
            joinChannel()
        case "part":
            guard let selectedConversation, selectedConversation.kind == .channel else {
                appendStatus("Velg en kanal før du bruker /part.", kind: .error)
                return
            }
            sendRaw("PART \(selectedConversation.name) :\(argument.isEmpty ? configuration.partMessage : argument)")
        case "msg":
            let values = argument.split(separator: " ", maxSplits: 1)
            guard values.count == 2 else {
                appendStatus("Bruk: /msg nick melding", kind: .error)
                return
            }
            let target = String(values[0])
            openQuery(with: target)
            sendMessage(String(values[1]), to: target)
        case "query":
            guard let nickname = argument.split(separator: " ").first else {
                appendStatus("Bruk: /query nick", kind: .error)
                return
            }
            openQuery(with: String(nickname))
        case "whois":
            guard let nickname = argument.split(separator: " ").first else {
                appendStatus("Bruk: /whois nick", kind: .error)
                return
            }
            whois(String(nickname))
        case "me":
            guard let target = selectedConversation, target.kind != .server, !argument.isEmpty else { return }
            guard sendRaw("PRIVMSG \(target.name) :\u{1}ACTION \(argument)\u{1}") else { return }
            if !IRCWire.isService(target.name), !enabledCapabilities.contains("echo-message") {
                appendMessage(to: target.id, ChatMessage(sender: currentNickname, text: argument, kind: .action, isOwn: true))
            }
        case "nick":
            if !argument.isEmpty { sendRaw("NICK \(argument)") }
        case "topic":
            guard let channel = selectedConversation, channel.kind == .channel else {
                appendStatus("Velg en kanal før du bruker /topic.", kind: .error)
                return
            }
            sendRaw(argument.isEmpty ? "TOPIC \(channel.name)" : "TOPIC \(channel.name) :\(argument)")
        case "kick":
            guard let channel = selectedConversation, channel.kind == .channel else {
                appendStatus("Velg en kanal før du bruker /kick.", kind: .error)
                return
            }
            let values = argument.split(separator: " ", maxSplits: 1)
            guard let nickname = values.first else {
                appendStatus("Bruk: /kick nick [grunn]", kind: .error)
                return
            }
            let reason = values.count > 1 ? String(values[1]) : "Fjernet fra kanalen"
            sendRaw("KICK \(channel.name) \(nickname) :\(reason)")
        case "mode":
            guard !argument.isEmpty else {
                appendStatus("Bruk: /mode [mål] modus", kind: .error)
                return
            }
            if let channel = selectedConversation, channel.kind == .channel,
               argument.first == "+" || argument.first == "-" {
                sendRaw("MODE \(channel.name) \(argument)")
            } else {
                sendRaw("MODE \(argument)")
            }
        case "ignore":
            guard let nickname = argument.split(separator: " ").first else {
                appendStatus("Bruk: /ignore nick", kind: .error)
                return
            }
            if !isIgnored(String(nickname)) { toggleIgnore(String(nickname)) }
        case "unignore":
            guard let nickname = argument.split(separator: " ").first else {
                appendStatus("Bruk: /unignore nick", kind: .error)
                return
            }
            if isIgnored(String(nickname)) { toggleIgnore(String(nickname)) }
        case "notice":
            let values = argument.split(separator: " ", maxSplits: 1)
            if values.count == 2 { sendRaw("NOTICE \(values[0]) :\(values[1])") }
        case "quit":
            intentionalDisconnect = true
            shouldReconnectAfterWake = false
            isReconnectInProgress = false
            isAutoAway = false
            isStartAway = false
            reconnectTask?.cancel()
            reconnectTask = nil
            sendRaw("QUIT :\(argument.isEmpty ? configuration.quitMessage : argument)")
            connection.disconnect(reason: "/quit")
            connectionState = .disconnected
            markAllChannelsDisconnected()
            appendStatus("Koblet fra serveren.")
            saveSessionState()
        case "raw", "quote":
            if !argument.isEmpty { sendRaw(argument) }
        case "clear":
            if let id = selectedConversationID { mutateConversation(id: id) { $0.messages.removeAll() } }
        case "server":
            guard !argument.isEmpty else { return }
            if argument.lowercased() == configuration.host.lowercased() { reconnect(); return }
            // Never transfer credentials, channels or a trust exception to a new host.
            pendingServerHost = argument
            showSettings = true
        case "help":
            appendStatus("Kommandoer: /join, /part, /msg, /query, /whois, /me, /nick, /topic, /kick, /mode, /ignore, /unignore, /notice, /raw, /clear og /quit")
        default:
            appendStatus("Ukjent kommando: /\(command). Bruk /raw for å sende en IRC-kommando direkte.", kind: .error)
        }
    }

    private func sendChat(_ text: String) {
        guard connectionState == .connected else {
            appendStatus("Du må koble til en server først.", kind: .error)
            return
        }
        guard let target = selectedConversation, target.kind != .server else {
            appendStatus("Velg en kanal eller privat samtale.", kind: .error)
            return
        }
        sendMessage(text, to: target.name)
    }

    private func sendMessage(_ text: String, to target: String) {
        let id = conversationID(for: target)
        ensureConversation(id: id, name: target, kind: isChannel(target) ? .channel : .query)
        guard sendRaw("PRIVMSG \(target) :\(text)") else { return }
        if !IRCWire.isService(target), !enabledCapabilities.contains("echo-message") {
            appendMessage(to: id, ChatMessage(sender: currentNickname, text: text, isOwn: true))
        }
    }

    @discardableResult
    private func sendRaw(_ line: String) -> Bool {
        guard connectionState != .disconnected else {
            appendStatus("Kan ikke sende kommandoen mens klienten er frakoblet.", kind: .error)
            return false
        }
        return connection.send(line)
    }

    private func handle(connectionState state: NWConnection.State) {
        switch state {
        case .ready:
            guard !hasSentRegistration else { return }
            hasSentRegistration = true
            connectionState = .connecting
            appendStatus("Nettverkstilkoblingen er opprettet. Registrerer kallenavn …")
            if configuration.useTLS, credentialsEndpoint == configuration.endpoint, !ircPassword.isEmpty {
                sendRaw("PASS \(ircPassword)")
            }
            sendRaw("CAP LS 302")
            sendRaw("NICK \(configuration.nickname)")
            sendRaw("USER \(configuration.username) 0 * :\(configuration.realName)")
        case .failed(let error):
            if case .tls = error {
                disconnect()
                appendStatus("TLS-kontroll feilet. Bekreft sertifikatet med serveransvarlig.")
                return
            }
            handleUnexpectedDisconnect(connectionErrorMessage(error, waiting: false))
        case .cancelled:
            if !intentionalDisconnect && connectionState != .disconnected {
                handleUnexpectedDisconnect("Forbindelsen ble brutt.")
            }
        case .waiting(let error):
            appendStatus(connectionErrorMessage(error, waiting: true), kind: .notice)
        default:
            break
        }
    }

    private func handleUnexpectedDisconnect(_ message: String) {
        guard !intentionalDisconnect else { return }
        if connectionState == .disconnected, reconnectTask != nil { return }
        connection.disconnect()
        channelsToRestore.formUnion(conversations.filter { $0.kind == .channel && $0.isJoined }.map(\.name))
        connectionState = .disconnected
        isAutoAway = false
        isStartAway = false
        markAllChannelsDisconnected()
        if isSystemSleeping { return }
        appendStatus(message, kind: .error)
        scheduleReconnect()
        saveSessionState()
    }

    private func scheduleReconnect() {
        guard reconnectTask == nil, !intentionalDisconnect, !isSystemSleeping else { return }
        let delays = [2, 5, 10, 20, 30, 60]
        let delay = delays[min(reconnectAttempt, delays.count - 1)]
        reconnectAttempt += 1
        appendStatus("Prøver å koble til igjen om \(delay) sekunder …", kind: .notice)
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            guard !Task.isCancelled, let self, !self.intentionalDisconnect else { return }
            self.reconnectTask = nil
            self.startConnection(isReconnect: true)
        }
    }

    private func connectionErrorMessage(_ error: NWError, waiting: Bool) -> String {
        if case .tls = error, configuration.useTLS, !configuration.allowUntrustedCertificate {
            return "TLS-sertifikatet ble avvist."
        }
        let prefix = waiting ? "Venter på nettverket" : "Tilkoblingen feilet"
        return "\(prefix): \(error.localizedDescription)"
    }

    private func handle(rawLine: String) {
        guard let message = IRCMessage.parse(rawLine) else { return }
        if isPlaybackStateEvent(message) { return }

        switch message.command {
        case "PING":
            if let token = message.parameters.last { sendRaw("PONG :\(token)") }
        case "005": channelModes.configure(message.parameters)
        case "CAP":
            handleCapabilities(message)
        case "BATCH":
            handleBatch(message)
        case "001":
            let completedReconnect = isReconnectInProgress
            connectionState = .connected
            reconnectTask?.cancel()
            reconnectTask = nil
            reconnectAttempt = 0
            isReconnectInProgress = false
            isAutoAway = false
            isStartAway = false
            currentNickname = message.parameters.first ?? configuration.nickname
            appendStatus(isConnectedViaZNC
                ? "Tilkoblet via ZNC som \(currentNickname)."
                : "Tilkoblet som \(currentNickname).")
            if configuration.useTLS, credentialsEndpoint == configuration.endpoint, !nickServPassword.isEmpty {
                sendRaw("PRIVMSG NickServ :IDENTIFY \(nickServPassword)")
                appendStatus("Sendte identifisering til NickServ.")
            }
            let channels = Set(configuration.channels).union(channelsToRestore)
            if completedReconnect { appendReconnectSeparators(for: channels) }
            channels.forEach { sendRaw("JOIN \($0)") }
            updateAutoAwayState()
            if restoredSelectionID != nil {
                pendingRestoredChannelIDs = Set(channels.map { conversationID(for: $0) })
                if pendingRestoredChannelIDs.isEmpty {
                    clearRestoredSelection()
                } else {
                    scheduleRestoredSelectionCleanup()
                }
            }
            saveSessionState()
        case "433":
            if currentNickname.caseInsensitiveCompare(configuration.nickname) == .orderedSame,
               !configuration.alternateNickname.isEmpty {
                currentNickname = configuration.alternateNickname
            } else {
                currentNickname += "_"
            }
            appendStatus("Kallenavnet er opptatt. Prøver \(currentNickname) …", kind: .notice)
            sendRaw("NICK \(currentNickname)")
        case "PRIVMSG":
            handlePrivateMessage(message)
        case "NOTICE":
            handleNotice(message)
        case "JOIN":
            handleJoin(message)
        case "PART":
            handlePart(message)
        case "QUIT":
            if let nick = message.nickname { removeUser(nick, reason: "forlot serveren") }
        case "NICK":
            handleNickChange(message)
        case "353":
            handleNames(message)
        case "KICK":
            handleKick(message)
        case "MODE":
            handleMode(message)
        case "TOPIC", "332":
            handleTopic(message)
        case "331":
            if message.parameters.count > 1 {
                mutateConversation(id: conversationID(for: message.parameters[1])) { $0.topic = nil }
            }
        case "311", "312", "313", "317", "319", "330", "671", "318":
            handleWhois(message)
        default:
            if Int(message.command) != nil {
                let text = message.parameters.dropFirst().joined(separator: " ")
                if !text.isEmpty {
                    appendStatus(text, kind: message.command.first == "4" || message.command.first == "5" ? .error : .event)
                }
            }
        }
    }

    private func handlePrivateMessage(_ message: IRCMessage) {
        guard message.parameters.count >= 2 else { return }
        let sender = message.nickname ?? "?"
        guard !isIgnored(sender) else { return }
        let target = message.parameters[0]
        guard !IRCWire.isService(target) else { return }
        var text = message.parameters[1]

        if text.hasPrefix("\u{1}DCC SEND "), let offer = parseDCCOffer(text, sender: sender) {
            incomingDCCOffer = offer
            openQuery(with: sender)
            appendEvent("\(sender) tilbyr filen «\(offer.filename)» via DCC. Ingen fil mottas uten bekreftelse.", to: conversationID(for: sender))
            return
        }

        let isAction = text.hasPrefix("\u{1}ACTION ") && text.hasSuffix("\u{1}")
        if isAction { text = String(text.dropFirst(8).dropLast()) }
        let conversationName = target.caseInsensitiveCompare(currentNickname) == .orderedSame ? sender : target
        let id = conversationID(for: conversationName)
        let kind: ConversationKind = isChannel(conversationName) ? .channel : .query
        let isNewConversation = !conversations.contains(where: { $0.id == id })
        ensureConversation(id: id, name: conversationName, kind: kind)
        let isOwn = sender.caseInsensitiveCompare(currentNickname) == .orderedSame
        let mention = !isOwn && kind == .channel && containsCurrentNick(text)
        let serverTimestamp = message.serverTimestamp
        let playback = message.tags["batch"].flatMap { playbackBatches[$0] }
        appendMessage(to: id, ChatMessage(
            timestamp: serverTimestamp ?? Date(),
            sender: sender,
            text: text,
            kind: isAction ? .action : .normal,
            isOwn: isOwn,
            isMention: mention,
            messageID: message.tags["msgid"]
        ), deduplicateServerTime: serverTimestamp != nil,
           isPlayback: playback != nil)
        if isNewConversation { saveSessionState() }
    }

    private func handleNotice(_ message: IRCMessage) {
        let sender = message.nickname ?? message.prefix ?? "server"
        guard !isIgnored(sender) else { return }
        let text = message.parameters.last ?? ""
        let target = message.parameters.first ?? ""
        guard !IRCWire.isService(target) else { return }
        let id = target.caseInsensitiveCompare(currentNickname) == .orderedSame ? conversationID(for: sender) : serverID
        let isNewQuery = id != serverID && !conversations.contains(where: { $0.id == id })
        if id != serverID { ensureConversation(id: id, name: sender, kind: .query) }
        let serverTimestamp = message.serverTimestamp
        appendMessage(to: id, ChatMessage(
            timestamp: serverTimestamp ?? Date(),
            sender: sender,
            text: text,
            kind: .notice, messageID: message.tags["msgid"]
        ), deduplicateServerTime: serverTimestamp != nil, isPlayback: message.tags["batch"].flatMap { playbackBatches[$0] } != nil)
        if isNewQuery { saveSessionState() }
    }

    private func handleCapabilities(_ message: IRCMessage) {
        guard message.parameters.count >= 2 else { return }
        switch message.parameters[1].uppercased() {
        case "LS":
            if let capabilities = message.parameters.last {
                advertisedCapabilities.formUnion(
                    capabilities.split(separator: " ").map(capabilityName)
                )
            }
            let hasMore = message.parameters.count >= 4 && message.parameters[2] == "*"
            guard !hasMore else { return }

            isConnectedViaZNC = advertisedCapabilities.contains { $0.hasPrefix("znc.in/") }
            var requestedCapabilities: [String] = []
            if advertisedCapabilities.contains("server-time") {
                requestedCapabilities.append("server-time")
            } else if isConnectedViaZNC,
                      advertisedCapabilities.contains("znc.in/server-time-iso") {
                requestedCapabilities.append("znc.in/server-time-iso")
            }
            requestedCapabilities.append(contentsOf: ["message-tags", "batch"])
            if isConnectedViaZNC {
                requestedCapabilities.append(contentsOf: [
                    "echo-message",
                    "znc.in/self-message"
                ])
            }
            let supportedCapabilities = requestedCapabilities.filter(advertisedCapabilities.contains)
            if supportedCapabilities.isEmpty {
                sendRaw("CAP END")
            } else {
                sendRaw("CAP REQ :\(supportedCapabilities.joined(separator: " "))")
            }
        case "ACK":
            if let capabilities = message.parameters.last {
                enabledCapabilities.formUnion(
                    capabilities.split(separator: " ").map(capabilityName)
                )
            }
            sendRaw("CAP END")
        case "NAK":
            sendRaw("CAP END")
        default:
            break
        }
    }

    private func capabilityName(_ token: Substring) -> String {
        let value = token.drop(while: { $0 == "-" || $0 == "~" || $0 == "=" })
        return value.split(separator: "=", maxSplits: 1).first.map { $0.lowercased() } ?? ""
    }

    private func handleBatch(_ message: IRCMessage) {
        guard let batchToken = message.parameters.first else { return }
        if batchToken.hasPrefix("+"),
           message.parameters.count >= 3,
           message.parameters[1].caseInsensitiveCompare("znc.in/playback") == .orderedSame {
            let batchID = String(batchToken.dropFirst())
            let target = message.parameters[2]
            let conversationID = self.conversationID(for: target)
            ensureConversation(
                id: conversationID,
                name: target,
                kind: isChannel(target) ? .channel : .query
            )
            var separatorText = "──── Ny økt ────"
            mutateConversation(id: conversationID) { conversation in
                if let last = conversation.messages.last,
                   last.sender == nil,
                   (last.text == "──── Ny økt ────" || last.text == "──── Reconnect ────") {
                    separatorText = last.text
                    conversation.messages.removeLast()
                }
            }
            playbackBatches[batchID] = (conversationID, separatorText)
        } else if batchToken.hasPrefix("-") {
            let batchID = String(batchToken.dropFirst())
            guard let playback = playbackBatches.removeValue(forKey: batchID) else { return }
            mutateConversation(id: playback.conversationID) { conversation in
                conversation.messages.sort { $0.timestamp < $1.timestamp }
                conversation.messages.append(ChatMessage(text: playback.separatorText, kind: .event))
            }
        }
    }

    private func isPlaybackStateEvent(_ message: IRCMessage) -> Bool {
        guard let batchID = message.tags["batch"], playbackBatches[batchID] != nil else { return false }
        return ["JOIN", "PART", "QUIT", "NICK", "KICK", "MODE", "TOPIC"].contains(message.command)
    }

    private func handleJoin(_ message: IRCMessage) {
        guard let nick = message.nickname, let channel = message.parameters.first else { return }
        let id = conversationID(for: channel)
        ensureConversation(id: id, name: channel, kind: .channel)
        if nick.caseInsensitiveCompare(currentNickname) == .orderedSame {
            mutateConversation(id: id) { $0.isJoined = true }
            channelsToRestore = channelsToRestore.filter { $0.caseInsensitiveCompare(channel) != .orderedSame }
            if pendingManualJoinID == id {
                pendingManualJoinID = nil
                selectConversation(id)
            } else if restoredSelectionID == nil, selectedConversation?.kind == .server {
                selectConversation(id)
            } else {
                pendingRestoredChannelIDs.remove(id)
                if pendingRestoredChannelIDs.isEmpty { clearRestoredSelection() }
                saveSessionState()
            }
        } else {
            addUser(IRCUser(nickname: nick, prefix: nil), to: id)
            appendEvent("\(nick) ble med i kanalen.", to: id)
        }
    }

    private func handlePart(_ message: IRCMessage) {
        guard let nick = message.nickname, let channel = message.parameters.first else { return }
        let id = conversationID(for: channel)
        let reason = message.parameters.count > 1 ? ": \(message.parameters[1])" : ""
        if nick.caseInsensitiveCompare(currentNickname) == .orderedSame {
            channelsToRestore = Set(channelsToRestore.filter {
                $0.caseInsensitiveCompare(channel) != .orderedSame
            })
            pendingRestoredChannelIDs.remove(id)
            if restoredSelectionID == id { clearRestoredSelection() }
            recent[id] = nil
            conversations.removeAll { $0.id == id }
            if selectedConversationID == id { selectedConversationID = serverID }
            saveSessionState()
        } else {
            removeUser(nick, from: id)
            appendEvent("\(nick) forlot kanalen\(reason).", to: id)
        }
    }

    private func handleNickChange(_ message: IRCMessage) {
        guard let oldNick = message.nickname, let newNick = message.parameters.first else { return }
        if oldNick.caseInsensitiveCompare(currentNickname) == .orderedSame { currentNickname = newNick }
        for index in conversations.indices where conversations[index].kind == .channel {
            if let userIndex = conversations[index].users.firstIndex(where: { $0.nickname.caseInsensitiveCompare(oldNick) == .orderedSame }) {
                let prefix = conversations[index].users[userIndex].prefix
                conversations[index].users[userIndex] = IRCUser(nickname: newNick, prefix: prefix)
                conversations[index].users.sort(by: userSort)
                let event = ChatMessage(text: "\(oldNick) heter nå \(newNick).", kind: .event)
                conversations[index].messages.append(event)
                log(event, conversationName: conversations[index].name)
            }
        }
    }

    private func handleNames(_ message: IRCMessage) {
        guard message.parameters.count >= 4 else { return }
        let channel = message.parameters[2]
        let id = conversationID(for: channel)
        ensureConversation(id: id, name: channel, kind: .channel)
        let users = message.parameters[3].split(separator: " ").map { token -> IRCUser in
            let value = String(token)
            if let first = value.first, "~&@%+".contains(first) {
                return IRCUser(nickname: String(value.dropFirst()), prefix: first)
            }
            return IRCUser(nickname: value, prefix: nil)
        }
        mutateConversation(id: id) { conversation in
            var positions = [String: Int]()
            for (index, user) in conversation.users.enumerated() { positions[user.id] = index }
            for user in users {
                if let index = positions[user.id] {
                    if conversation.users[index].prefix == nil { conversation.users[index] = user }
                } else {
                    positions[user.id] = conversation.users.count
                    conversation.users.append(user)
                }
            }
            conversation.users.sort(by: userSort)
        }
    }

    private func handleKick(_ message: IRCMessage) {
        guard message.parameters.count >= 2 else { return }
        let channel = message.parameters[0]
        let nickname = message.parameters[1]
        let reason = message.parameters.count > 2 ? message.parameters[2] : "ingen grunn oppgitt"
        let id = conversationID(for: channel)
        removeUser(nickname, from: id)
        if nickname.caseInsensitiveCompare(currentNickname) == .orderedSame {
            mutateConversation(id: id) { $0.isJoined = false }
            saveSessionState()
        }
        appendEvent("\(nickname) ble kastet ut av \(message.nickname ?? "serveren"): \(reason)", to: id)
    }

    private func handleMode(_ message: IRCMessage) {
        guard message.parameters.count >= 2 else { return }
        let target = message.parameters[0]
        let mode = message.parameters[1]
        let arguments = Array(message.parameters.dropFirst(2))
        guard isChannel(target) else {
            appendStatus("Modus for \(target): \(mode) \(arguments.joined(separator: " "))")
            return
        }

        mutateConversation(id: conversationID(for: target)) { conversation in
            channelModes.apply(mode, arguments: arguments, to: &conversation.users)
            conversation.users.sort(by: userSort)
        }
        let setter = message.nickname ?? "serveren"
        let detail = mode.contains("k") ? "" : " " + arguments.joined(separator: " ")
        appendEvent("\(setter) satte modus \(mode)\(detail).", to: conversationID(for: target))
    }

    private func handleTopic(_ message: IRCMessage) {
        let channel = message.command == "TOPIC" ? message.parameters.first : message.parameters.dropFirst().first
        guard let channel, let topic = message.parameters.last else { return }
        let id = conversationID(for: channel)
        mutateConversation(id: id) { $0.topic = topic }
    }

    private func handleWhois(_ message: IRCMessage) {
        guard message.parameters.count > 1 else { return }
        let nickname = message.parameters[1]
        let id = conversationID(for: nickname)
        ensureConversation(id: id, name: nickname, kind: .query)
        let text: String
        switch message.command {
        case "311" where message.parameters.count >= 6:
            text = "WHOIS: \(nickname) er \(message.parameters[2])@\(message.parameters[3]) — \(message.parameters[5])"
        case "312" where message.parameters.count >= 4:
            text = "Server: \(message.parameters[2]) — \(message.parameters[3])"
        case "313": text = "\(nickname) er IRC-operator."
        case "317" where message.parameters.count >= 3: text = "Inaktiv i \(message.parameters[2]) sekunder."
        case "319": text = "Kanaler: \(message.parameters.dropFirst(2).joined(separator: " "))"
        case "330" where message.parameters.count >= 3: text = "Innlogget som \(message.parameters[2])."
        case "671": text = "Bruker en sikker tilkobling."
        case "318": text = "Slutt på WHOIS."
        default: text = message.parameters.dropFirst(2).joined(separator: " ")
        }
        appendEvent(text, to: id)
    }

    private func ensureConversation(id: String, name: String, kind: ConversationKind) {
        guard !conversations.contains(where: { $0.id == id }) else { return }
        var conversation = Conversation(id: id, name: name, kind: kind)
        if kind == .channel, configuration.loggingEnabled {
            let history = logManager.recentMessages(
                serverName: configuration.id.uuidString,
                conversationName: name
            ).filter { !isRedundantChannelStatus($0) }
            if !history.isEmpty {
                conversation.messages = history
                conversation.messages.append(ChatMessage(text: "──── Ny økt ────", kind: .event))
            }
        }
        conversations.append(conversation)
    }

    private func mutateConversation(id: String, change: (inout Conversation) -> Void) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        change(&conversations[index])
    }

    private func appendStatus(_ text: String, kind: MessageKind = .event) {
        appendMessage(to: serverID, ChatMessage(text: text, kind: kind))
    }

    private func appendEvent(_ text: String, to id: String) {
        appendMessage(to: id, ChatMessage(text: text, kind: .event))
    }

    private func isRedundantChannelStatus(_ message: ChatMessage) -> Bool {
        guard message.sender == nil, message.kind == .event else { return false }
        return message.text.hasPrefix("Du ble med i ") || message.text.hasPrefix("Emne: ")
    }

    private func appendLocalEvent(_ text: String, to id: String) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].messages.append(ChatMessage(text: text, kind: .event))
        if conversations[index].messages.count > 2_000 { conversations[index].messages.removeFirst(200) }
    }

    private func appendReconnectSeparators(for channels: Set<String>) {
        let channelIDs = Set(channels.map { conversationID(for: $0) })
        let conversationIDs = conversations
            .filter { $0.kind == .channel && channelIDs.contains($0.id) }
            .map(\.id)
        for id in conversationIDs {
            appendLocalEvent("──── Reconnect ────", to: id)
        }
    }

    private func appendMessage(
        to id: String,
        _ message: ChatMessage,
        deduplicateServerTime: Bool = false,
        isPlayback: Bool = false
    ) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        if deduplicateServerTime || message.messageID != nil,
           !recent[id, default: MessageWindow()].insert(message, existing: conversations[index].messages) { return }
        conversations[index].messages.append(message)
        if conversations[index].messages.count > 2_000 { conversations[index].messages.removeFirst(200) }
        if !isPlayback, selectedConversationID != id, !message.isOwn {
            conversations[index].unreadCount += 1
            if message.isMention { conversations[index].mentionCount += 1 }
        }
        if conversations[index].kind != .server { log(message, conversationName: conversations[index].name) }

        if !isPlayback, message.isMention, configuration.notifyOnMention, selectedConversationID != id {
            let content = UNMutableNotificationContent()
            content.title = conversations[index].name
            content.body = message.sender.map { "\($0): \(message.text)" } ?? message.text
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: message.id.uuidString, content: content, trigger: nil))
        }

        if !isPlayback,
           configuration.playNotificationSounds,
           !message.isOwn,
           message.sender != nil,
           selectedConversationID != id,
           (message.isMention || conversations[index].kind == .query) {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
    }

    private func log(_ message: ChatMessage, conversationName: String) {
        guard configuration.loggingEnabled else { return }
        logManager.append(message, serverName: configuration.id.uuidString, conversationName: conversationName) { [weak self] in
            Task { @MainActor in self?.storageWarning = "Kunne ikke skrive til lokal logg." }
        }
    }

    private func addUser(_ user: IRCUser, to id: String) {
        mutateConversation(id: id) { conversation in
            guard !conversation.users.contains(where: { $0.nickname.caseInsensitiveCompare(user.nickname) == .orderedSame }) else { return }
            conversation.users.append(user)
            conversation.users.sort(by: userSort)
        }
    }

    private func removeUser(_ nickname: String, from id: String) {
        mutateConversation(id: id) { $0.users.removeAll { $0.nickname.caseInsensitiveCompare(nickname) == .orderedSame } }
    }

    private func removeUser(_ nickname: String, reason: String) {
        for index in conversations.indices where conversations[index].kind == .channel {
            if conversations[index].users.contains(where: { $0.nickname.caseInsensitiveCompare(nickname) == .orderedSame }) {
                conversations[index].users.removeAll { $0.nickname.caseInsensitiveCompare(nickname) == .orderedSame }
                let event = ChatMessage(text: "\(nickname) \(reason).", kind: .event)
                conversations[index].messages.append(event)
                log(event, conversationName: conversations[index].name)
            }
        }
    }

    private func restoreWorkspace(from session: PersistedIRCSession) {
        for channel in session.openChannels {
            ensureConversation(id: conversationID(for: channel), name: channel, kind: .channel)
        }
        for nickname in session.openQueries {
            ensureConversation(id: conversationID(for: nickname), name: nickname, kind: .query)
        }

        channelsToRestore = Set(session.joinedChannels)
        if let selectedID = session.selectedConversationID,
           conversations.contains(where: { $0.id == selectedID }) {
            selectedConversationID = selectedID
            restoredSelectionID = selectedID
        }
    }

    private func saveSessionState() {
        let openChannels = conversations
            .filter { $0.kind == .channel }
            .map(\.name)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let joinedChannels = Set(
            conversations.filter { $0.kind == .channel && $0.isJoined }.map(\.name)
        )
        .union(channelsToRestore)
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let openQueries = conversations
            .filter { $0.kind == .query }
            .map(\.name)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let shouldConnect = !intentionalDisconnect
            && (connectionState != .disconnected || reconnectTask != nil || shouldReconnectAfterWake)
        let session = PersistedIRCSession(
            profileID: configuration.id,
            openChannels: openChannels,
            joinedChannels: joinedChannels,
            openQueries: openQueries,
            selectedConversationID: selectedConversationID,
            shouldConnect: shouldConnect
        )
        if let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: Self.sessionKey)
        }
    }

    func prepareForTermination() {
        saveSessionState()
        logManager.flush()
    }

    private func normalizedDisconnectMessage(_ message: String, fallback: String) -> String {
        let cleaned = message
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : cleaned
    }

    private func scheduleRestoredSelectionCleanup() {
        restoreSelectionTask?.cancel()
        restoreSelectionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            self?.clearRestoredSelection()
        }
    }

    private func clearRestoredSelection() {
        restoreSelectionTask?.cancel()
        restoreSelectionTask = nil
        restoredSelectionID = nil
        pendingRestoredChannelIDs.removeAll()
    }

    private func handleSystemSleep() {
        guard !isSystemSleeping else { return }
        isSystemSleeping = true
        shouldReconnectAfterWake = !intentionalDisconnect
            && (connectionState != .disconnected || reconnectTask != nil)
        if shouldReconnectAfterWake {
            channelsToRestore.formUnion(
                conversations.filter { $0.kind == .channel && $0.isJoined }.map(\.name)
            )
        }
        reconnectTask?.cancel()
        reconnectTask = nil
        saveSessionState()
    }

    private func handleSystemWake() {
        guard isSystemSleeping else { return }
        isSystemSleeping = false
        guard shouldReconnectAfterWake, !intentionalDisconnect else {
            shouldReconnectAfterWake = false
            return
        }

        shouldReconnectAfterWake = false
        channelsToRestore.formUnion(
            conversations.filter { $0.kind == .channel && $0.isJoined }.map(\.name)
        )
        reconnectTask?.cancel()
        reconnectTask = nil
        connection.disconnect(reason: "reconnect etter wake")
        connectionState = .disconnected
        isAutoAway = false
        isStartAway = false
        reconnectAttempt = 0
        markAllChannelsDisconnected()
        appendStatus("Tilkoblingen ble brutt under dvale. Kobler til igjen …", kind: .notice)
        scheduleReconnect()
        saveSessionState()
    }

    private func startIdleMonitor() {
        idleMonitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                self?.updateAutoAwayState()
            }
        }
    }

    private func updateAutoAwayState() {
        guard !isSystemSleeping, connectionState == .connected else {
            if connectionState != .connected {
                isAutoAway = false
                isStartAway = false
            }
            return
        }

        guard !isManuallyAway else { return }

        if configuration.startAwayOnConnect {
            if !isStartAway {
                if !isAutoAway {
                    connection.send("AWAY :\(configuration.autoAwayMessage)")
                }
                isAutoAway = false
                isStartAway = true
            }
            return
        }

        if isStartAway {
            clearAwayStatus()
        }

        guard configuration.autoAwayEnabled else {
            if isAutoAway {
                clearAwayStatus()
            }
            return
        }

        guard let anyInputEvent = CGEventType(rawValue: UInt32.max) else { return }
        let idleSeconds = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: anyInputEvent
        )
        guard idleSeconds.isFinite, idleSeconds >= 0 else { return }
        let threshold = Double(configuration.autoAwayMinutes * 60)

        if idleSeconds >= threshold, !isAutoAway {
            connection.send("AWAY :\(configuration.autoAwayMessage)")
            isAutoAway = true
        } else if idleSeconds < threshold, isAutoAway {
            clearAwayStatus()
        }
    }

    private func clearAwayStatus() {
        connection.send("AWAY")
        isAutoAway = false
        isStartAway = false
        appendStatus("Du er ikke lenger markert som away.", kind: .notice)
    }

    private func markAllChannelsDisconnected() {
        isManuallyAway = false
        for index in conversations.indices where conversations[index].kind == .channel {
            conversations[index].isJoined = false
            conversations[index].users.removeAll()
        }
    }

    private func containsCurrentNick(_ text: String) -> Bool {
        guard !currentNickname.isEmpty else { return false }
        return text.range(of: currentNickname, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private func parseDCCOffer(_ text: String, sender: String) -> DCCOffer? {
        let content = String(text.dropFirst().dropLast())
        let tokens = quotedTokens(content)
        guard tokens.count >= 5, tokens[0].uppercased() == "DCC", tokens[1].uppercased() == "SEND",
              let port = UInt16(tokens[4]), port > 0 else { return nil }
        let filename = tokens[2]
        let safeName = URL(fileURLWithPath: filename).lastPathComponent
        guard filename == safeName, safeName != ".", safeName != "..", !safeName.isEmpty else { return nil }
        let size = tokens.count > 5 ? Int64(tokens[5]) : nil
        return DCCOffer(sender: sender, filename: safeName, size: size, address: tokens[3], port: port)
    }

    private func quotedTokens(_ value: String) -> [String] {
        var tokens: [String] = []
        var token = ""
        var quoted = false
        for character in value {
            if character == "\"" { quoted.toggle(); continue }
            if character == " ", !quoted {
                if !token.isEmpty { tokens.append(token); token = "" }
            } else {
                token.append(character)
            }
        }
        if !token.isEmpty { tokens.append(token) }
        return tokens
    }

    private func conversationID(for name: String) -> String { name.lowercased() }
    private func isChannel(_ name: String) -> Bool { name.hasPrefix("#") || name.hasPrefix("&") }

    private func userSort(_ lhs: IRCUser, _ rhs: IRCUser) -> Bool {
        func rank(_ prefix: Character?) -> Int {
            switch prefix {
            case "@": 0
            case "+": 1
            default: 2
            }
        }
        let leftRank = rank(lhs.prefix)
        let rightRank = rank(rhs.prefix)
        return leftRank == rightRank
            ? lhs.nickname.localizedCaseInsensitiveCompare(rhs.nickname) == .orderedAscending
            : leftRank < rightRank
    }
}
