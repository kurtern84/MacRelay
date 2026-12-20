import Foundation
import MacRelayCore
import SwiftUI

struct IOSContentView: View {
    @ObservedObject var store: IOSIRCStore
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    @State private var showingConversations = false

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                NavigationStack {
                    chat
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    showingConversations = true
                                } label: {
                                    Label("Samtaler", systemImage: "sidebar.left")
                                }
                            }
                        }
                        .navigationDestination(isPresented: $showingConversations) {
                            sidebar
                        }
                }
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebar
                } content: {
                    chat
                } detail: {
                    if let conversation = store.selectedConversation, conversation.kind == .channel {
                        UserListView(store: store, conversation: conversation)
                            .navigationTitle("Brukere (\(conversation.users.count))")
                            .id(conversation.id)
                    } else {
                        ContentUnavailableView("Ingen brukerliste", systemImage: "person.2")
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .alert("Lagring", isPresented: Binding(get: { store.storageWarning != nil }, set: { if !$0 { store.storageWarning = nil } })) {
            Button("OK") { store.storageWarning = nil }
        } message: { Text(store.storageWarning ?? "") }
        .sheet(isPresented: $store.showingSettings) {
            NavigationStack { SettingsView(store: store) }
        }
        .alert("Bli med i kanal", isPresented: $store.showingJoin) {
            TextField("#kanal", text: $store.joinChannelText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Avbryt", role: .cancel) {}
            Button("Bli med") { store.joinChannel() }
        }
    }

    private var sidebar: some View {
        conversationList
            .navigationTitle("MacRelay")
            .toolbar { sidebarToolbar }
    }

    @ViewBuilder
    private var chat: some View {
        if let conversation = store.selectedConversation {
            ConversationView(store: store, conversation: conversation)
                .id(conversation.id)
        } else {
            ContentUnavailableView("Velg en samtale", systemImage: "number")
        }
    }

    private var conversationList: some View {
        List(selection: Binding(
            get: { store.selectedConversationID },
            set: { if let id = $0 { store.selectConversation(id) } }
        )) {
            Section {
                ForEach(store.conversations.filter { $0.kind == .server }) { conversation in
                    conversationLink(conversation)
                }
            } header: {
                HStack {
                    Text("Server")
                    Spacer()
                    Circle()
                        .fill(store.connectionState == .connected ? Color.green : Color.secondary)
                        .frame(width: 7, height: 7)
                }
            }

            let channels = store.conversations.filter { $0.kind == .channel }
            if !channels.isEmpty {
                Section("Kanaler") {
                    ForEach(channels) { conversation in
                        conversationLink(conversation)
                            .swipeActions {
                                Button(role: .destructive) { store.leaveChannel(conversation.id) } label: {
                                    Label("Forlat", systemImage: "rectangle.portrait.and.arrow.right")
                                }
                            }
                            .contextMenu {
                                Button("Forlat kanal", role: .destructive) { store.leaveChannel(conversation.id) }
                            }
                    }
                }
            }

            let queries = store.conversations.filter { $0.kind == .query }
            if !queries.isEmpty {
                Section("Private") {
                    ForEach(queries) { conversation in
                        conversationLink(conversation)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func conversationLink(_ conversation: Conversation) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            Button {
                store.selectConversation(conversation.id)
                showingConversations = false
            } label: {
                ConversationListRow(conversation: conversation)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: conversation.id) {
                ConversationListRow(conversation: conversation)
            }
        }
    }

    @ToolbarContentBuilder
    private var sidebarToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { store.showingSettings = true } label: { Image(systemName: "gearshape") }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { store.showingJoin = true } label: { Image(systemName: "number") }
                .disabled(store.connectionState != .connected)
            Menu {
                if store.connectionState == .disconnected {
                    Button("Koble til") { store.connect() }
                } else {
                    Button("Koble fra", role: .destructive) { store.disconnect() }
                }
                Button("Ny serverprofil") { store.addProfile() }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }
}

private struct ConversationListRow: View {
    let conversation: Conversation

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: conversation.kind == .server ? "network" : conversation.kind == .channel ? "number" : "person")
                .foregroundStyle(conversation.kind == .channel ? .blue : .secondary)
            Text(conversation.name)
                .lineLimit(1)
            Spacer()
            if conversation.unreadCount > 0 {
                Circle()
                    .fill(conversation.mentionCount > 0 ? Color.orange : Color.blue)
                    .frame(width: 7, height: 7)
                    .accessibilityLabel("\(conversation.unreadCount) uleste")
            }
        }
    }
}

private struct ConversationView: View {
    @ObservedObject var store: IOSIRCStore
    let conversation: Conversation

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var showsUsersBesideChat: Bool {
        horizontalSizeClass == .regular && verticalSizeClass == .regular
    }

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone, conversation.kind == .channel, showsUsersBesideChat {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        chatPane
                        Divider()
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Brukere (\(conversation.users.count))")
                                .font(.subheadline.bold())
                                .padding(8)
                            Divider()
                            UserListView(store: store, conversation: conversation)
                                .listStyle(.plain)
                        }
                        .frame(width: min(200, geometry.size.width * 0.30))
                    }
                }
            } else {
                chatPane
            }
        }
        .navigationTitle(conversation.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if conversation.kind == .channel {
                if UIDevice.current.userInterfaceIdiom == .phone, !showsUsersBesideChat {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            UserListView(store: store, conversation: conversation)
                                .navigationTitle("Brukere (\(conversation.users.count))")
                        } label: {
                            Label("Brukere", systemImage: "person.2")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Forlat kanal", role: .destructive) { store.leaveChannel(conversation.id) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            if store.isConnectedViaZNC {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(conversation.name).font(.headline)
                        Text("via ZNC").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var chatPane: some View {
        VStack(spacing: 0) {
            if conversation.kind == .channel {
                VStack(alignment: .leading, spacing: 3) {
                    Text(conversation.name).font(.headline)
                    if let topic = conversation.topic, !topic.isEmpty {
                        Text(topic).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.vertical, 9)
                Divider()
            }

            MessageList(messages: conversation.messages)

            Divider()
            HStack(spacing: 10) {
                TextField("Melding til \(conversation.name)", text: $store.inputText, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .submitLabel(.send)
                    .onSubmit { store.sendInput() }
                Button { store.sendInput() } label: {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderless)
                .disabled(store.inputText.isEmpty || conversation.kind == .server || store.connectionState != .connected)
            }
            .padding(.horizontal)
            .padding(.vertical, 11)
            .background(.bar)
        }
    }
}

private struct MessageList: View {
    let messages: [ChatMessage]
    @State private var isAtBottom = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(messages) { message in
                        MessageRow(message: message).id(message.id)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("message-list-bottom")
                        .onAppear { isAtBottom = true }
                        .onDisappear { isAtBottom = false }
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
            }
            .defaultScrollAnchor(.bottom)
            .onAppear {
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo("message-list-bottom", anchor: .bottom)
                }
            }
            .onChange(of: messages.last?.id) { _, id in
                guard id != nil, isAtBottom else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("message-list-bottom", anchor: .bottom) }
            }
        }
    }
}

private struct MessageRow: View {
    let message: ChatMessage

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(Self.timeFormatter.string(from: message.timestamp))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
            if let sender = message.sender {
                Text(message.kind == .action ? "• \(sender)" : "<\(sender)>")
                    .font(.system(.body, design: .monospaced, weight: .semibold))
                    .foregroundStyle(message.isOwn ? .cyan : nickColor(sender))
            }
            Text(linkifiedText(message.text))
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(message.kind == .error ? .orange : message.kind == .event ? .secondary : .primary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private func linkifiedText(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        guard let detector = Self.linkDetector else {
            return attributed
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in detector.matches(in: text, range: range) {
            guard let url = match.url, let stringRange = Range(match.range, in: text) else { continue }
            let lowerOffset = text.distance(from: text.startIndex, to: stringRange.lowerBound)
            let upperOffset = text.distance(from: text.startIndex, to: stringRange.upperBound)
            let lower = attributed.characters.index(attributed.startIndex, offsetBy: lowerOffset)
            let upper = attributed.characters.index(attributed.startIndex, offsetBy: upperOffset)
            attributed[lower..<upper][AttributeScopes.FoundationAttributes.LinkAttribute.self] = url
        }
        return attributed
    }

    private func nickColor(_ nick: String) -> Color {
        let palette: [Color] = [.blue, .pink, .orange, .mint, .purple, .teal]
        let value = nick.lowercased().unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1.value) }
        return palette[Int(value % UInt64(palette.count))]
    }
}

private struct UserListView: View {
    @ObservedObject var store: IOSIRCStore
    let conversation: Conversation

    var body: some View {
        List(conversation.users) { user in
            Button { store.openQuery(user.nickname) } label: {
                Text(user.displayName).font(.system(.body, design: .monospaced))
            }
            .buttonStyle(.plain)
        }
    }
}

private struct SettingsView: View {
    @State private var draft = ProfileDraft.fresh()
    @State private var failure: String?
    @State private var confirmDelete = false

    private var selection: Binding<UUID> {
        Binding(get: { draft.profile.id }, set: { id in
            if let p = store.profiles.first(where: { $0.id == id }) { draft = ProfileDraft(p) }
        })
    }

    private func save(deleting: Bool = false) {
        do {
            try store.apply(draft, deleting: deleting)
            dismiss()
        } catch {
            failure = "Lagring mislyktes. Kontroller nøkkelring, eventuelle nyere profilendringer og lokal historikk."
        }
    }

    @ObservedObject var store: IOSIRCStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Serverprofil") {
                Picker("Profil", selection: selection) {
                    if draft.newProfile { Text("Ny server").tag(draft.profile.id) }
                    ForEach(store.profiles) { profile in Text(profile.name).tag(profile.id) }
                }
                Button("Legg til profil") { draft = .fresh() }
                Button("Slett profil", role: .destructive) { confirmDelete = true }
                    .disabled(store.profiles.count == 1 || draft.newProfile)
            }

            Section("Server") {
                TextField("Profilnavn", text: $draft.profile.name)
                TextField("Adresse", text: Binding(get: { draft.profile.host }, set: { value in
                    if draft.profile.host != value { draft.changeDestination(); draft.profile.host = value }
                }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Port", value: Binding(get: { draft.profile.port }, set: { value in
                    if draft.profile.port != value { draft.changeDestination(); draft.profile.port = value }
                }), format: .number)
                    .keyboardType(.numberPad)
                Toggle("Bruk TLS", isOn: Binding(get: { draft.profile.useTLS }, set: { value in
                    if draft.profile.useTLS != value { draft.changeDestination(); draft.profile.useTLS = value }
                }))
                if draft.profile.useTLS {
                    TextField("SHA-256 for selvsignert sertifikat", text: Binding(
                        get: { draft.profile.certificateSHA256 }, set: { draft.setPin($0) }
                    ))
                    Text("Bruk bare et fingeravtrykk kontrollert hos serveransvarlig. Tomt felt krever et gyldig, betrodd sertifikat.")
                        .font(.caption).foregroundStyle(.secondary)
                    if draft.profile.allowUntrustedCertificate {
                        Text("Tidligere sertifikatunntak krever bekreftelse.").foregroundStyle(.orange)
                        Button("Bruk vanlig sertifikatkontroll") { draft.setPin("") }
                    }
                }
                if draft.loadFailed { Text("Nøkkelringen kunne ikke leses. Prøv igjen senere.").foregroundStyle(.orange) }
                if draft.requiresConfirmation {
                    Toggle("Jeg har kontrollert serveren og vil bruke de lagrede passordene her", isOn: $draft.confirmLegacy)
                }
                if draft.newProfile && draft.destinationChanged {
                    Text("Ny server lagres separat. Den opprinnelige profilen beholdes.").font(.caption)
                }
            }

            Section("Identitet") {
                TextField("Kallenavn", text: $draft.profile.nickname)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Alternativt kallenavn", text: $draft.profile.alternateNickname)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Brukernavn", text: $draft.profile.username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Virkelig navn", text: $draft.profile.realName)
            }

            Section {
                SecureField("IRC PASS (valgfritt)", text: $draft.credentials.irc)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("Sendes som IRC PASS før innlogging. Brukes blant annet av ZNC og IRC-servere som krever serverautentisering.")
                    .font(.caption).foregroundStyle(.secondary)
                SecureField("NickServ-passord (valgfritt)", text: $draft.credentials.nick)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("IRC PASS og NickServ-passord lagres separat i Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Autentisering")
            }

            Section("Automatisk tilkobling") {
                TextField("Kanaler, separert med komma", text: $draft.profile.autoJoinChannels)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }

            Section("Meldinger ved frakobling") {
                TextField("Leave-melding", text: $draft.profile.partMessage)
                TextField("Quit-melding", text: $draft.profile.quitMessage)
                Text("Leave-meldingen sendes med PART. Quit-meldingen sendes ved manuell frakobling.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Historikk") {
                Toggle("Lagre samtalehistorikk på enheten", isOn: $draft.profile.loggingEnabled)
                Text("Deaktivering stopper ny lagring. Eksisterende historikk beholdes.").font(.caption)
            }
            Section("Varsler") {
                Toggle("Varsle når navnet mitt nevnes", isOn: $draft.profile.notifyOnMention)
                Text("Lokale varsler virker mens iOS-appen er tilkoblet. Varsler når appen er avsluttet krever APNs via en bouncer eller push-tjeneste.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Slette profilen og tilhørende lokal historikk?", isPresented: $confirmDelete) {
            Button("Slett profil og historikk", role: .destructive) { save(deleting: true) }
            Button("Avbryt", role: .cancel) {}
        }
        .alert("Kunne ikke lagre", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
        .navigationTitle("IRC-servere")
        .onAppear {
            draft = store.creatingProfile ? .fresh() : ProfileDraft(store.configuration)
            store.creatingProfile = false
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") { save() }.disabled(!draft.valid)
            }
        }
    }
}
