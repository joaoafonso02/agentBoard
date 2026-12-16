import AppKit
import Security
import SwiftUI

// Jira connection: site and email in the preferences, the API token in the Keychain.
enum Jira {
    static let service = "agentboard.jira"
    static var site: String {
        get { UserDefaults.standard.string(forKey: "jiraSite") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "jiraSite") }
    }
    static var email: String {
        get { UserDefaults.standard.string(forKey: "jiraEmail") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "jiraEmail") }
    }
    static var token: String {
        get {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else {
                // a token saved in the preferences by 1.1.2 moves into the Keychain, and the plain copy goes
                if let old = UserDefaults.standard.string(forKey: "jiraToken"), !old.isEmpty {
                    token = old
                    UserDefaults.standard.removeObject(forKey: "jiraToken")
                    return old
                }
                return ""
            }
            return String(data: d, encoding: .utf8) ?? ""
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            SecItemDelete(base as CFDictionary)
            guard !newValue.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(newValue.utf8)
            SecItemAdd(add as CFDictionary, nil)
        }
    }
    static var configured: Bool { !site.isEmpty && !email.isEmpty && !token.isEmpty }

    // "acme.atlassian.net", "https://acme.atlassian.net/" → https://acme.atlassian.net
    static var base: URL? {
        var s = site.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        return URL(string: s)
    }
}

struct Ticket: Identifiable, Equatable {
    let key: String
    let summary: String
    let status: String
    let category: String   // "new" (To Do) | "indeterminate" (In Progress)
    var estimate: String   // original estimate, e.g. "2h 30m"; empty = none
    let spent: String
    var id: String { key }
}

struct JiraPerson: Equatable, Hashable { let accountId: String; let name: String }

struct JiraError: LocalizedError {
    let errorDescription: String?
}

enum JiraAPI {
    private static func request(_ path: String, query: [URLQueryItem] = [], method: String = "GET", body: Data? = nil) async throws -> Data {
        guard let base = Jira.base, var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw JiraError(errorDescription: "The Jira site address is not valid")
        }
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.timeoutInterval = 20
        let auth = Data("\(Jira.email):\(Jira.token)".utf8).base64EncodedString()
        req.setValue("Basic \(auth)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body { req.httpBody = body; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            if code == 401 { throw JiraError(errorDescription: "Jira says the email or API token is wrong (401)") }
            let msgs = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]).flatMap { json -> [String]? in
                let list = (json["errorMessages"] as? [String]) ?? []
                let fields = (json["errors"] as? [String: String])?.values.map { $0 } ?? []
                return list + fields
            } ?? []
            throw JiraError(errorDescription: msgs.isEmpty ? "Jira answered \(code)" : msgs.joined(separator: " · "))
        }
        return data
    }

    // category: "new" = To Do, "indeterminate" = In Progress, nil = both
    static func tickets(person: JiraPerson?, category: String?) async throws -> [Ticket] {
        let who = person.map { "\"\($0.accountId)\"" } ?? "currentUser()"
        let names = category == "new" ? "\"To Do\"" : category == "indeterminate" ? "\"In Progress\"" : "\"To Do\",\"In Progress\""
        // the statuses by name, so others in the same category (Merged, In Review...) stay out
        let jql = "assignee = \(who) AND status in (\(names)) ORDER BY updated DESC"
        let data = try await request("rest/api/3/search/jql", query: [
            .init(name: "jql", value: jql), .init(name: "fields", value: "summary,status,timetracking"),
            .init(name: "maxResults", value: "50")])
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let all: [Ticket] = (json["issues"] as? [[String: Any]] ?? []).compactMap { issue in
            guard let key = issue["key"] as? String, let f = issue["fields"] as? [String: Any] else { return nil }
            let status = f["status"] as? [String: Any]
            let cat = (status?["statusCategory"] as? [String: Any])?["key"] as? String ?? "new"
            let time = f["timetracking"] as? [String: Any]
            return Ticket(key: key, summary: f["summary"] as? String ?? "", status: status?["name"] as? String ?? "",
                          category: cat, estimate: time?["originalEstimate"] as? String ?? "",
                          spent: time?["timeSpent"] as? String ?? "")
        }
        // To Do first, then In Progress; each group keeps Jira's most-recently-updated order
        return all.filter { $0.status.lowercased() == "to do" } + all.filter { $0.status.lowercased() != "to do" }
    }

    static func people(matching text: String) async throws -> [JiraPerson] {
        let data = try await request("rest/api/3/user/search", query: [.init(name: "query", value: text), .init(name: "maxResults", value: "8")])
        let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        return list.compactMap { u in
            guard (u["accountType"] as? String ?? "atlassian") == "atlassian", let id = u["accountId"] as? String,
                  let name = u["displayName"] as? String else { return nil }
            return JiraPerson(accountId: id, name: name)
        }
    }

    static func setEstimate(_ key: String, _ estimate: String) async throws {
        let body = ["fields": ["timetracking": ["originalEstimate": estimate]]]
        _ = try await request("rest/api/3/issue/\(key)", method: "PUT", body: try JSONSerialization.data(withJSONObject: body))
    }

    // Jira's own format: 1w 2d 3h 30m
    static func validEstimate(_ s: String) -> Bool {
        s.range(of: #"^\s*(\d+(\.\d+)?[wdhm]\s*)+$"#, options: .regularExpression) != nil
    }
}

@MainActor final class TicketsModel: ObservableObject {
    @Published var tickets: [Ticket] = []
    @Published var loading = false
    @Published var error: String?
    @Published var person: JiraPerson?   // nil = me
    @Published var category: String? = nil

    func load() {
        guard Jira.configured else { return }
        loading = true
        Task {
            do { tickets = try await JiraAPI.tickets(person: person, category: category); error = nil }
            catch { self.error = error.localizedDescription }
            loading = false
        }
    }
}

// The ticket icon in the header: my (or someone's) To Do and In Progress tickets, with their time estimate.
struct TicketsView: View {
    let done: () -> Void
    @StateObject private var model = TicketsModel()
    @State private var editingConnection = !Jira.configured
    @State private var site = Jira.site
    @State private var email = Jira.email
    @State private var token = ""
    @State private var search = ""
    @State private var found: [JiraPerson] = []
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("TICKETS")
                    .font(.board(size: 10.5, weight: .heavy, design: .rounded)).tracking(0.6).foregroundStyle(.secondary)
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
                Button { model.load() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Refresh").disabled(!Jira.configured)
                Button { editingConnection.toggle() } label: { Image(systemName: "key") }
                    .buttonStyle(.plain).foregroundStyle(editingConnection ? Huddle.lime : .secondary).help("Jira connection")
            }
            if editingConnection { connection } else { list }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { if Jira.configured { model.load() } }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Jira site").font(.board(size: 12, weight: .semibold))
            TextField("yourcompany.atlassian.net", text: $site).textFieldStyle(.roundedBorder)
            Text("Email").font(.board(size: 12, weight: .semibold))
            TextField("you@company.com", text: $email).textFieldStyle(.roundedBorder)
            Text("API token").font(.board(size: 12, weight: .semibold))
            SecureField(Jira.token.isEmpty ? "paste a token" : "saved in the Keychain — paste to replace", text: $token)
                .textFieldStyle(.roundedBorder)
            Text("Create one at id.atlassian.com → Security → API tokens. It is stored in your macOS Keychain.")
                .font(.board(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Save") {
                    Jira.site = site.trimmingCharacters(in: .whitespaces)
                    Jira.email = email.trimmingCharacters(in: .whitespaces)
                    if !token.isEmpty { Jira.token = token.trimmingCharacters(in: .whitespacesAndNewlines); token = "" }
                    guard Jira.configured else { return }
                    editingConnection = false
                    model.load()
                }
                .buttonStyle(.borderedProminent).tint(Huddle.lime)
                if Jira.configured { Button("Cancel") { editingConnection = false } }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Huddle.card))
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("", selection: Binding(get: { model.category ?? "all" },
                                              set: { model.category = $0 == "all" ? nil : $0; model.load() })) {
                    Text("All").tag("all"); Text("To Do").tag("new"); Text("In Progress").tag("indeterminate")
                }
                .pickerStyle(.segmented).labelsHidden()
                Button { picking.toggle() } label: {
                    Label(model.person?.name ?? "Me", systemImage: "person.crop.circle")
                        .font(.board(size: 11.5, weight: .semibold)).lineLimit(1)
                }
                .buttonStyle(.plain).foregroundStyle(model.person == nil ? Color.secondary : Huddle.lime)
                .popover(isPresented: $picking) { picker }
            }
            if let error = model.error {
                Text(error).font(.board(size: 11.5)).foregroundStyle(.red.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            if model.tickets.isEmpty, !model.loading, model.error == nil {
                Text("No tickets").font(.board(size: 12.5)).foregroundStyle(.secondary).padding(.vertical, 8)
            }
            ScrollView {
                VStack(spacing: 6) { ForEach(model.tickets) { TicketRow(ticket: $0, onSaved: { model.load() }) } }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Me") { model.person = nil; picking = false; model.load() }.buttonStyle(.plain)
            TextField("Find someone…", text: $search)
                .textFieldStyle(.roundedBorder).frame(width: 200)
                .onSubmit { Task { found = (try? await JiraAPI.people(matching: search)) ?? [] } }
            ForEach(found, id: \.self) { p in
                Button(p.name) { model.person = p; picking = false; model.load() }.buttonStyle(.plain)
            }
            Text("Press Return to search").font(.board(size: 10.5)).foregroundStyle(.secondary)
        }
        .padding(12)
    }
}

private struct TicketRow: View {
    let ticket: Ticket
    let onSaved: () -> Void
    @State private var estimate = ""
    @State private var saving = false
    @State private var problem: String?

    private var dirty: Bool { estimate.trimmingCharacters(in: .whitespaces) != ticket.estimate }
    private var inProgress: Bool { ticket.status.lowercased() == "in progress" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button { if let u = Jira.base?.appendingPathComponent("browse/\(ticket.key)") { NSWorkspace.shared.open(u) } } label: {
                    Text(ticket.key).font(.board(size: 11.5, weight: .bold, design: .monospaced)).foregroundStyle(Huddle.lime)
                }
                .buttonStyle(.plain).help("Open in Jira")
                Text(ticket.status.uppercased())
                    .font(.board(size: 9.5, weight: .heavy, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill((inProgress ? Color.blue : Color.gray).opacity(0.3)))
                Spacer(minLength: 0)
                if !ticket.spent.isEmpty {
                    Text("spent \(ticket.spent)").font(.board(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            Text(ticket.summary).font(.board(size: 13, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.board(size: 10.5)).foregroundStyle(.secondary)
                TextField("estimate, e.g. 2h 30m", text: $estimate)
                    .textFieldStyle(.roundedBorder).font(.board(size: 11.5, design: .monospaced)).frame(maxWidth: 150)
                    .onSubmit(save)
                if dirty {
                    Button(saving ? "…" : "Save", action: save).disabled(saving || estimate.trimmingCharacters(in: .whitespaces).isEmpty)
                        .controlSize(.small)
                }
            }
            if let problem { Text(problem).font(.board(size: 11)).foregroundStyle(.red.opacity(0.85)).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Huddle.card))
        .onAppear { estimate = ticket.estimate }
        .onChange(of: ticket.estimate) { estimate = $1 }
    }

    private func save() {
        let value = estimate.trimmingCharacters(in: .whitespaces)
        guard dirty, !value.isEmpty else { return }
        guard JiraAPI.validEstimate(value) else { problem = "Use weeks, days, hours, minutes: 1d 2h 30m"; return }
        saving = true; problem = nil
        Task {
            do { try await JiraAPI.setEstimate(ticket.key, value); onSaved() }
            catch { problem = error.localizedDescription }
            saving = false
        }
    }
}
